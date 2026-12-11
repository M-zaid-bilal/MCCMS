"""MCCMS - Flask application entry point.

Run with:  python app.py   then open http://127.0.0.1:5000/
"""
import os

import psycopg2
from flask import Flask, flash, g, redirect, render_template, request, session, url_for

import db
from auth import login_required
from routes import shipments

app = Flask(__name__)
app.secret_key = os.getenv("FLASK_SECRET_KEY", "dev-only-secret")

# Close the database connection when each request ends.
app.teardown_appcontext(db.close_conn)

# Each group of screens lives in its own file under routes/.
app.register_blueprint(shipments.bp)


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
    # Placeholder: the real dashboard (shipments by stage etc.) is the next screen.
    return render_template("dashboard.html")


if __name__ == "__main__":
    app.run(debug=True)
