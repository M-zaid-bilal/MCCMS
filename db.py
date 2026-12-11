"""Database helpers: one PostgreSQL connection per web request.

Every route talks to the database only through query() and execute(),
and always passes values as %s parameters (never string formatting),
so user input can never change the meaning of the SQL.
"""
import os
from typing import Any, Literal, overload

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


Row = dict[str, Any]


@overload
def query(sql: str, params: Any = (), one: Literal[False] = False) -> list[Row]: ...
@overload
def query(sql: str, params: Any = (), *, one: Literal[True]) -> Row | None: ...


def query(sql: str, params: Any = (), one: bool = False) -> list[Row] | Row | None:
    """Run a SELECT. Returns a list of dict rows, or a single dict (or None) if one=True."""
    cur = get_conn().cursor(cursor_factory=psycopg2.extras.RealDictCursor)
    cur.execute(sql, params)
    rows = cur.fetchall()
    cur.close()
    if one:
        return rows[0] if rows else None
    return rows


def query_row(sql: str, params: Any = ()) -> Row:
    """Like query(one=True), for statements that always return a row
    (aggregates such as max/count, or a row we know exists). Raises if there is none."""
    row = query(sql, params, one=True)
    if row is None:
        raise LookupError("Expected a row but the query returned none.")
    return row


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
    "party_ntn_key": "That NTN already belongs to another party.",
    "customer_check": "A blacklisted customer must name the employee who blacklisted it.",
    "contact_check": "Enter a phone number or an email address for the contact.",
    "shipment_document_check": "BR8: a document with a discrepancy needs a note explaining it.",
    "shipment_document_check1": "A reviewed document needs a reviewer and a review date.",
    "shipment_document_check2": "The received date cannot be before the issue date.",
    "shipment_document_shipment_id_doc_type_doc_number_key":
        "That document (same type and number) is already recorded for this shipment.",
    "shipment_gd_number_key": "That GD number is already used by another shipment.",
    "shipment_check4": "An import GD number needs a Bill of Entry number.",
    "purchase_delivery_order_do_number_key": "That delivery order number is already recorded.",
    "purchase_delivery_order_check": "The received date cannot be before the issue date.",
    "payment_check": "Cash has no bank account; every other payment method needs one.",
    "payment_check1": "Cheques, pay orders, demand drafts and PSID payments need an instrument number.",
    "payment_amount_check": "The amount must be more than zero.",
    "doc_line_qty_check": "Quantity must be more than zero.",
    "doc_line_rate_check": "Rate cannot be negative.",
    "container_check": "A container needs a gate-out date before it can be returned, and the return cannot be before the gate-out.",
    "document_header_doc_no_key": "That document number already exists. Please try again.",
}


def error_message(error):
    """Text to show the user for a psycopg2 error."""
    if error.diag.constraint_name in FRIENDLY_MESSAGES:
        return FRIENDLY_MESSAGES[error.diag.constraint_name]
    # foreign-key error while deleting: some other record still points at this one
    if (error.pgcode == "23503"
            and (error.diag.message_primary or "").startswith("update or delete on table")):
        return "It cannot be deleted because other records (for example contracts, shipments or documents) still use it."
    return error.diag.message_primary or str(error)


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
