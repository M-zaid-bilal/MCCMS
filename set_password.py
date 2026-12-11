"""Set (or reset) an employee's login password, or a customer contact's client portal password.

    python set_password.py ayesha.siddiq@maalbardaar.pk
    python set_password.py --portal t.mahmood@indusprecision.pk

You are asked for the new password twice; it is never shown or stored in plain
text. Only a salted hash (werkzeug scrypt) is saved in employee.password_hash.
Also adds the password_hash column if the database was created before it existed.
"""
import getpass
import os
import sys

import psycopg2
from dotenv import load_dotenv
from werkzeug.security import generate_password_hash

MIN_LENGTH = 8


def main():
    args = sys.argv[1:]
    portal = args[:1] == ["--portal"]
    if portal:
        args = args[1:]
    if len(args) != 1:
        print("Usage: python set_password.py <employee email>")
        print("       python set_password.py --portal <customer contact email>")
        sys.exit(1)
    email = args[0].strip().lower()

    load_dotenv()
    conn = psycopg2.connect(host=os.getenv("DB_HOST"), port=os.getenv("DB_PORT"), dbname=os.getenv("DB_NAME"),
                            user=os.getenv("DB_USER"), password=os.getenv("DB_PASSWORD"))
    with conn, conn.cursor() as cur:
        cur.execute("ALTER TABLE employee ADD COLUMN IF NOT EXISTS password_hash varchar(255)")
        cur.execute("ALTER TABLE contact ADD COLUMN IF NOT EXISTS portal_password_hash varchar(255)")
        if portal:      # only contacts of a customer can use the client portal
            cur.execute("SELECT ct.contact_id, ct.contact_name, p.party_name FROM contact ct "
                        "JOIN party p ON p.party_id = ct.party_id JOIN customer c ON c.party_id = p.party_id "
                        "WHERE lower(ct.email) = %s", (email,))
        else:
            cur.execute("SELECT employee_id, full_name, team FROM employee WHERE lower(email) = %s", (email,))
        found = cur.fetchall()
        if len(found) != 1:
            print("No %s has the email %s." % ("customer contact" if portal else "employee", email) if not found
                  else "More than one contact has the email %s." % email)
            sys.exit(1)
        employee = found[0]

        password = getpass.getpass("New password for %s (%s): " % (employee[1], employee[2]))
        if len(password) < MIN_LENGTH:
            print("The password must be at least %d characters." % MIN_LENGTH)
            sys.exit(1)
        if getpass.getpass("Type it again: ") != password:
            print("The passwords do not match.")
            sys.exit(1)

        if portal:
            cur.execute("UPDATE contact SET portal_password_hash = %s WHERE contact_id = %s",
                        (generate_password_hash(password), employee[0]))
        else:
            cur.execute("UPDATE employee SET password_hash = %s WHERE employee_id = %s",
                        (generate_password_hash(password), employee[0]))
    conn.close()
    print("Password set for %s." % employee[1])


if __name__ == "__main__":
    main()
