"""Login checks used as decorators on routes.

Roles are not stored separately: a user's role is simply employee.team
(Management, CSM, Operations or Field), saved in the session at login.
"""
from functools import wraps

from flask import flash, redirect, session, url_for


def login_required(view):
    """Send visitors who have not picked an employee to the login page."""
    @wraps(view)
    def wrapped(*args, **kwargs):
        if "employee_id" not in session:
            return redirect(url_for("login"))
        return view(*args, **kwargs)
    return wrapped


def team_required(*teams):
    """Allow only the listed teams, e.g. @team_required('Management', 'CSM')."""
    def decorator(view):
        @wraps(view)
        def wrapped(*args, **kwargs):
            if "employee_id" not in session:
                return redirect(url_for("login"))
            if session["team"] not in teams:
                flash("Your role (%s) cannot open that page." % session["team"], "error")
                return redirect(url_for("dashboard"))
            return view(*args, **kwargs)
        return wrapped
    return decorator
