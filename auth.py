"""Login checks used as decorators on routes.

Roles are not stored separately: a user's role is simply employee.team
(Management, CSM, Operations or Field), saved in the session at login.

A logged-in user who opens a page or sends a form their team may not use gets
a 403 "Insufficient permissions" page (see app.py) that names their role and the
roles that are allowed, instead of a silent redirect.
"""
from functools import wraps

from flask import abort, redirect, request, session, url_for


def forbid(allowed_teams, what="this page or action"):
    """Stop the request with 403 and a message the error page shows to the user."""
    abort(403, description="Sorry, %s is only available to %s. "
                           "You are logged in as %s (%s)."
                           % (what, " or ".join(allowed_teams), session.get("full_name"), session.get("team")))


def login_required(view):
    """Send visitors who have not logged in to the login page."""
    @wraps(view)
    def wrapped(*args, **kwargs):
        if "employee_id" not in session:
            return redirect(url_for("login", next=request.path))
        return view(*args, **kwargs)
    return wrapped


def team_required(*teams):
    """Allow only the listed teams, e.g. @team_required('Management', 'CSM')."""
    def decorator(view):
        @wraps(view)
        def wrapped(*args, **kwargs):
            if "employee_id" not in session:
                return redirect(url_for("login", next=request.path))
            if session["team"] not in teams:
                forbid(teams)
            return view(*args, **kwargs)
        return wrapped
    return decorator
