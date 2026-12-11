"""Payments: money received from customers (against sales invoices) and paid to suppliers.

Recording a payment uses the stored procedure sp_record_payment. The procedure picks the kind
(Receipt for sales documents, Payment for purchase documents), spreads the amount over the
document's lines and refuses an amount larger than what is outstanding. Only Submitted
documents can be paid.
"""
from datetime import date
from decimal import ROUND_HALF_UP, Decimal

from flask import Blueprint, flash, redirect, render_template, request, url_for

import db
from auth import team_required
from forms import blank_to_none, missing_fields, to_decimal

bp = Blueprint("payments", __name__, url_prefix="/payments")

METHODS = ["Cash", "Bank Transfer", "Cheque", "Pay Order", "Demand Draft", "PSID Online"]


@bp.route("/")
@team_required("Accounts", "Management")
def list_payments():
    """Screen: Payments. READ open documents and payment history; form to record a payment."""
    open_documents = db.query(
        """
        SELECT h.doc_id, h.doc_no, h.doc_family, p.party_name, s.job_no, t.grand_total, t.outstanding_amount
          FROM document_header h
          JOIN v_document_totals t ON t.doc_id = h.doc_id
          JOIN party p ON p.party_id = h.party_id
          LEFT JOIN shipment s ON s.shipment_id = h.shipment_id
         WHERE h.status = 'Submitted' AND t.outstanding_amount > 0
         ORDER BY h.doc_family DESC, h.doc_date, h.doc_id
        """)
    history = db.query(
        """
        SELECT p.payment_id, p.payment_kind, p.paid_on, pt.party_name, p.method, p.instrument_no,
               b.bank_name, p.amount,
               (SELECT string_agg(DISTINCT h.doc_no, ', ')
                  FROM payment_allocation a
                  JOIN doc_line l ON l.line_id = a.line_id
                  JOIN document_header h ON h.doc_id = l.doc_id
                 WHERE a.payment_id = p.payment_id) AS documents
          FROM payment p
          JOIN party pt ON pt.party_id = p.party_id
          LEFT JOIN bank_account b ON b.bank_account_id = p.bank_account_id
         ORDER BY p.paid_on DESC, p.payment_id DESC LIMIT 50
        """)
    banks = db.query(
        "SELECT bank_account_id, bank_name, account_no FROM bank_account "
        "WHERE owner_company_id IS NOT NULL ORDER BY bank_name")
    return render_template("payments/list.html", open_documents=open_documents, history=history, banks=banks,
                           methods=METHODS, chosen=request.args.get("doc_id", type=int),
                           today=date.today().isoformat())


@bp.route("/", methods=["POST"])
@team_required("Accounts", "Management")
def record_payment():
    """Action: record a payment. CREATE via the stored procedure sp_record_payment.

    Cash has no bank account; every other method needs one (a CHECK constraint), and cheques,
    pay orders, drafts and PSID payments need an instrument number (another CHECK).
    """
    f = request.form
    back = redirect(url_for("payments.list_payments"))
    missing = missing_fields(f, {"doc_id": "document", "amount": "amount", "paid_on": "payment date"})
    if missing:
        flash("Please fill in: " + ", ".join(missing) + ".", "error")
        return back
    method = f.get("method")
    if method not in METHODS:
        flash("Choose a payment method.", "error")
        return back
    amount = to_decimal(f["amount"])
    if amount is None:
        flash("The amount must be a number.", "error")
        return back
    amount = amount.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)
    if amount <= 0:
        flash("The amount must be more than zero.", "error")
        return back
    bank_id = None if method == "Cash" else f.get("bank_account_id", type=int)

    row = db.execute("CALL sp_record_payment(%s, %s, %s, %s, %s, %s, NULL)",
                     (f.get("doc_id", type=int), method, blank_to_none(f.get("instrument_no")), amount,
                      f["paid_on"], bank_id))
    flash("Payment %d recorded: PKR %s." % (row["p_payment_id"], "{:,.2f}".format(amount)), "ok")
    return back
