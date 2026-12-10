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
- **Session Audit Context:** Sets `mccms.employee_id` per database session so status transitions record the acting staff member in `shipment_status_log`.

## Project Structure

```text
MCCMS/
├── .env.example        # Template for local environment variables
├── .gitignore          # Ignores .env, .venv/, __pycache__/, and OS/editor files
├── app.py              # Flask application entry point and routes
├── db.py               # PostgreSQL connection and session configuration helpers
├── init_db.py          # Creates database (if missing) and executes mccms_ddl.sql
├── mccms_ddl.sql       # Full DDL schema, constraints, triggers, views, and seed data
├── seed_demo.sql       # Sample data for local testing and demos (optional/upcoming)
├── README.md
└── templates/          # Jinja2 HTML templates
```

## Local Setup (Windows + VS Code)

### 1. Create a Virtual Environment and Install Dependencies

```powershell
cd "C:\Users\ZAID BILAL\source\repos\MCCMS"

python -m venv .venv

.\.venv\Scripts\Activate.ps1

pip install flask psycopg2-binary python-dotenv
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

### 3. Initialize the Database and Run the Application

```powershell
python init_db.py

python app.py
```

### 4. Verify Database Connectivity

Visit the following endpoint in your browser:

[http://127.0.0.1:5000/health](http://127.0.0.1:5000/health)

This endpoint verifies database connectivity and retrieves the latest USD exchange rate.

## Team Git Workflow

### Before Starting Work

Pull the latest changes from the main branch:

```powershell
git pull --rebase origin main
```

### Important Guidelines

- Never commit `.env` or `.venv/`.
- Ensure `.env` is included in `.gitignore`.
- Keep `.env.example` updated whenever new environment variables are introduced.
- Pull the latest changes before beginning development.
- Test your changes locally before pushing them to the shared repository.

## Future Improvements

- Add `seed_demo.sql` for reproducible demonstration data.
- Expand Flask routes and application functionality.
- Document application usage and available endpoints as development progresses.
