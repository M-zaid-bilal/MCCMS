"""Customs clearance screen of a shipment (Operations): GD number / Bill of Entry and the delivery order.

Rules behind this screen (all enforced by the database):
  BR9  - a shipment cannot move to "GD Filed" until its GD number is recorded.
  DO   - a shipment cannot move to "DO Obtained" until a delivery order has a received date.
The forms are open only from stage 4 (arrived / departed) to stage 7 (DO Obtained).
"""
from datetime import date

from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import login_required, team_required
from forms import blank_to_none, missing_fields, to_decimal

bp = Blueprint("clearance", __name__, url_prefix="/shipments/<int:shipment_id>/clearance")

FIRST_STAGE, LAST_STAGE = 4, 7     # stage numbers (seq_no) in which the forms are open


def get_shipment(shipment_id):
    shipment = db.query(
        """
        SELECT s.shipment_id, s.job_no, s.direction, s.status, st.seq_no, s.gd_number, s.be_no, s.be_date,
               coalesce(o.shipping_line_id, a.airline_id) AS carrier_id
          FROM shipment s
          JOIN shipment_status st ON st.direction = s.direction AND st.status = s.status
          LEFT JOIN ocean_shipment o ON o.shipment_id = s.shipment_id
          LEFT JOIN air_shipment a ON a.shipment_id = s.shipment_id
         WHERE s.shipment_id = %s
        """, (shipment_id,), one=True)
    if shipment is None:
        abort(404)
    return shipment


def forms_open(shipment):
    return FIRST_STAGE <= shipment["seq_no"] <= LAST_STAGE


def refuse_if_closed(shipment):
    """Flash a message and return a redirect when the shipment is outside stages 4-7, else None."""
    if forms_open(shipment):
        return None
    flash("GD and delivery order details can only be recorded from stage %d to stage %d (this shipment is at "
          "stage %d, %s)." % (FIRST_STAGE, LAST_STAGE, shipment["seq_no"], shipment["status"]), "error")
    return redirect(url_for("clearance.show", shipment_id=shipment["shipment_id"]))


# ------------------------------------------------------------------------- page
@bp.route("/")
@login_required
def show(shipment_id):
    """Screen: Customs clearance. READ the GD number and delivery orders; forms for Operations."""
    shipment = get_shipment(shipment_id)
    delivery_orders = db.query(
        """
        SELECT h.doc_id, h.doc_no, p.party_name AS issued_by, d.do_number, d.issued_on, d.received_on,
               t.grand_total, t.outstanding_amount
          FROM document_header h
          JOIN purchase_delivery_order d ON d.doc_id = h.doc_id
          JOIN party p ON p.party_id = h.party_id
          LEFT JOIN v_document_totals t ON t.doc_id = h.doc_id
         WHERE h.shipment_id = %s ORDER BY h.doc_id
        """, (shipment_id,))
    issuers = db.query(
        "SELECT party_id, party_name FROM supplier JOIN party USING (party_id) "
        "WHERE supplier_type IN ('Shipping Line', 'Airline') ORDER BY party_name")
    stage_names = {r["seq_no"]: r["status"] for r in db.query(
        "SELECT seq_no, status FROM shipment_status WHERE direction = %s AND seq_no IN (%s, %s)",
        (shipment["direction"], FIRST_STAGE, LAST_STAGE))}
    return render_template(
        "clearance/page.html", s=shipment, dos=delivery_orders, issuers=issuers,
        can_edit=session["team"] in ("Operations", "Management"), is_open=forms_open(shipment),
        first_stage=stage_names[FIRST_STAGE], last_stage=stage_names[LAST_STAGE], today=date.today().isoformat())


# --------------------------------------------------------------------- GD number
@bp.route("/gd", methods=["POST"])
@team_required("Operations", "Management")
def save_gd(shipment_id):
    """Action: record or correct the GD number and Bill of Entry. UPDATE on shipment.

    An import GD needs a Bill of Entry number (a CHECK constraint); an export does not.
    """
    shipment = get_shipment(shipment_id)
    closed = refuse_if_closed(shipment)
    if closed:
        return closed
    f = request.form
    required = {"gd_number": "GD number"}
    if shipment["direction"] == "Import":
        required["be_no"] = "Bill of Entry number"
    missing = missing_fields(f, required)
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return redirect(url_for("clearance.show", shipment_id=shipment_id))
    db.execute("UPDATE shipment SET gd_number = %s, be_no = %s, be_date = %s WHERE shipment_id = %s",
               (f["gd_number"].strip(), blank_to_none(f.get("be_no")), blank_to_none(f.get("be_date")), shipment_id))
    flash("GD number saved.", "ok")
    return redirect(url_for("clearance.show", shipment_id=shipment_id))


# ---------------------------------------------------------------- delivery order
@bp.route("/delivery-order", methods=["POST"])
@team_required("Operations", "Management")
def add_delivery_order(shipment_id):
    """Action: record the shipping line's delivery order. CREATE (document header + DO row + optional fee line).

    The document number comes from the PDO number series. If a fee is entered, a line is added
    so the charge shows up as a payable (the Payments screen can then pay it).
    """
    shipment = get_shipment(shipment_id)
    closed = refuse_if_closed(shipment)
    if closed:
        return closed
    f = request.form
    back = redirect(url_for("clearance.show", shipment_id=shipment_id))
    missing = missing_fields(f, {"issued_by": "issued by", "do_number": "DO number", "issued_on": "issue date"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return back
    fee = None
    if blank_to_none(f.get("fee")):
        fee = to_decimal(f["fee"])
        if fee is None or fee < 0:
            flash("The charge must be a number, 0 or more.", "error")
            return back
    issued_by = request.form.get("issued_by", type=int)
    issuer = db.query(
        "SELECT party_id FROM supplier WHERE party_id = %s AND supplier_type IN ('Shipping Line', 'Airline')",
        (issued_by,), one=True)
    if issuer is None:
        flash("Choose a shipping line or airline.", "error")
        return back

    # next free number in the delivery-order series (the row is locked until we commit)
    series = db.query(
        "SELECT series_code, next_number FROM number_series WHERE doc_type = 'PURCHASE_DELIVERY_ORDER' "
        "ORDER BY series_code LIMIT 1 FOR UPDATE", one=True)
    if series is None:
        flash("No number series is set up for delivery orders. Ask Management to add one.", "error")
        return back
    number = db.query_row(
        "SELECT greatest(%s, coalesce(max(substring(doc_no from '[0-9]+$')::int), 0) + 1) AS n "
        "FROM document_header WHERE series_code = %s",
        (series["next_number"], series["series_code"]))["n"]
    db.execute("UPDATE number_series SET next_number = %s WHERE series_code = %s",
               (number + 1, series["series_code"]))

    doc = db.execute(
        """
        INSERT INTO document_header (doc_type, doc_family, doc_no, series_code, doc_date, shipment_id,
                                     party_id, branch_id, currency_code, exchange_rate, status, remarks)
        SELECT 'PURCHASE_DELIVERY_ORDER', 'PURCHASE', %s, %s, %s, s.shipment_id, %s, s.branch_id,
               'PKR', 1, 'Submitted', 'Delivery order for ' || s.job_no
          FROM shipment s WHERE s.shipment_id = %s
        RETURNING doc_id
        """,
        ("%s-%04d" % (series["series_code"], number), series["series_code"], f["issued_on"],
         issuer["party_id"], shipment_id))
    db.execute(
        "INSERT INTO purchase_delivery_order (doc_id, doc_type, do_number, issued_on, received_on) "
        "VALUES (%s, 'PURCHASE_DELIVERY_ORDER', %s, %s, %s)",
        (doc["doc_id"], f["do_number"].strip(), f["issued_on"], blank_to_none(f.get("received_on"))))

    if fee is not None and fee > 0:
        # the shipping-line charge: item group "Shipping Line", its default tax, payee = the issuer (rule BR14)
        line = db.execute(
            """
            INSERT INTO doc_line (doc_id, line_no, item_id, payee_supplier_id, entered_by, description,
                                  qty, uom, rate, tax_rate_id, tax_amount)
            SELECT %(doc)s, 1, i.item_id, %(payee)s, %(emp)s, 'Delivery order charges ' || %(do)s,
                   1, 'Job', %(fee)s::numeric, t.tax_rate_id, round(%(fee)s::numeric * coalesce(t.rate_percent, 0) / 100, 2)
              FROM item i
              LEFT JOIN LATERAL (SELECT tax_rate_id, rate_percent FROM tax_rate
                                  WHERE tax_code = i.default_tax_code AND effective_from <= current_date
                                  ORDER BY effective_from DESC LIMIT 1) t ON true
             WHERE i.item_group = 'Shipping Line' AND i.is_billable
             ORDER BY i.item_id LIMIT 1
            RETURNING line_id
            """,
            {"doc": doc["doc_id"], "payee": issuer["party_id"], "emp": session["employee_id"],
             "do": f["do_number"].strip(), "fee": fee})
        if line is None:
            db.rollback()                      # undo the number and the DO saved above
            flash("No billable item of group 'Shipping Line' exists, so the charge cannot be added.", "error")
            return back
    flash("Delivery order %s saved." % ("%s-%04d" % (series["series_code"], number)), "ok")
    return back


@bp.route("/delivery-order/<int:doc_id>/received", methods=["POST"])
@team_required("Operations", "Management")
def mark_received(shipment_id, doc_id):
    """Action: the delivery order has arrived. UPDATE received_on (needed to reach "DO Obtained")."""
    shipment = get_shipment(shipment_id)
    closed = refuse_if_closed(shipment)
    if closed:
        return closed
    received_on = blank_to_none(request.form.get("received_on"))
    if received_on is None:
        flash("Please fill in: received date.", "error")
        return redirect(url_for("clearance.show", shipment_id=shipment_id))
    row = db.execute(
        "UPDATE purchase_delivery_order d SET received_on = %s FROM document_header h "
        "WHERE d.doc_id = %s AND h.doc_id = d.doc_id AND h.shipment_id = %s RETURNING d.doc_id",
        (received_on, doc_id, shipment_id))
    if row is None:
        abort(404)
    flash("Delivery order marked as received.", "ok")
    return redirect(url_for("clearance.show", shipment_id=shipment_id))
