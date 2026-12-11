"""Shipment screens: list, detail, new shipment, and the "Next status" action."""
import psycopg2
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import forbid, login_required, team_required
from forms import blank_to_none, missing_fields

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
               v.chargeable_qty, v.charge_unit, v.containers,
               (SELECT count(*) FROM shipment_document d WHERE d.shipment_id = s.shipment_id) AS doc_count,
               inv.doc_id AS invoice_id, inv.doc_no AS invoice_no, inv.status AS invoice_status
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
          LEFT JOIN document_header inv ON inv.shipment_id = s.shipment_id
                AND inv.doc_type = 'SALES_INVOICE' AND inv.status <> 'Cancelled'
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
    nxt = db.query(
        """
        SELECT nxt.status, nxt.owning_team
          FROM shipment s
          JOIN shipment_status cur ON cur.direction = s.direction AND cur.status = s.status
          JOIN shipment_status nxt ON nxt.direction = s.direction AND nxt.seq_no = cur.seq_no + 1
         WHERE s.shipment_id = %s
        """, (shipment_id,), one=True)
    if nxt is not None and session["team"] not in (nxt["owning_team"], "Management"):
        forbid((nxt["owning_team"], "Management"), 'moving a shipment to "%s"' % nxt["status"])
    db.execute("CALL sp_advance_shipment(%s, %s)", (shipment_id, session["employee_id"]))
    new_status = db.query_row("SELECT status FROM shipment WHERE shipment_id = %s", (shipment_id,))
    flash("Status moved to %s." % new_status["status"], "ok")
    return redirect(url_for("shipments.detail", shipment_id=shipment_id))


# ---------------------------------------------------------------- new shipment
def new_shipment_lookups():
    """The drop-down lists for the New shipment form."""
    return {
        # contracts that can open a shipment today for an Active customer (BR4 re-checks this)
        "contracts": db.query(
            """
            SELECT k.contract_id, p.party_name, k.billing_basis, k.end_date
              FROM contract k
              JOIN customer c ON c.party_id = k.customer_id
              JOIN party p    ON p.party_id = k.customer_id
             WHERE k.status = 'Active' AND c.status = 'Active'
               AND current_date BETWEEN k.start_date AND k.end_date
             ORDER BY p.party_name
            """),
        "csms": db.query(
            "SELECT employee_id, full_name FROM employee WHERE team = 'CSM' AND is_active ORDER BY full_name"),
        "branches": db.query("SELECT branch_id, branch_name FROM branch ORDER BY branch_name"),
        "incoterms": db.query("SELECT incoterm_code, description FROM incoterm ORDER BY incoterm_code"),
        "ports": db.query("SELECT port_id, port_code, port_name, port_kind FROM port ORDER BY port_name"),
        "agents": db.query(
            "SELECT party_id, party_name FROM supplier JOIN party USING (party_id) "
            "WHERE supplier_type = 'Clearing Agent' ORDER BY party_name"),
        "airlines": db.query(
            "SELECT party_id, party_name FROM supplier JOIN party USING (party_id) "
            "WHERE supplier_type = 'Airline' ORDER BY party_name"),
        "shipping_lines": db.query(
            "SELECT party_id, party_name FROM shipping_line JOIN party USING (party_id) ORDER BY party_name"),
        "container_types": db.query(
            "SELECT container_type_code, description FROM container_type ORDER BY container_type_code"),
    }


def show_new_shipment_form(form):
    """Render the form. `form` holds earlier input so nothing is lost after an error."""
    default_branch = db.query_row("SELECT branch_id FROM employee WHERE employee_id = %s",
                                  (session["employee_id"],))["branch_id"]
    return render_template("shipments/new.html", f=form, default_branch=default_branch,
                           **new_shipment_lookups())


@bp.route("/new", methods=["GET", "POST"])
@team_required("CSM", "Management")
def new_shipment():
    """Screen: New shipment. CREATE.

    Writes one row to shipment plus its mode subtype rows (air_shipment, or ocean_shipment and
    then fcl_shipment / lcl_shipment) in a single transaction. Triggers check the rules:
    BR4 (active contract and customer), BR19 (port kind matches mode), BR10 (FCL needs a
    container, checked at commit) and the LCL size limits.
    """
    if request.method == "GET":
        return show_new_shipment_form({})

    f = request.form
    mode, load_type = f.get("mode"), f.get("load_type")

    # required fields depend on mode and load type
    required = {"contract_id": "contract", "csm_id": "CSM", "branch_id": "branch",
                "direction": "direction", "mode": "mode"}
    if mode == "Ocean":
        required.update({"load_type": "load type", "shipping_line_id": "shipping line"})
    if mode == "Ocean" and load_type == "FCL":
        required.update({"container_no": "container number", "container_type_code": "container type",
                         "seal_no": "seal number", "tare_weight_kg": "container tare weight",
                         "cargo_weight_kg": "container cargo weight"})
    missing = missing_fields(f, required)
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return show_new_shipment_form(f)

    try:
        # next job number: R-13474, R-13475, ... (the UNIQUE constraint on job_no guards against a clash)
        job_no = db.query_row(
            "SELECT 'R-' || (coalesce(max(substring(job_no from 3)::int), 13473) + 1) AS job_no "
            "FROM shipment WHERE job_no ~ '^R-[0-9]+$'")["job_no"]

        shipment = db.execute(
            """
            INSERT INTO shipment (job_no, contract_id, csm_id, branch_id, customer_reference_no,
                   shipment_order_no, direction, mode, incoterm_code, payment_mode, origin_port_id,
                   dest_port_id, clearing_agent_id, eta, total_packages, package_type,
                   gross_weight_kg, net_weight_kg, volume_cbm)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s, %s)
            RETURNING shipment_id
            """,
            (job_no, f["contract_id"], f["csm_id"], f["branch_id"],
             blank_to_none(f.get("customer_reference_no")), blank_to_none(f.get("shipment_order_no")),
             f["direction"], mode, blank_to_none(f.get("incoterm_code")), blank_to_none(f.get("payment_mode")),
             blank_to_none(f.get("origin_port_id")), blank_to_none(f.get("dest_port_id")),
             blank_to_none(f.get("clearing_agent_id")), blank_to_none(f.get("eta")),
             blank_to_none(f.get("total_packages")), blank_to_none(f.get("package_type")),
             blank_to_none(f.get("gross_weight_kg")), blank_to_none(f.get("net_weight_kg")),
             blank_to_none(f.get("volume_cbm"))))
        shipment_id = shipment["shipment_id"]

        if mode == "Air":
            db.execute("INSERT INTO air_shipment (shipment_id, airline_id, flight_no) VALUES (%s, %s, %s)",
                       (shipment_id, blank_to_none(f.get("airline_id")), blank_to_none(f.get("flight_no"))))
        else:
            db.execute(
                "INSERT INTO ocean_shipment (shipment_id, load_type, shipping_line_id, vessel_name, voyage_no) "
                "VALUES (%s, %s, %s, %s, %s)",
                (shipment_id, load_type, f["shipping_line_id"],
                 blank_to_none(f.get("vessel_name")), blank_to_none(f.get("voyage_no"))))
            if load_type == "FCL":
                db.execute("INSERT INTO fcl_shipment (shipment_id, detention_free_days) VALUES (%s, %s)",
                           (shipment_id, blank_to_none(f.get("detention_free_days")) or 0))
                db.execute(
                    "INSERT INTO container (shipment_id, container_no, container_type_code, owner_party_id, "
                    "seal_no, tare_weight_kg, cargo_weight_kg, cargo_volume_cbm) "
                    "VALUES (%s, %s, %s, %s, %s, %s, %s, %s)",
                    (shipment_id, f["container_no"].strip().upper(), f["container_type_code"],
                     f["shipping_line_id"], f["seal_no"].strip(), f["tare_weight_kg"], f["cargo_weight_kg"],
                     blank_to_none(f.get("cargo_volume_cbm"))))
            else:
                db.execute("INSERT INTO lcl_shipment (shipment_id, hbl_no) VALUES (%s, %s)",
                           (shipment_id, blank_to_none(f.get("hbl_no"))))

        db.commit()          # deferred rules such as BR10 are checked here
    except psycopg2.Error as error:
        # keep what the user typed and show the rule that was broken
        db.rollback()
        flash(db.error_message(error), "error")
        return show_new_shipment_form(f)

    flash("Shipment %s opened." % job_no, "ok")
    return redirect(url_for("shipments.detail", shipment_id=shipment_id))
