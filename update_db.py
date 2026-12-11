"""Bring an existing MCCMS database up to date with mccms_ddl.sql, without losing data.

    python update_db.py

Safe to run any number of times. It
  * adds employee.password_hash if the database was created before logins had passwords;
  * re-creates every function and stored procedure in mccms_ddl.sql (trigger functions
    trg_*, and sp_advance_shipment / sp_raise_invoice / sp_record_payment) with
    CREATE OR REPLACE, so rule changes in the DDL reach your database.
New tables, columns or triggers other than those still need a fresh database (see README).
"""
import os
import re
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

ROUTINE = re.compile(r"^CREATE (?:OR REPLACE )?(?:FUNCTION|PROCEDURE) .*?\$\$.*?\$\$;", re.S | re.M)


def update_statements(ddl_text):
    """The SQL statements that update an existing database, in order."""
    statements = ["ALTER TABLE employee ADD COLUMN IF NOT EXISTS password_hash varchar(255)"]
    for match in ROUTINE.finditer(ddl_text):
        statements.append(re.sub(r"^CREATE (?:OR REPLACE )?", "CREATE OR REPLACE ", match.group(0)))
    return statements


def main():
    load_dotenv()
    statements = update_statements(Path(__file__).with_name("mccms_ddl.sql").read_text(encoding="utf-8"))
    conn = psycopg2.connect(host=os.getenv("DB_HOST"), port=os.getenv("DB_PORT"), dbname=os.getenv("DB_NAME"),
                            user=os.getenv("DB_USER"), password=os.getenv("DB_PASSWORD"))
    with conn, conn.cursor() as cur:          # one transaction: all or nothing
        for sql in statements:
            cur.execute(sql)
    conn.close()
    names = [re.search(r"(?:FUNCTION|PROCEDURE) (\w+)", s).group(1) for s in statements[1:]]
    print("Database updated: password column checked, %d routines re-created (%s)." % (len(names), ", ".join(names)))


if __name__ == "__main__":
    main()
