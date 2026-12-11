"""Customer screens: list, add, view, edit, delete.

A customer is a row in `party` (name, NTN, country) plus a row in `customer`
(status, demand format, account manager). Contacts and addresses belong to the
party and are managed on the customer's view page.
"""
import psycopg2
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import team_required
from forms import blank_to_none, missing_fields

bp = Blueprint("customers", __name__, url_prefix="/customers")

DEMAND_FORMATS = ["Duty Demand", "Demand Letter", "Duty Assessment Sheet"]


def get_customer(party_id):
    """One customer (party + customer columns), or a 404 page."""
    customer = db.query(
        """
        SELECT p.party_id, p.party_name, p.party_kind, p.ntn, p.gst_no, p.country, p.is_active,
               c.status, c.demand_format, c.account_manager_id, m.full_name AS account_manager,
               b.full_name AS status_changed_by
          FROM party p
          JOIN customer c ON c.party_id = p.party_id
          LEFT JOIN employee m ON m.employee_id = c.account_manager_id
          LEFT JOIN employee b ON b.employee_id = c.status_changed_by
         WHERE p.party_id = %s
        """, (party_id,), one=True)
    if customer is None:
        abort(404)
    return customer


# ------------------------------------------------------------------------ list
@bp.route("/")
@team_required("Management", "CSM")
def list_customers():
    """Screen: Customers list. READ. Search by name or NTN, filter by status."""
    search = request.args.get("q", "").strip()
    status = request.args.get("status", "")
    customers = db.query(
        """
        SELECT p.party_id, p.party_name, p.ntn, p.country, p.is_active, c.status,
               m.full_name AS account_manager,
               (SELECT count(*) FROM contract k WHERE k.customer_id = p.party_id) AS contracts,
               (SELECT count(*) FROM shipment s JOIN contract k USING (contract_id)
                 WHERE k.customer_id = p.party_id) AS shipments
          FROM party p
          JOIN customer c ON c.party_id = p.party_id
          LEFT JOIN employee m ON m.employee_id = c.account_manager_id
         WHERE (%(q)s = '' OR p.party_name ILIKE '%%' || %(q)s || '%%' OR p.ntn ILIKE '%%' || %(q)s || '%%')
           AND (%(status)s = '' OR c.status = %(status)s)
         ORDER BY p.party_name
        """, {"q": search, "status": status})
    return render_template("customers/list.html", customers=customers, q=search, status=status)


# ------------------------------------------------------------------------- view
@bp.route("/<int:party_id>")
@team_required("Management", "CSM")
def detail(party_id):
    """Screen: Customer view. READ customer, contacts, addresses, contracts and shipments."""
    customer = get_customer(party_id)
    contacts = db.query(
        "SELECT contact_id, contact_name, phone, email, is_primary FROM contact "
        "WHERE party_id = %s ORDER BY is_primary DESC, contact_name", (party_id,))
    addresses = db.query(
        "SELECT address_id, address_type, line_1, line_2, city, country, is_primary FROM address "
        "WHERE party_id = %s ORDER BY address_type, is_primary DESC", (party_id,))
    contracts = db.query(
        "SELECT contract_id, start_date, end_date, billing_basis, agency_fee, margin_percent, "
        "payment_terms_days, status FROM contract WHERE customer_id = %s ORDER BY start_date DESC", (party_id,))
    shipments = db.query(
        "SELECT s.shipment_id, s.job_no, s.direction, s.mode, s.status FROM shipment s "
        "JOIN contract k USING (contract_id) WHERE k.customer_id = %s ORDER BY s.job_no DESC", (party_id,))
    return render_template("customers/detail.html", c=customer, contacts=contacts, addresses=addresses,
                           contracts=contracts, shipments=shipments)


# ---------------------------------------------------------------- add and edit
def show_form(form, party_id=None):
    """Render the add/edit form; `form` holds the values to show."""
    managers = db.query(
        "SELECT employee_id, full_name FROM employee WHERE team = 'CSM' AND is_active ORDER BY full_name")
    return render_template("customers/form.html", f=form, party_id=party_id, managers=managers,
                           demand_formats=DEMAND_FORMATS)


@bp.route("/new", methods=["GET", "POST"])
@team_required("Management")
def new_customer():
    """Screen: Add customer. CREATE a party row and its customer row in one transaction.

    The trigger trg_customer_ntn (BR1) rejects a customer that has no NTN.
    """
    if request.method == "GET":
        return show_form({"party_kind": "Organisation", "country": "Pakistan", "demand_format": "Duty Demand"})

    f = request.form
    missing = missing_fields(f, {"party_name": "name", "party_kind": "kind", "country": "country",
                                 "demand_format": "demand format"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return show_form(f)
    try:
        party = db.execute(
            "INSERT INTO party (party_name, party_kind, ntn, gst_no, country) "
            "VALUES (%s, %s, %s, %s, %s) RETURNING party_id",
            (f["party_name"].strip(), f["party_kind"], blank_to_none(f.get("ntn")),
             blank_to_none(f.get("gst_no")), f["country"].strip()))
        db.execute(
            "INSERT INTO customer (party_id, demand_format, account_manager_id) VALUES (%s, %s, %s)",
            (party["party_id"], f["demand_format"], blank_to_none(f.get("account_manager_id"))))
        db.commit()
    except psycopg2.Error as error:
        db.rollback()
        flash(db.error_message(error), "error")
        return show_form(f)
    flash("Customer %s added." % f["party_name"].strip(), "ok")
    return redirect(url_for("customers.detail", party_id=party["party_id"]))


@bp.route("/<int:party_id>/edit", methods=["GET", "POST"])
@team_required("Management")
def edit_customer(party_id):
    """Screen: Edit customer. UPDATE party and customer.

    Changing the status to Blacklisted records who did it (status_changed_by), because the
    table requires it. A blacklisted customer can no longer open shipments (BR4).
    """
    current = get_customer(party_id)
    if request.method == "GET":
        return show_form(dict(current, is_active="on" if current["is_active"] else ""), party_id)

    f = request.form
    missing = missing_fields(f, {"party_name": "name", "party_kind": "kind", "country": "country",
                                 "demand_format": "demand format", "status": "status"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return show_form(f, party_id)
    try:
        db.execute(
            "UPDATE party SET party_name = %s, party_kind = %s, ntn = %s, gst_no = %s, country = %s, "
            "is_active = %s WHERE party_id = %s",
            (f["party_name"].strip(), f["party_kind"], blank_to_none(f.get("ntn")),
             blank_to_none(f.get("gst_no")), f["country"].strip(), f.get("is_active") == "on", party_id))
        db.execute(
            "UPDATE customer SET demand_format = %s, account_manager_id = %s, status = %s, "
            "status_changed_by = CASE WHEN status <> %s THEN %s ELSE status_changed_by END "
            "WHERE party_id = %s",
            (f["demand_format"], blank_to_none(f.get("account_manager_id")), f["status"],
             f["status"], session["employee_id"], party_id))
        db.commit()
    except psycopg2.Error as error:
        db.rollback()
        flash(db.error_message(error), "error")
        return show_form(f, party_id)
    flash("Customer saved.", "ok")
    return redirect(url_for("customers.detail", party_id=party_id))


# ----------------------------------------------------------------------- delete
@bp.route("/<int:party_id>/delete", methods=["POST"])
@team_required("Management")
def delete_customer(party_id):
    """Action: Delete customer. DELETE contacts, addresses, customer and party in one transaction.

    The database refuses if contracts, shipments or documents still use the customer; the whole
    delete is then rolled back and the reason is shown. Use Blacklisted/inactive in that case.
    """
    customer = get_customer(party_id)
    db.execute("DELETE FROM contact WHERE party_id = %s", (party_id,))
    db.execute("DELETE FROM address WHERE party_id = %s", (party_id,))
    db.execute("DELETE FROM customer WHERE party_id = %s", (party_id,))
    db.execute("DELETE FROM party WHERE party_id = %s", (party_id,))
    flash("Customer %s deleted." % customer["party_name"], "ok")
    return redirect(url_for("customers.list_customers"))


# ------------------------------------------------------- contacts and addresses
@bp.route("/<int:party_id>/contacts", methods=["POST"])
@team_required("Management")
def add_contact(party_id):
    """Action: add a contact. CREATE. A new primary contact replaces the old primary one."""
    get_customer(party_id)
    f = request.form
    missing = missing_fields(f, {"contact_name": "contact name"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return redirect(url_for("customers.detail", party_id=party_id))
    primary = f.get("is_primary") == "on"
    if primary:
        db.execute("UPDATE contact SET is_primary = false WHERE party_id = %s", (party_id,))
    db.execute(
        "INSERT INTO contact (party_id, contact_name, phone, email, is_primary) VALUES (%s, %s, %s, %s, %s)",
        (party_id, f["contact_name"].strip(), blank_to_none(f.get("phone")), blank_to_none(f.get("email")), primary))
    flash("Contact added.", "ok")
    return redirect(url_for("customers.detail", party_id=party_id))


@bp.route("/<int:party_id>/contacts/<int:contact_id>/delete", methods=["POST"])
@team_required("Management")
def delete_contact(party_id, contact_id):
    """Action: delete a contact. DELETE."""
    get_customer(party_id)
    db.execute("DELETE FROM contact WHERE contact_id = %s AND party_id = %s", (contact_id, party_id))
    flash("Contact deleted.", "ok")
    return redirect(url_for("customers.detail", party_id=party_id))


@bp.route("/<int:party_id>/addresses", methods=["POST"])
@team_required("Management")
def add_address(party_id):
    """Action: add an address. CREATE. A new primary address replaces the old primary of that type."""
    get_customer(party_id)
    f = request.form
    missing = missing_fields(f, {"address_type": "address type", "line_1": "address line", "city": "city",
                                 "country": "country"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return redirect(url_for("customers.detail", party_id=party_id))
    primary = f.get("is_primary") == "on"
    if primary:
        db.execute("UPDATE address SET is_primary = false WHERE party_id = %s AND address_type = %s",
                   (party_id, f["address_type"]))
    db.execute(
        "INSERT INTO address (party_id, address_type, line_1, line_2, city, country, is_primary) "
        "VALUES (%s, %s, %s, %s, %s, %s, %s)",
        (party_id, f["address_type"], f["line_1"].strip(), blank_to_none(f.get("line_2")),
         f["city"].strip(), f["country"].strip(), primary))
    flash("Address added.", "ok")
    return redirect(url_for("customers.detail", party_id=party_id))


@bp.route("/<int:party_id>/addresses/<int:address_id>/delete", methods=["POST"])
@team_required("Management")
def delete_address(party_id, address_id):
    """Action: delete an address. DELETE."""
    get_customer(party_id)
    db.execute("DELETE FROM address WHERE address_id = %s AND party_id = %s", (address_id, party_id))
    flash("Address deleted.", "ok")
    return redirect(url_for("customers.detail", party_id=party_id))
