"""Shipment screens: list, detail, and the "Next status" action."""
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import login_required

bp = Blueprint("shipments", __name__, url_prefix="/shipments")


@bp.route("/")
@login_required
def list_shipments():
    """Screen: Shipments list. READ only. Filters: job number, status, direction."""
    search = request.args.get("q", "").strip()
    status = request.args.get("status", "")
    direction = request.args.get("direction", "")

    shipments = db.query(
        """
        SELECT s.shipment_id, s.job_no, p.party_name AS customer, s.direction, s.mode,
               o.load_type, s.status, s.eta, e.full_name AS csm
          FROM shipment s
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN party p    ON p.party_id = k.customer_id
          JOIN employee e ON e.employee_id = s.csm_id
          LEFT JOIN ocean_shipment o ON o.shipment_id = s.shipment_id
         WHERE (%(q)s = '' OR s.job_no ILIKE '%%' || %(q)s || '%%' OR p.party_name ILIKE '%%' || %(q)s || '%%')
           AND (%(status)s = '' OR s.status = %(status)s)
           AND (%(direction)s = '' OR s.direction = %(direction)s)
         ORDER BY s.job_no DESC
        """,
        {"q": search, "status": status, "direction": direction})

    # status names in lifecycle order, for the filter drop-down
    statuses = db.query(
        "SELECT status FROM shipment_status GROUP BY status ORDER BY min(seq_no), status")

    return render_template("shipments/list.html", shipments=shipments, statuses=statuses,
                           q=search, status=status, direction=direction)


@bp.route("/<int:shipment_id>")
@login_required
def detail(shipment_id):
    """Screen: Shipment detail. READ only (plus the Next status button, which POSTs to advance())."""
    shipment = db.query(
        """
        SELECT s.*, p.party_name AS customer, k.billing_basis, e.full_name AS csm_name,
               b.branch_name, po.port_name AS origin_port, pd.port_name AS dest_port,
               ca.party_name AS clearing_agent,
               o.load_type, o.vessel_name, o.voyage_no, sl.party_name AS shipping_line,
               a.flight_no, al.party_name AS airline,
               v.chargeable_qty, v.charge_unit, v.containers
          FROM shipment s
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN party p    ON p.party_id = k.customer_id
          JOIN employee e ON e.employee_id = s.csm_id
          JOIN branch b   ON b.branch_id = s.branch_id
          LEFT JOIN port po ON po.port_id = s.origin_port_id
          LEFT JOIN port pd ON pd.port_id = s.dest_port_id
          LEFT JOIN party ca ON ca.party_id = s.clearing_agent_id
          LEFT JOIN ocean_shipment o ON o.shipment_id = s.shipment_id
          LEFT JOIN party sl ON sl.party_id = o.shipping_line_id
          LEFT JOIN air_shipment a ON a.shipment_id = s.shipment_id
          LEFT JOIN party al ON al.party_id = a.airline_id
          LEFT JOIN v_shipment_chargeable v ON v.shipment_id = s.shipment_id
         WHERE s.shipment_id = %s
        """, (shipment_id,), one=True)
    if shipment is None:
        abort(404)

    # the 10 stages for this direction, used for the progress bar
    stages = db.query(
        "SELECT seq_no, status, owning_team FROM shipment_status WHERE direction = %s ORDER BY seq_no",
        (shipment["direction"],))
    current = next(st for st in stages if st["status"] == shipment["status"])
    next_stage = next((st for st in stages if st["seq_no"] == current["seq_no"] + 1), None)

    # only the team that owns the next stage (or Management) gets the button;
    # sp_advance_shipment checks the same rule again inside the database
    can_advance = next_stage is not None and session["team"] in (next_stage["owning_team"], "Management")

    log = db.query(
        """
        SELECT l.from_status, l.to_status, e.full_name AS changed_by, l.changed_on
          FROM shipment_status_log l JOIN employee e ON e.employee_id = l.changed_by
         WHERE l.shipment_id = %s ORDER BY l.log_id DESC
        """, (shipment_id,))

    return render_template("shipments/detail.html", s=shipment, stages=stages, current=current,
                           next_stage=next_stage, can_advance=can_advance, log=log)


@bp.route("/<int:shipment_id>/advance", methods=["POST"])
@login_required
def advance(shipment_id):
    """Action: Next status. UPDATE via the stored procedure sp_advance_shipment.

    If a rule blocks the move (e.g. BR6 documents not verified), PostgreSQL raises an error;
    the handler in app.py shows it as a message and returns here.
    """
    db.execute("CALL sp_advance_shipment(%s, %s)", (shipment_id, session["employee_id"]))
    new_status = db.query("SELECT status FROM shipment WHERE shipment_id = %s", (shipment_id,), one=True)
    flash("Status moved to %s." % new_status["status"], "ok")
    return redirect(url_for("shipments.detail", shipment_id=shipment_id))
