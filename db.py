"""Database helpers: one PostgreSQL connection per web request.

Every route talks to the database only through query() and execute(),
and always passes values as %s parameters (never string formatting),
so user input can never change the meaning of the SQL.
"""
import os

import psycopg2
import psycopg2.extras
from dotenv import load_dotenv
from flask import g, session

load_dotenv()


def get_conn():
    """Open the connection on first use in a request and reuse it after that."""
    if "db" not in g:
        g.db = psycopg2.connect(
            host=os.getenv("DB_HOST"),
            port=os.getenv("DB_PORT"),
            dbname=os.getenv("DB_NAME"),
            user=os.getenv("DB_USER"),
            password=os.getenv("DB_PASSWORD"),
        )
    return g.db


def query(sql, params=(), one=False):
    """Run a SELECT. Returns a list of dict rows, or a single dict (or None) if one=True."""
    cur = get_conn().cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur.execute(sql, params)
    rows = cur.fetchall()
    cur.close()
    if one:
        return rows[0] if rows else None
    return rows


def execute(sql, params=()):
    """Run an INSERT / UPDATE / DELETE / CALL.

    Returns the first row as a dict when the statement has RETURNING, else None.
    Before every write we tell the database which employee is acting. The
    shipment status trigger reads this to fill shipment_status_log.changed_by.
    The 'true' makes the setting last only for the current transaction.
    """
    cur = get_conn().cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    if "employee_id" in session:
        cur.execute("SELECT set_config('mccms.employee_id', %s, true)",
                    (str(session["employee_id"]),))
    cur.execute(sql, params)
    row = cur.fetchone() if cur.description else None
    cur.close()
    return row


# Plain-English text for constraint names that users are likely to hit.
# Messages raised by our own triggers (BR4, BR6 ...) are already readable and pass through unchanged.
FRIENDLY_MESSAGES = {
    "shipment_check": "Net weight cannot be more than gross weight.",
    "shipment_check1": "Origin and destination ports must be different.",
    "shipment_contract_id_fkey": "That contract does not exist.",
    "shipment_job_no_key": "That job number already exists. Please try again.",
    "container_container_no_check": "Container number must be 3 letters, then U, J or Z, then 7 digits (e.g. MSKU1234567).",
    "uq_one_bill_per_shipment": "This shipment already has a bill.",
}


def error_message(error):
    """Text to show the user for a psycopg2 error."""
    return (FRIENDLY_MESSAGES.get(error.diag.constraint_name)
            or error.diag.message_primary or str(error))


def commit():
    get_conn().commit()


def rollback():
    get_conn().rollback()


def close_conn(exception=None):
    """Called by Flask at the end of every request. Closing an uncommitted
    connection rolls it back, so a failed request never leaves half-saved data."""
    conn = g.pop("db", None)
    if conn is not None:
        conn.close()
