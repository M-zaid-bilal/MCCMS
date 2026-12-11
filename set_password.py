"""Set (or reset) an employee's login password.

    python set_password.py ayesha.siddiq@maalbardaar.pk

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
    if len(sys.argv) != 2:
        print("Usage: python set_password.py <employee email>")
        sys.exit(1)
    email = sys.argv[1].strip().lower()

    load_dotenv()
    conn = psycopg2.connect(host=os.getenv("DB_HOST"), port=os.getenv("DB_PORT"), dbname=os.getenv("DB_NAME"),
                            user=os.getenv("DB_USER"), password=os.getenv("DB_PASSWORD"))
    with conn, conn.cursor() as cur:
        cur.execute("ALTER TABLE employee ADD COLUMN IF NOT EXISTS password_hash varchar(255)")
        cur.execute("SELECT employee_id, full_name, team FROM employee WHERE lower(email) = %s", (email,))
        employee = cur.fetchone()
        if employee is None:
            print("No employee has the email %s." % email)
            sys.exit(1)

        password = getpass.getpass("New password for %s (%s): " % (employee[1], employee[2]))
        if len(password) < MIN_LENGTH:
            print("The password must be at least %d characters." % MIN_LENGTH)
            sys.exit(1)
        if getpass.getpass("Type it again: ") != password:
            print("The passwords do not match.")
            sys.exit(1)

        cur.execute("UPDATE employee SET password_hash = %s WHERE employee_id = %s",
                    (generate_password_hash(password), employee[0]))
    conn.close()
    print("Password set for %s." % employee[1])


if __name__ == "__main__":
    main()
