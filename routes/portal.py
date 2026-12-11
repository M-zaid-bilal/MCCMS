"""Client portal: customers log in and follow their own shipments, documents and invoices.

READ only. A customer logs in with the email of one of its contacts (contact.portal_password_hash).
The portal session (portal_party_id) is separate from the staff session (employee_id), so a
customer can never open a staff screen, and every query below is filtered by the logged-in
customer's party_id, so a customer only ever sees its own data (a wrong id gives 404).
"""
from functools import wraps

from flask import Blueprint, abort, current_app, flash, redirect, render_template, request, session, url_for
from werkzeug.security import check_password_hash, generate_password_hash

import db
import security

bp = Blueprint("portal", __name__, url_prefix="/portal")

DUMMY_HASH = generate_password_hash("not-a-real-password")

# a contact can use the portal only while it, its company and the customer account are active
CONTACT_SQL = """
    SELECT ct.contact_id, ct.contact_name, ct.portal_password_hash, p.party_id, p.party_name
      FROM contact ct
      JOIN party p    ON p.party_id = ct.party_id AND p.is_active
      JOIN customer c ON c.party_id = p.party_id AND c.status = 'Active'
"""


def customer_required(view):
    """Portal pages: only a logged-in customer contact."""
    @wraps(view)
    def wrapped(*args, **kwargs):
        if "portal_party_id" not in session:
            return redirect(url_for("portal.login"))
        return view(*args, **kwargs)
    return wrapped


def start_portal_session(contact):
    session.clear()                      # also ends any staff session in this browser
    session["portal_contact_id"] = contact["contact_id"]
    session["portal_party_id"] = contact["party_id"]
    session["portal_name"] = contact["contact_name"]
    session["portal_company"] = contact["party_name"]


def demo_on():
    return current_app.config.get("DEMO_MODE", False)


@bp.route("/login", methods=["GET", "POST"])
def login():
    if "portal_party_id" in session:
        return redirect(url_for("portal.home"))
    demo_contacts = db.query(CONTACT_SQL + " WHERE ct.portal_password_hash IS NOT NULL ORDER BY p.party_name") \
        if demo_on() else []

    if request.method == "POST":
        email = (request.form.get("email") or "").strip().lower()
        password = request.form.get("password") or ""
        keys = security.throttle_keys("portal:" + email)      # same 5 tries / 30 s rule as staff
        wait = security.seconds_locked(keys)
        if wait:
            flash("Too many failed attempts. Please wait %d seconds and try again." % wait, "error")
            return render_template("portal/login.html", email=email, demo_contacts=demo_contacts), 429

        contact = db.query(CONTACT_SQL + " WHERE lower(ct.email) = %s AND ct.portal_password_hash IS NOT NULL",
                           (email,), one=True)
        ok = check_password_hash(contact["portal_password_hash"] if contact else DUMMY_HASH, password)
        if contact is None or not ok:
            security.record_failure(keys)
            flash("Incorrect email or password.", "error")
            return render_template("portal/login.html", email=email, demo_contacts=demo_contacts), 401

        security.clear_failures(keys)
        start_portal_session(contact)
        return redirect(url_for("portal.home"))

    return render_template("portal/login.html", email="", demo_contacts=demo_contacts)


@bp.route("/demo/login", methods=["POST"])
def demo_login():
    """DEMO_MODE only: open the portal as a customer contact without a password."""
    if not demo_on():
        abort(404)
    contact = db.query(CONTACT_SQL + " WHERE ct.contact_id = %s AND ct.portal_password_hash IS NOT NULL",
                       (request.form.get("contact_id", type=int),), one=True)
    if contact is None:
        abort(404)
    start_portal_session(contact)
    return redirect(url_for("portal.home"))


@bp.route("/logout", methods=["POST"])
def logout():
    session.clear()
    return redirect(url_for("portal.login"))


@bp.route("/")
@customer_required
def home():
    """Screen: Portal home. The customer's shipments with their stage, and money owed."""
    party_id = session["portal_party_id"]
    shipments = db.query(
        """
        SELECT s.shipment_id, s.job_no, s.customer_reference_no, s.direction, s.mode, s.status, s.eta,
               cur.seq_no, (SELECT max(seq_no) FROM shipment_status m WHERE m.direction = s.direction) AS last_seq,
               s.closed_on
          FROM shipment s
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN shipment_status cur ON cur.direction = s.direction AND cur.status = s.status
         WHERE k.customer_id = %s AND NOT s.is_archived
         ORDER BY s.closed_on IS NOT NULL, s.job_no DESC
        """, (party_id,))
    invoices = invoice_rows(party_id)
    outstanding = sum(i["outstanding_amount"] or 0 for i in invoices)
    return render_template("portal/home.html", shipments=shipments, invoices=invoices, outstanding=outstanding,
                           open_count=sum(1 for s in shipments if s["closed_on"] is None))


def invoice_rows(party_id, shipment_id=None):
    """Submitted sales invoices of the customer (drafts are not shown to clients)."""
    return db.query(
        """
        SELECT h.doc_id, h.doc_no, h.doc_date, h.due_date, s.job_no, t.grand_total, t.outstanding_amount
          FROM document_header h
          JOIN v_document_totals t ON t.doc_id = h.doc_id
          LEFT JOIN shipment s ON s.shipment_id = h.shipment_id
         WHERE h.party_id = %s AND h.doc_type = 'SALES_INVOICE' AND h.status = 'Submitted'
           AND (%s::int IS NULL OR h.shipment_id = %s)
         ORDER BY h.doc_date DESC, h.doc_id DESC
        """, (party_id, shipment_id, shipment_id))


@bp.route("/shipments/<int:shipment_id>")
@customer_required
def shipment(shipment_id):
    """Screen: Portal shipment. Progress, key dates, documents received and the invoice."""
    party_id = session["portal_party_id"]
    s = db.query(
        """
        SELECT s.shipment_id, s.job_no, s.customer_reference_no, s.direction, s.mode, s.status,
               s.eta, s.arrival_date, s.gd_number, s.closed_on,
               po.port_name AS origin_port, pd.port_name AS dest_port, e.full_name AS csm_name, e.email AS csm_email
          FROM shipment s
          JOIN contract k ON k.contract_id = s.contract_id
          JOIN employee e ON e.employee_id = s.csm_id
          LEFT JOIN port po ON po.port_id = s.origin_port_id
          LEFT JOIN port pd ON pd.port_id = s.dest_port_id
         WHERE s.shipment_id = %s AND k.customer_id = %s AND NOT s.is_archived
        """, (shipment_id, party_id), one=True)
    if s is None:
        abort(404)          # not found, or another customer's shipment
    stages = db.query("SELECT seq_no, status FROM shipment_status WHERE direction = %s ORDER BY seq_no",
                      (s["direction"],))
    current = next(st for st in stages if st["status"] == s["status"])
    docs = db.query(
        """
        SELECT doc_type, doc_number, received_on, review_status
          FROM shipment_document WHERE shipment_id = %s ORDER BY received_on, document_id
        """, (shipment_id,))
    return render_template("portal/shipment.html", s=s, stages=stages, current=current, docs=docs,
                           invoices=invoice_rows(party_id, shipment_id))
