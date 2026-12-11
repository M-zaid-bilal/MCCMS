# MCCMS : Maalbardaar Customs Clearance Management System

A web application built with **Flask and PostgreSQL** for **Maalbardaar Logistics** to manage import and export customs clearance, client contracts, shipments, containers, commercial documents, duty snapshots, expenses, and payments.

## Key Features & Architecture

- **Database Schema:** 51 PostgreSQL tables organized across 7 functional groups:
  - Parties
  - Company & Staff
  - Reference & Tariff
  - Contract & Shipment Core
  - Shipment Modes & Containers
  - Commercial Documents
  - Lines, Calculations & Payments
- **Database Views:** `v_container`, `v_shipment_chargeable`, and `v_document_totals`.
- **Business Rules:** Database triggers `BR1`–`BR24` enforce business logic and data integrity.
- **Unified 10-Stage Lifecycle (Import & Export):** Both directions share a 10-step sequence (`seq_no` 1–10) in `shipment_status` (`varchar(30)`).
  - Export-specific wording is used at:
    - Stage 4: `Departed from Port of Origin`
    - Stage 8: `Arrived at Destination`
- **Currency & Exchange Rates:** Supports `PKR` and `USD` through the `currency` and `exchange_rate` tables, including `NBP TT Selling` and `Manual` rates, without external API dependencies.
- **Screens (Flask):** login, dashboard, shipments (list, detail, Next status, new shipment), documents, customs (GD number and delivery order), containers, invoices, payments and customers.
- **Roles:** there are no passwords. A user picks an employee at login, and the employee's team (`Management`, `CSM`, `Operations` or `Field`) decides what they can do.
- **Stored Procedures:** `sp_advance_shipment`, `sp_raise_invoice` and `sp_record_payment` (in `mccms_ddl.sql`).
- **Session Audit Context:** Sets `mccms.employee_id` per database session so status transitions record the acting staff member in `shipment_status_log`.

## Project Structure

```text
MCCMS/
├── .env.example        # Template for local environment variables
├── .gitignore          # Ignores .env, .venv/, __pycache__/, and OS/editor files
├── app.py              # Flask application: setup, login, dashboard, error handling
├── auth.py             # login_required / team_required decorators (roles = employee.team)
├── db.py               # PostgreSQL connection, query/execute helpers, friendly error messages
├── forms.py            # Small helpers for reading HTML form fields
├── init_db.py          # Creates database (if missing) and executes mccms_ddl.sql
├── mccms_ddl.sql       # Full DDL schema, constraints, triggers, views, stored procedures, reference data
├── requirements.txt    # Python packages (pip install -r requirements.txt)
├── seed_demo.sql       # Sample data for local testing and demos
├── seed_2.sql          # Follow-up demo data (currently matches no rows; being fixed)
├── README.md
├── routes/             # One Flask blueprint per group of screens
│   ├── shipments.py    #   list, detail, Next status, new shipment
│   ├── documents.py    #   documents tab (add, review, edit)
│   ├── clearance.py    #   GD number, Bill of Entry and delivery order (Operations)
│   ├── containers.py   #   gate-out and empty-return dates (Field)
│   ├── invoices.py     #   raise, edit lines, submit, cancel
│   ├── payments.py     #   record receipts and supplier payments
│   └── customers.py    #   customers, contacts and addresses
├── static/
│   └── style.css       # Minimal styling
└── templates/          # Jinja2 HTML templates (one folder per blueprint)
```

## Local Setup (Windows + VS Code)

### 1. Create a Virtual Environment and Install Dependencies

```powershell
cd "pathtoyourMCCMS"

python -m venv .venv

.\.venv\Scripts\Activate.ps1

pip install -r requirements.txt
```

### 2. Configure Environment Variables

Copy `.env.example` to `.env`:

```powershell
Copy-Item .env.example .env
```

Configure your local PostgreSQL credentials and Flask secret key in `.env`:

```env
DB_HOST=localhost
DB_PORT=5432
DB_NAME=mccms
DB_USER=postgres
DB_PASSWORD=your_postgres_password
FLASK_SECRET_KEY=your_random_flask_secret_key
```

### 3. Initialize the Database

Run this from the project folder (it reads `mccms_ddl.sql` by relative path):

```powershell
python init_db.py
```

`init_db.py` cannot be run twice on the same database, because the DDL uses plain `CREATE TABLE`. To start again, drop the `mccms` database first.

### 4. Load the Demo Data (optional, recommended)

```powershell
psql -h localhost -U postgres -d mccms -f seed_demo.sql
```

This adds 5 customers, 13 shipments (R-13474 to R-13486), documents, one delivery order and one invoice. It can be run more than once.

### 5. Run the Application

```powershell
python app.py
```

Open [http://127.0.0.1:5000/](http://127.0.0.1:5000/) and pick an employee to log in. Debug mode is off, so restart the app after changing a `.py` file.

### 6. Verify Database Connectivity

Visit the following endpoint in your browser:

[http://127.0.0.1:5000/health](http://127.0.0.1:5000/health)

This endpoint verifies database connectivity and retrieves the latest USD exchange rate.

## Using the App

| Team | What they can do |
|---|---|
| **Management** | Everything, including adding, editing and deleting customers |
| **CSM** | Shipments (create, documents, invoices, payments, billing and closing), view customers |
| **Operations** | Customs: GD number, Bill of Entry, delivery order |
| **Field** | Containers: gate-out and empty-return dates |

A shipment moves one step at a time through 10 stages with the **Next status** button. Only the team that owns the next stage (or Management) can press it, and the database refuses the move if a rule is not met (for example BR6: the BL/AWB, commercial invoice and packing list must be Verified before *Demand Sent*; BR9: a GD number is needed before *GD Filed*; BR16: a Submitted sales invoice is needed before *Billed*; BR12: every container must be returned before *Closed*).

Error messages shown in the browser come straight from these rules.

### Updating an existing database

`mccms_ddl.sql` is the single source of truth. If your database was created from an older copy of it, either drop and recreate it, or re-apply the changed objects (`CREATE OR REPLACE FUNCTION trg_shipment_status` and `CREATE OR REPLACE PROCEDURE sp_record_payment`, plus the three `sp_*` procedures if they are missing).

## Team Git Workflow

### Before Starting Work

Pull the latest changes from the main branch:

```powershell
git pull --rebase origin main
```

### Important Guidelines

- Never commit `.env` or `.venv/`file .
- Ensure `.env` is included in `.gitignore`.
- Keep `.env.example` updated whenever new environment variables are introduced.
- Pull the latest changes before beginning development.
- Test your changes locally before pushing them to the shared repository.

## Future Improvements

- Fix `seed_2.sql` so it matches the demo shipments.
- Add a screen for contracts (new customers cannot open shipments until a contract exists).
- Add passwords and CSRF protection.
- Document each route as development progresses.
