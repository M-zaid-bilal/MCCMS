"""MCCMS - Flask application entry point.

Run with:  python app.py   then open http://127.0.0.1:5000/
"""
import os
from typing import Any

import psycopg2
from flask import Flask, abort, flash, g, redirect, render_template, request, session, url_for
from werkzeug.exceptions import HTTPException
from werkzeug.security import check_password_hash, generate_password_hash

import db
import security
from auth import login_required
from routes import clearance, containers, customers, documents, invoices, payments, portal, shipments

app = Flask(__name__)
app.secret_key = os.getenv("FLASK_SECRET_KEY", "dev-only-secret")
app.config.update(SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax")

# DEMO_MODE=true in .env: log in with one click (no password) and switch user from the
# top bar, for demos and testing. Never turn it on for real use.
DEMO_MODE = os.getenv("DEMO_MODE", "false").strip().lower() in ("1", "true", "yes", "on")
if DEMO_MODE:
    print(" * DEMO_MODE is ON: anyone can log in as any employee without a password.")
app.config["DEMO_MODE"] = DEMO_MODE

# Compared against when a login email is unknown (see login()).
DUMMY_HASH = generate_password_hash("not-a-real-password")

# CSRF: every POST must carry the session's token (see security.py); templates add it with {{ csrf_field() }}.
app.before_request(security.check_csrf)
app.jinja_env.globals.update(csrf_field=security.csrf_field, csrf_token=security.csrf_token)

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
app.register_blueprint(portal.bp)   # client portal, /portal


@app.context_processor
def demo_context():
    """Every template gets demo_mode, and in demo mode the employees to switch between."""
    data: dict[str, Any] = {"demo_mode": DEMO_MODE}
    if DEMO_MODE:
        data["demo_employees"] = db.query(
            "SELECT employee_id, full_name, team FROM employee WHERE is_active ORDER BY team, full_name")
        if request.endpoint == "login":     # client portal logins, listed on the login page
            data["demo_clients"] = db.query(portal.CONTACT_SQL + " WHERE ct.portal_password_hash IS NOT NULL ORDER BY p.party_name")
    return data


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


ERROR_TITLES = {400: "Form expired", 403: "Insufficient permissions", 404: "Page not found",
                405: "Action not allowed", 429: "Too many attempts"}


@app.errorhandler(HTTPException)
def http_error(error):
    """Readable error pages (403 permissions, 404 not found ...) instead of Flask's plain text."""
    if error.code is None or error.code < 400:      # e.g. the redirect that adds a missing trailing slash
        return error
    if "db" in g:
        db.rollback()
    title = ERROR_TITLES.get(error.code, error.name)
    message = error.description
    if error.code == 404:
        message = "That page or record does not exist. It may have been removed, or the link is wrong."
    return render_template("error.html", code=error.code, title=title, message=message), error.code


@app.errorhandler(500)
def server_error(error):
    return render_template("error.html", code=500, title="Something went wrong",
                           message="An unexpected error happened. Nothing was saved. Please try again."), 500


# ---------------------------------------------------------------- health check
@app.route("/health")
def health():
    """Confirms the database connection works (README step 4)."""
    rate = db.query(
        "SELECT rate_to_pkr, rate_date FROM exchange_rate "
        "WHERE currency_code = 'USD' ORDER BY rate_date DESC LIMIT 1", one=True)
    if rate is None:
        return "Database OK. No USD exchange rate recorded yet."
    return "Database OK. Latest USD rate: %s PKR on %s" % (rate["rate_to_pkr"], rate["rate_date"])


# ----------------------------------------------------------------------- login
def start_session(employee):
    """Log the employee in. A fresh session each time (no session fixation)."""
    session.clear()
    session["employee_id"] = employee["employee_id"]
    session["full_name"] = employee["full_name"]
    session["team"] = employee["team"]


def safe_next(target):
    """Only follow ?next= to a path on this site, never to another website."""
    if target and target.startswith("/") and not target.startswith("//") and "\\" not in target:
        return target
    return url_for("dashboard")


@app.route("/")
def home():
    return redirect(url_for("dashboard"))


@app.route("/login", methods=["GET", "POST"])
def login():
    """Log in with work email and password. The employee's team decides what they can do."""
    next_url = request.values.get("next", "")
    if "employee_id" in session:
        return redirect(safe_next(next_url))

    if request.method == "POST":
        email = (request.form.get("email") or "").strip().lower()
        password = request.form.get("password") or ""

        # 5 wrong passwords in a row (per email or per IP address) -> 30 second cool-off
        keys = security.throttle_keys(email)
        wait = security.seconds_locked(keys)
        if wait:
            flash("Too many failed attempts. Please wait %d seconds and try again." % wait, "error")
            return render_template("login.html", email=email, next=next_url), 429

        employee = db.query(
            "SELECT employee_id, full_name, team, password_hash FROM employee "
            "WHERE lower(email) = %s AND is_active", (email,), one=True)

        # Check against a dummy hash when the email is unknown, so the response time
        # does not reveal which emails exist.
        stored_hash = employee["password_hash"] if employee and employee["password_hash"] else DUMMY_HASH
        password_ok = check_password_hash(stored_hash, password)

        if employee is None or not employee["password_hash"] or not password_ok:
            security.record_failure(keys)
            wait = security.seconds_locked(keys)
            if wait:
                flash("Too many failed attempts. Login is paused for %d seconds." % wait, "error")
                return render_template("login.html", email=email, next=next_url), 429
            flash("Incorrect email or password.", "error")
            return render_template("login.html", email=email, next=next_url), 401

        security.clear_failures(keys)
        start_session(employee)
        return redirect(safe_next(next_url))

    return render_template("login.html", email="", next=next_url)


@app.route("/demo/login", methods=["POST"])
def demo_login():
    """DEMO_MODE only: log in (or switch to) any active employee without a password."""
    if not DEMO_MODE:
        abort(404)
    employee = db.query("SELECT employee_id, full_name, team FROM employee WHERE employee_id = %s AND is_active",
                        (request.form.get("employee_id", type=int),), one=True)
    if employee is None:
        flash("Please choose an employee.", "error")
        return redirect(url_for("login"))
    if "employee_id" in session:          # switching user from the top bar
        start_session(employee)
        flash("Switched to %s (%s)." % (employee["full_name"], employee["team"]), "ok")
        return redirect(url_for("dashboard"))
    start_session(employee)
    return redirect(safe_next(request.form.get("next")))


@app.route("/logout", methods=["POST"])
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
        SELECT x.seq, x.status, count(s.shipment_id) AS shipments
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

    data: dict[str, Any] = {"by_stage": by_stage, "work": work}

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

    if team in ("Management", "Accounts"):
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
