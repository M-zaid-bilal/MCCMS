"""Invoices (the bill we send a customer for a shipment).

Life of an invoice:  Draft (lines can be added) -> Submitted (final, can be paid) -> or Cancelled.
Raising it uses the stored procedure sp_raise_invoice. Rules in the database:
  BR16 - an invoice can be raised only from Gate Out / Arrived at Destination, one per shipment,
         and a shipment cannot move to Billed until its invoice is Submitted.
  BR14 - a line for port, shipping line or duty charges must name the supplier paid.
"""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import team_required
from forms import blank_to_none, missing_fields, to_decimal

bp = Blueprint("invoices", __name__, url_prefix="/invoices")

# Accounts raises, edits, submits and cancels invoices; CSM may only look at them.
BILLING_TEAMS = ("Accounts", "Management")
VIEW_TEAMS = ("CSM", "Accounts", "Management")


def get_invoice(doc_id):
    invoice = db.query(
        """
        SELECT h.doc_id, h.doc_no, h.doc_date, h.due_date, h.status, h.payment_terms_days, h.remarks,
               s.shipment_id, s.job_no, s.status AS shipment_status, p.party_name AS customer,
               coalesce(t.subtotal, 0) AS subtotal, coalesce(t.tax_total, 0) AS tax_total,
               coalesce(t.grand_total, 0) AS grand_total, coalesce(t.outstanding_amount, 0) AS outstanding
          FROM document_header h
          JOIN shipment s ON s.shipment_id = h.shipment_id
          JOIN party p ON p.party_id = h.party_id
          LEFT JOIN v_document_totals t ON t.doc_id = h.doc_id
         WHERE h.doc_id = %s AND h.doc_type = 'SALES_INVOICE'
        """, (doc_id,), one=True)
    if invoice is None:
        abort(404)
    return invoice


def back_to(doc_id):
    return redirect(url_for("invoices.detail", doc_id=doc_id))


# ------------------------------------------------------------------------- list
@bp.route("/")
@team_required(*VIEW_TEAMS)
def list_invoices():
    """Screen: Invoices list. READ. Filters: text (invoice, job or customer) and status."""
    search = request.args.get("q", "").strip()
    status = request.args.get("status", "")
    invoices = db.query(
        """
        SELECT h.doc_id, h.doc_no, h.doc_date, h.status, s.shipment_id, s.job_no, p.party_name AS customer,
               coalesce(t.grand_total, 0) AS total, coalesce(t.outstanding_amount, 0) AS outstanding
          FROM document_header h
          JOIN shipment s ON s.shipment_id = h.shipment_id
          JOIN party p ON p.party_id = h.party_id
          LEFT JOIN v_document_totals t ON t.doc_id = h.doc_id
         WHERE h.doc_type = 'SALES_INVOICE'
           AND (%(q)s = '' OR h.doc_no ILIKE '%%' || %(q)s || '%%' OR s.job_no ILIKE '%%' || %(q)s || '%%'
                OR p.party_name ILIKE '%%' || %(q)s || '%%')
           AND (%(status)s = '' OR h.status = %(status)s)
         ORDER BY h.doc_id DESC
        """, {"q": search, "status": status})

    # shipments that can be billed now: at Gate Out / Arrived at Destination (stage 8) or later, no live invoice yet
    billable = db.query(
        """
        SELECT s.shipment_id, s.job_no, p.party_name AS customer, s.status
          FROM shipment s
          JOIN shipment_status st ON st.direction = s.direction AND st.status = s.status
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN party p ON p.party_id = k.customer_id
         WHERE st.seq_no >= 8
           AND NOT EXISTS (SELECT 1 FROM document_header h WHERE h.shipment_id = s.shipment_id
                              AND h.doc_type = 'SALES_INVOICE' AND h.status <> 'Cancelled')
         ORDER BY s.job_no
        """)
    return render_template("invoices/list.html", invoices=invoices, billable=billable, q=search, status=status)


# ------------------------------------------------------------------------ raise
@bp.route("/raise", methods=["POST"])
@team_required(*BILLING_TEAMS)
def raise_invoice():
    """Action: raise an invoice. CREATE via the stored procedure sp_raise_invoice.

    The procedure numbers it, makes it a Draft and copies the quotation lines if there is one.
    BR16 errors (too early, or already billed) come back as messages.
    """
    shipment_id = request.form.get("shipment_id", type=int)
    if shipment_id is None:
        flash("Choose a shipment to bill.", "error")
        return redirect(url_for("invoices.list_invoices"))
    row = db.execute("CALL sp_raise_invoice(%s, %s, NULL)", (shipment_id, session["employee_id"]))
    flash("Invoice raised as a Draft. Add its lines, then submit it.", "ok")
    return back_to(row["p_doc_id"])


# ----------------------------------------------------------------------- detail
@bp.route("/<int:doc_id>")
@team_required(*VIEW_TEAMS)
def detail(doc_id):
    """Screen: Invoice detail. READ lines, totals and payments; Draft invoices can be edited."""
    invoice = get_invoice(doc_id)
    lines = db.query(
        """
        SELECT l.line_id, l.line_no, i.item_name, l.description, l.qty, l.uom, l.rate, l.amount, l.tax_amount,
               l.amount + l.tax_amount AS total
          FROM doc_line l JOIN item i ON i.item_id = l.item_id
         WHERE l.doc_id = %s ORDER BY l.line_no
        """, (doc_id,))
    payments = db.query(
        """
        SELECT p.payment_id, p.paid_on, p.method, p.instrument_no, b.bank_name, sum(a.allocated_amount) AS amount
          FROM payment_allocation a
          JOIN doc_line l ON l.line_id = a.line_id
          JOIN payment p ON p.payment_id = a.payment_id
          LEFT JOIN bank_account b ON b.bank_account_id = p.bank_account_id
         WHERE l.doc_id = %s
         GROUP BY p.payment_id, p.paid_on, p.method, p.instrument_no, b.bank_name
         ORDER BY p.paid_on, p.payment_id
        """, (doc_id,))
    items = db.query("SELECT item_id, item_name, default_uom FROM item WHERE is_billable ORDER BY item_name")
    return render_template("invoices/detail.html", inv=invoice, lines=lines, payments=payments, items=items,
                           paid=invoice["grand_total"] - invoice["outstanding"])


# ------------------------------------------------------------------------ lines
@bp.route("/<int:doc_id>/lines", methods=["POST"])
@team_required(*BILLING_TEAMS)
def add_line(doc_id):
    """Action: add a line to a Draft invoice. CREATE on doc_line.

    The tax comes from the item's default tax code (latest rate), the payee from the item's default supplier.
    """
    invoice = get_invoice(doc_id)
    if invoice["status"] != "Draft":
        flash("Only a Draft invoice can be changed.", "error")
        return back_to(doc_id)
    f = request.form
    missing = missing_fields(f, {"item_id": "item", "qty": "quantity", "rate": "rate"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return back_to(doc_id)
    qty, rate = to_decimal(f["qty"]), to_decimal(f["rate"])
    if qty is None or rate is None:
        flash("Quantity and rate must be numbers.", "error")
        return back_to(doc_id)
    line = db.execute(
        """
        INSERT INTO doc_line (doc_id, line_no, item_id, payee_supplier_id, entered_by, description,
                              qty, uom, rate, tax_rate_id, tax_amount)
        SELECT %(doc)s, (SELECT coalesce(max(line_no), 0) + 1 FROM doc_line WHERE doc_id = %(doc)s),
               i.item_id, i.default_supplier_id, %(emp)s, coalesce(%(descr)s, i.item_name),
               %(qty)s::numeric, i.default_uom, %(rate)s::numeric, t.tax_rate_id,
               round(round(%(qty)s::numeric * %(rate)s::numeric, 2) * coalesce(t.rate_percent, 0) / 100, 2)
          FROM item i
          LEFT JOIN LATERAL (SELECT tax_rate_id, rate_percent FROM tax_rate
                              WHERE tax_code = i.default_tax_code AND effective_from <= current_date
                              ORDER BY effective_from DESC LIMIT 1) t ON true
         WHERE i.item_id = %(item)s AND i.is_billable
        RETURNING line_id
        """,
        {"doc": doc_id, "emp": session["employee_id"], "descr": blank_to_none(f.get("description")),
         "qty": qty, "rate": rate, "item": f.get("item_id", type=int)})
    if line is None:
        flash("That item cannot be billed.", "error")
    else:
        flash("Line added.", "ok")
    return back_to(doc_id)


@bp.route("/<int:doc_id>/lines/<int:line_id>/delete", methods=["POST"])
@team_required(*BILLING_TEAMS)
def delete_line(doc_id, line_id):
    """Action: remove a line from a Draft invoice. DELETE on doc_line."""
    invoice = get_invoice(doc_id)
    if invoice["status"] != "Draft":
        flash("Only a Draft invoice can be changed.", "error")
        return back_to(doc_id)
    if db.execute("DELETE FROM doc_line WHERE line_id = %s AND doc_id = %s RETURNING line_id", (line_id, doc_id)) is None:
        abort(404)
    flash("Line removed.", "ok")
    return back_to(doc_id)


# ------------------------------------------------------------- submit and cancel
@bp.route("/<int:doc_id>/submit", methods=["POST"])
@team_required(*BILLING_TEAMS)
def submit(doc_id):
    """Action: submit a Draft invoice. UPDATE status. After this it can be paid and the shipment can be Billed."""
    invoice = get_invoice(doc_id)
    if invoice["status"] != "Draft":
        flash("Only a Draft invoice can be submitted.", "error")
    elif not db.query("SELECT 1 FROM doc_line WHERE doc_id = %s LIMIT 1", (doc_id,)):
        flash("Add at least one line before submitting.", "error")
    else:
        db.execute("UPDATE document_header SET status = 'Submitted' WHERE doc_id = %s", (doc_id,))
        flash("Invoice %s submitted." % invoice["doc_no"], "ok")
    return back_to(doc_id)


@bp.route("/<int:doc_id>/cancel", methods=["POST"])
@team_required(*BILLING_TEAMS)
def cancel(doc_id):
    """Action: cancel an invoice. UPDATE status. Frees the shipment to be billed again.

    Not allowed once money has been received, or once the shipment is Billed / Closed.
    """
    invoice = get_invoice(doc_id)
    if invoice["status"] == "Cancelled":
        flash("This invoice is already cancelled.", "error")
    elif invoice["shipment_status"] in ("Billed", "Closed"):
        flash("The shipment is already %s, so its invoice cannot be cancelled." % invoice["shipment_status"], "error")
    elif invoice["grand_total"] != invoice["outstanding"]:
        flash("Payments have been received for this invoice, so it cannot be cancelled.", "error")
    else:
        db.execute("UPDATE document_header SET status = 'Cancelled' WHERE doc_id = %s", (doc_id,))
        flash("Invoice %s cancelled." % invoice["doc_no"], "ok")
    return back_to(doc_id)
