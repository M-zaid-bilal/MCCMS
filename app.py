"""MCCMS - Flask application entry point.

Run with:  python app.py   then open http://127.0.0.1:5000/
"""
import os

import psycopg2
from flask import Flask, flash, g, redirect, render_template, request, session, url_for

import db
from auth import login_required
from routes import clearance, containers, customers, documents, invoices, payments, shipments

app = Flask(__name__)
app.secret_key = os.getenv("FLASK_SECRET_KEY", "dev-only-secret")

# Close the database connection when each request ends.
app.teardown_appcontext(db.close_conn)

# Each group of screens lives in its own file under routes/.
app.register_blueprint(shipments.bp)
app.register_blueprint(documents.bp)
app.register_blueprint(customers.bp)
app.register_blueprint(clearance.bp)
app.register_blueprint(containers.bp)
app.register_blueprint(invoices.bp)
app.register_blueprint(payments.bp)


@app.after_request
def save_changes(response):
    """Commit the request's database changes, unless the request failed.

    Some rules (e.g. BR10: an FCL shipment needs a container) are checked only at
    commit time, so the commit itself can fail. Show that as a message too.
    """
    if response.status_code < 400 and "db" in g:
        try:
            db.commit()
        except psycopg2.Error as error:
            db.rollback()
            flash(db.error_message(error), "error")
            return redirect(request.referrer or url_for("dashboard"))
    return response


@app.errorhandler(psycopg2.Error)
def database_error(error):
    """Show database errors (constraint and trigger messages) as a flash message.

    Rules such as 'BR6: BL/AWB, invoice and packing list must be Verified' are
    raised by triggers inside PostgreSQL; this puts that text in front of the user
    and sends them back to the page they came from.
    """
    db.rollback()
    flash(db.error_message(error), "error")
    return redirect(request.referrer or url_for("dashboard"))


# ---------------------------------------------------------------- health check
@app.route("/health")
def health():
    """Confirms the database connection works (README step 4)."""
    rate = db.query(
        "SELECT rate_to_pkr, rate_date FROM exchange_rate "
        "WHERE currency_code = 'USD' ORDER BY rate_date DESC LIMIT 1", one=True)
    return "Database OK. Latest USD rate: %s PKR on %s" % (rate["rate_to_pkr"], rate["rate_date"])


# ----------------------------------------------------------------------- login
@app.route("/")
def home():
    return redirect(url_for("dashboard"))


@app.route("/login", methods=["GET", "POST"])
def login():
    """Pick an employee to act as. The employee's team decides what they can do."""
    if request.method == "POST":
        employee_id = request.form.get("employee_id", type=int)   # None if blank or not a number
        employee = None
        if employee_id is not None:
            employee = db.query(
                "SELECT employee_id, full_name, team FROM employee "
                "WHERE employee_id = %s AND is_active", (employee_id,), one=True)
        if employee is None:
            flash("Please choose an employee.", "error")
            return redirect(url_for("login"))
        session.clear()
        session["employee_id"] = employee["employee_id"]
        session["full_name"] = employee["full_name"]
        session["team"] = employee["team"]
        return redirect(url_for("dashboard"))

    employees = db.query(
        "SELECT employee_id, full_name, team FROM employee WHERE is_active ORDER BY team, full_name")
    return render_template("login.html", employees=employees)


@app.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


# ------------------------------------------------------------------- dashboard
@app.route("/dashboard")
@login_required
def dashboard():
    """Screen: Dashboard. READ only. What is shown depends on the logged-in team."""
    team = session["team"]

    # everyone: how many shipments are at each stage (statuses in lifecycle order, zeros included)
    by_stage = db.query(
        """
        SELECT x.status, count(s.shipment_id) AS shipments
          FROM (SELECT status, min(seq_no) AS seq FROM shipment_status GROUP BY status) x
          LEFT JOIN shipment s ON s.status = x.status
         GROUP BY x.status, x.seq ORDER BY x.seq, x.status
        """)

    # everyone: shipments whose NEXT stage belongs to the user's team (Management sees all)
    work = db.query(
        """
        SELECT s.shipment_id, s.job_no, p.party_name AS customer, s.status,
               nxt.status AS next_status, nxt.owning_team, count(*) OVER () AS total
          FROM shipment s
          JOIN shipment_status cur ON cur.direction = s.direction AND cur.status = s.status
          JOIN shipment_status nxt ON nxt.direction = s.direction AND nxt.seq_no = cur.seq_no + 1
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN party p ON p.party_id = k.customer_id
         WHERE %s = 'Management' OR nxt.owning_team = %s
         ORDER BY s.job_no LIMIT 10
        """, (team, team))

    data = {"by_stage": by_stage, "work": work}

    if team in ("CSM", "Management"):
        # documents that still need a decision, discrepancies first
        data["docs"] = db.query(
            """
            SELECT s.shipment_id, s.job_no, d.doc_type, d.doc_number, d.review_status,
                   count(*) OVER () AS total
              FROM shipment_document d JOIN shipment s USING (shipment_id)
             WHERE d.review_status <> 'Verified'
             ORDER BY (d.review_status = 'Discrepancy') DESC, d.received_on, d.document_id LIMIT 8
            """)
        # containers that left the port but have not gone back to the shipping line
        data["containers_out"] = db.query(
            """
            SELECT s.shipment_id, s.job_no, c.container_no, current_date - c.gate_out_date AS days_out,
                   count(*) OVER () AS total
              FROM container c JOIN shipment s USING (shipment_id)
             WHERE c.gate_out_date IS NOT NULL AND c.empty_return_date IS NULL
             ORDER BY c.gate_out_date, c.container_no LIMIT 8
            """)

    if team == "Management":
        # money still to collect from customers (submitted sales documents) and to pay out (submitted purchase documents)
        data["receivables"] = db.query(
            """
            SELECT coalesce(sum(t.grand_total), 0) AS billed, coalesce(sum(t.outstanding_amount), 0) AS outstanding
              FROM v_document_totals t JOIN document_header h USING (doc_id)
             WHERE h.doc_family = 'SALES' AND h.status = 'Submitted'
            """, one=True)
        data["payables"] = db.query(
            """
            SELECT coalesce(sum(t.grand_total), 0) AS billed, coalesce(sum(t.outstanding_amount), 0) AS outstanding
              FROM v_document_totals t JOIN document_header h USING (doc_id)
             WHERE h.doc_family <> 'SALES' AND h.status = 'Submitted'
            """, one=True)

    return render_template("dashboard.html", **data)


if __name__ == "__main__":
    app.run(debug=False)
