"""Documents tab of a shipment: list, add, review and edit shipping documents.

Rows live in `shipment_document`. By rule BR17 shipment documents are never deleted, so there
is no delete action. The status trigger BR6 uses the review status: a shipment cannot move to
"Demand Sent" until the BL/AWB, commercial invoice and packing list are Verified.
"""
from datetime import date

from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for

import db
from auth import login_required, team_required
from forms import blank_to_none, missing_fields

bp = Blueprint("documents", __name__, url_prefix="/shipments/<int:shipment_id>/documents")

DOC_TYPES = ["Master BL", "House BL", "Air Waybill", "Commercial Invoice", "Packing List",
             "Import Permit", "Phytosanitary Certificate", "LC", "Authority Letter", "Other"]
REQUIRED = {"doc_type": "document type", "doc_number": "document number", "issue_date": "issue date",
            "received_on": "received date", "file_url": "file link"}


def get_shipment(shipment_id):
    shipment = db.query("SELECT shipment_id, job_no, status, mode FROM shipment WHERE shipment_id = %s",
                        (shipment_id,), one=True)
    if shipment is None:
        abort(404)
    return shipment


def get_document(shipment_id, document_id):
    document = db.query("SELECT * FROM shipment_document WHERE document_id = %s AND shipment_id = %s",
                        (document_id, shipment_id), one=True)
    if document is None:
        abort(404)
    return document


# ------------------------------------------------------------------------- list
@bp.route("/")
@login_required
def list_documents(shipment_id):
    """Screen: Documents tab. READ documents and the BR6 checklist; forms to add and review."""
    shipment = get_shipment(shipment_id)
    documents = db.query(
        """
        SELECT d.document_id, d.doc_type, d.doc_number, d.issue_date, d.received_on, d.file_url,
               d.review_status, d.discrepancy_note, e.full_name AS reviewed_by, d.reviewed_on
          FROM shipment_document d LEFT JOIN employee e ON e.employee_id = d.reviewed_by
         WHERE d.shipment_id = %s ORDER BY d.doc_type, d.doc_number
        """, (shipment_id,))
    # the three documents rule BR6 needs verified before "Demand Sent"
    core = db.query(
        """
        SELECT coalesce(bool_or(doc_type IN ('Master BL', 'House BL', 'Air Waybill')), false) AS bl,
               coalesce(bool_or(doc_type = 'Commercial Invoice'), false) AS invoice,
               coalesce(bool_or(doc_type = 'Packing List'), false) AS packing
          FROM shipment_document WHERE shipment_id = %s AND review_status = 'Verified'
        """, (shipment_id,), one=True)
    can_edit = session["team"] in ("CSM", "Management")
    return render_template("documents/list.html", s=shipment, documents=documents, core=core,
                           doc_types=DOC_TYPES, today=date.today().isoformat(), can_edit=can_edit, f={})


# -------------------------------------------------------------------------- add
@bp.route("/", methods=["POST"])
@team_required("CSM", "Management")
def add_document(shipment_id):
    """Action: add a document. CREATE (review status starts as Pending)."""
    get_shipment(shipment_id)
    f = request.form
    missing = missing_fields(f, REQUIRED)
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return redirect(url_for("documents.list_documents", shipment_id=shipment_id))
    db.execute(
        "INSERT INTO shipment_document (shipment_id, doc_type, doc_number, issue_date, file_url, received_on) "
        "VALUES (%s, %s, %s, %s, %s, %s)",
        (shipment_id, f["doc_type"], f["doc_number"].strip(), f["issue_date"], f["file_url"].strip(), f["received_on"]))
    flash("Document added. It needs review.", "ok")
    return redirect(url_for("documents.list_documents", shipment_id=shipment_id))


# ----------------------------------------------------------------------- review
@bp.route("/<int:document_id>/review", methods=["POST"])
@team_required("CSM", "Management")
def review_document(shipment_id, document_id):
    """Action: review a document. UPDATE review status, reviewer and date.

    Verified clears any old note. A Discrepancy needs a note (rule BR8, a CHECK constraint).
    """
    get_document(shipment_id, document_id)
    f = request.form
    decision = f.get("decision")
    if decision not in ("Verified", "Discrepancy"):
        flash("Choose Verify or Discrepancy.", "error")
        return redirect(url_for("documents.list_documents", shipment_id=shipment_id))
    note = blank_to_none(f.get("note")) if decision == "Discrepancy" else None
    db.execute(
        "UPDATE shipment_document SET review_status = %s, discrepancy_note = %s, reviewed_by = %s, "
        "reviewed_on = current_date WHERE document_id = %s AND shipment_id = %s",
        (decision, note, session["employee_id"], document_id, shipment_id))
    flash("Document marked %s." % decision, "ok")
    return redirect(url_for("documents.list_documents", shipment_id=shipment_id))


# ------------------------------------------------------------------------- edit
@bp.route("/<int:document_id>/edit", methods=["GET", "POST"])
@team_required("CSM", "Management")
def edit_document(shipment_id, document_id):
    """Screen: Edit document. UPDATE the document's details.

    Changing a document means it must be checked again, so the review is reset to Pending.
    """
    shipment = get_shipment(shipment_id)
    document = get_document(shipment_id, document_id)
    if request.method == "GET":
        return render_template("documents/edit.html", s=shipment, d=document, f=document, doc_types=DOC_TYPES)

    f = request.form
    missing = missing_fields(f, REQUIRED)
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return render_template("documents/edit.html", s=shipment, d=document, f=f, doc_types=DOC_TYPES)
    db.execute(
        "UPDATE shipment_document SET doc_type = %s, doc_number = %s, issue_date = %s, file_url = %s, "
        "received_on = %s, review_status = 'Pending', discrepancy_note = NULL, reviewed_by = NULL, "
        "reviewed_on = NULL WHERE document_id = %s AND shipment_id = %s",
        (f["doc_type"], f["doc_number"].strip(), f["issue_date"], f["file_url"].strip(), f["received_on"],
         document_id, shipment_id))
    flash("Document saved. It needs review again.", "ok")
    return redirect(url_for("documents.list_documents", shipment_id=shipment_id))
