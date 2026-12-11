"""Containers screen of a shipment (Field): record gate-out and empty-return dates.

Rules behind this screen (all enforced by the database):
  - the shipment cannot move to "Gate Out" until every container has a gate-out date;
  - a container cannot be returned before it left the port (CHECK on the container row);
  - BR12: the shipment cannot be Closed while a container has no empty-return date.
Only FCL shipments have containers. The forms are open from stage 7 (DO Obtained) to stage 9 (Billed).
"""
from datetime import date

from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import login_required, team_required
from forms import blank_to_none, missing_fields

bp = Blueprint("containers", __name__, url_prefix="/shipments/<int:shipment_id>/containers")

FIRST_STAGE, LAST_STAGE = 7, 9


def get_shipment(shipment_id):
    shipment = db.query(
        "SELECT s.shipment_id, s.job_no, s.status, st.seq_no "
        "FROM shipment s JOIN shipment_status st ON st.direction = s.direction AND st.status = s.status "
        "WHERE s.shipment_id = %s", (shipment_id,), one=True)
    if shipment is None:
        abort(404)
    return shipment


@bp.route("/")
@login_required
def show(shipment_id):
    """Screen: Containers. READ the containers and their dates; Field/Management can record the dates."""
    shipment = get_shipment(shipment_id)
    containers = db.query(
        """
        SELECT container_no, container_type_code, seal_no, vgm_kg, gate_out_date, empty_return_date,
               current_date - gate_out_date AS days_out
          FROM v_container WHERE shipment_id = %s ORDER BY container_no
        """, (shipment_id,))
    return render_template(
        "containers/page.html", s=shipment, containers=containers, today=date.today().isoformat(),
        can_edit=session["team"] in ("Field", "Management"),
        is_open=FIRST_STAGE <= shipment["seq_no"] <= LAST_STAGE)


@bp.route("/<container_no>/dates", methods=["POST"])
@team_required("Field", "Management")
def save_dates(shipment_id, container_no):
    """Action: record gate-out and empty-return dates. UPDATE on container."""
    shipment = get_shipment(shipment_id)
    back = redirect(url_for("containers.show", shipment_id=shipment_id))
    if not FIRST_STAGE <= shipment["seq_no"] <= LAST_STAGE:
        flash("Container dates can only be recorded from stage %d to stage %d (this shipment is at stage %d, %s)."
              % (FIRST_STAGE, LAST_STAGE, shipment["seq_no"], shipment["status"]), "error")
        return back
    missing = missing_fields(request.form, {"gate_out_date": "gate-out date"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return back
    row = db.execute(
        "UPDATE container SET gate_out_date = %s, empty_return_date = %s "
        "WHERE shipment_id = %s AND container_no = %s RETURNING container_no",
        (request.form["gate_out_date"], blank_to_none(request.form.get("empty_return_date")),
         shipment_id, container_no))
    if row is None:
        abort(404)
    flash("Dates saved for container %s." % container_no, "ok")
    return back
