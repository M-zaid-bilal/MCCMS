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
- **Screens (Flask):** login (email + password), dashboard, shipments (list, detail, Next status, new shipment), documents, customs (GD number and delivery order), containers, invoices, payments and customers.
- **Login & roles:** employees log in with their work email and a password (stored only as a salted scrypt hash in `employee.password_hash`). The employee's team (`Management`, `CSM`, `Operations`, `Field` or `Accounts`) decides what they can do; anything outside it shows an **Insufficient permissions** page naming the allowed teams.
- **Security:** every POST form carries a per-session CSRF token, so other websites cannot submit forms on a logged-in user's behalf (a missing or wrong token shows *Form expired*). After **5 wrong passwords** in a row for the same email or from the same IP address, login pauses for **30 seconds**.
- **Demo mode:** `DEMO_MODE=true` in `.env` adds one-click login and a *switch user* menu in the top bar, so you can move between roles without passwords.
- **Stored Procedures:** `sp_advance_shipment`, `sp_raise_invoice` and `sp_record_payment` (in `mccms_ddl.sql`).
- **Session Audit Context:** Sets `mccms.employee_id` per database session so status transitions record the acting staff member in `shipment_status_log`.

## Project Structure

```text
MCCMS/
├── .env.example        # Template for local environment variables
├── .gitignore          # Ignores .env, .venv/, __pycache__/, and OS/editor files
├── app.py              # Flask application: setup, login, demo mode, dashboard, error pages
├── auth.py             # login_required / team_required decorators, 403 'Insufficient permissions'
├── db.py               # PostgreSQL connection, query/execute helpers, friendly error messages
├── forms.py            # Small helpers for reading HTML form fields
├── init_db.py          # Creates database (if missing) and executes mccms_ddl.sql
├── update_db.py        # Updates an existing database (password column, functions, procedures)
├── set_password.py     # Sets or resets an employee's (or a client portal contact's) password
├── security.py         # CSRF tokens and the 5-attempt / 30-second login cool-off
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
│   ├── portal.py       #   client portal: customers see their own shipments and invoices
│   └── customers.py    #   customers, contacts and addresses
├── static/
│   └── style.css       # App theme (colours and spacing set once as CSS variables at the top)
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
DEMO_MODE=false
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

It also gives every demo employee the password **`Demo@1234`**:

| Email | Team |
|---|---|
| `ayesha.siddiq@maalbardaar.pk` | Management |
| `bilal.ahmed@maalbardaar.pk` | CSM |
| `hina.siddiqui@maalbardaar.pk` | CSM |
| `sana.tariq@maalbardaar.pk` | Operations |
| `kamran.raza@maalbardaar.pk` | Field |
| `faraz.qureshi@maalbardaar.pk` | Accounts |

To set your own password for an employee (you are asked for it twice; it is never shown):

```powershell
python set_password.py ayesha.siddiq@maalbardaar.pk
```

An employee with no password cannot log in (except in demo mode).

The **client portal** ([/portal/login](http://127.0.0.1:5000/portal/login)) uses the same password, `Demo@1234`, for each customer's main contact, for example `t.mahmood@indusprecision.pk` (Indus Precision Textiles). To give a customer contact portal access, or reset it:

```powershell
python set_password.py --portal t.mahmood@indusprecision.pk
```

### 5. Run the Application

```powershell
python app.py
```

Open [http://127.0.0.1:5000/](http://127.0.0.1:5000/) and log in with an email and password from step 4. Debug mode is off, so restart the app after changing a `.py` file.

### 6. Verify Database Connectivity

Visit the following endpoint in your browser:

[http://127.0.0.1:5000/health](http://127.0.0.1:5000/health)

This endpoint verifies database connectivity and retrieves the latest USD exchange rate.

### Demo mode (optional)

Set `DEMO_MODE=true` in `.env` and restart the app. The login page then lists every employee for one-click login (no password), and a **Demo · switch user** menu appears in the top bar to jump between roles. With `DEMO_MODE=false` (the default) a password is always required and the demo routes return 404. **Never turn demo mode on for real use**: anyone could log in as anyone.

### Security notes

- **Forms:** add `{{ csrf_field() }}` inside every new `<form method="post">`, or the request is refused with *Form expired*. Log out is a POST button for the same reason.
- **Login cool-off:** the limits are `MAX_FAILURES` and `COOLDOWN_SECONDS` in `security.py`.

## Using the App

| Team | What they can do |
|---|---|
| **Management** | Everything, including adding, editing and deleting customers |
| **CSM** | Shipments (create, documents, stages 1-4 and closing), view customers, view invoices (read-only) |
| **Operations** | Customs: GD number, Bill of Entry, delivery order |
| **Field** | Containers: gate-out and empty-return dates |
| **Accounts** | Invoices (raise, edit lines, submit, cancel), payments (customer receipts and supplier payments), moving a shipment to *Billed* |

A shipment moves one step at a time through 10 stages with the **Next status** button. Only the team that owns the next stage (or Management) can press it, and the database refuses the move if a rule is not met (for example BR6: the BL/AWB, commercial invoice and packing list must be Verified before *Demand Sent*; BR9: a GD number is needed before *GD Filed*; BR16: a Submitted sales invoice is needed before *Billed*; BR12: every container must be returned before *Closed*).

Error messages shown in the browser come straight from these rules. Opening a screen or sending an action that your team may not use shows an **Insufficient permissions** page, for example *"Sorry, moving a shipment to "GD Filed" is only available to Operations or Management. You are logged in as Bilal Ahmed (CSM)."*

### Client portal

Customers log in at **/portal/login** with the email of one of their contacts. They see only their own shipments: the stage each one is at, key dates, which documents were received and whether they were verified, and their submitted invoices with the balance still due. They cannot change anything. Draft invoices and internal notes are not shown. A portal login cannot open any staff screen, and a customer who tries another customer's shipment gets *Not found*. Both login pages have **Staff | Client** tabs. In demo mode the login pages also list the customer contacts for one-click login.

### Updating an existing database

`mccms_ddl.sql` is the single source of truth. If your database was created from an older copy of it, run:

```powershell
python update_db.py
```

This adds the `password_hash` and `contact.portal_password_hash` columns if they are missing, allows the `Accounts` team (and gives it stage 9, *Billed*), and re-creates every trigger function and stored procedure (`sp_advance_shipment`, `sp_raise_invoice`, `sp_record_payment`) from `mccms_ddl.sql`. It keeps your data and is safe to run again. Then run `seed_demo.sql` (step 4) to give the demo employees and client contacts their password. If you see *procedure sp_advance_shipment does not exist* when pressing **Next status**, this is the fix. New tables or columns still need a fresh database (drop `mccms`, then steps 3 and 4).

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
- Move the login-attempt counters to a shared store (e.g. Redis) if the app is ever run with several worker processes; they are in memory and reset on restart.
- Document each route as development progresses.
