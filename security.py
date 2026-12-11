"""Protection against forged form submissions (CSRF) and password guessing.

CSRF: every session gets a random token. Each POST form carries it in a hidden
field ({{ csrf_field() }} in the templates) and check_csrf() refuses any POST
whose token is missing or different. A page on another website cannot read the
token, so it cannot forge a form that our app will accept.

Login throttling: after MAX_FAILURES wrong passwords in a row for the same email
or from the same IP address, login is refused for COOLDOWN_SECONDS. The counters
live in memory, so they reset when the app restarts and are per process - fine
for `python app.py`; use a shared store (e.g. Redis) if you run several workers.
#For production we will use Redis as a shared store"""
import hmac
import secrets
import threading
import time

from flask import abort, request, session
from markupsafe import Markup

MAX_FAILURES = 5
COOLDOWN_SECONDS = 30


# --------------------------------------------------------------------- CSRF
def csrf_token():
    """The session's token, created on first use."""
    if "csrf_token" not in session:
        session["csrf_token"] = secrets.token_urlsafe(32)
    return session["csrf_token"]


def csrf_field():
    """The hidden <input> to put inside every POST form."""
    return Markup('<input type="hidden" name="csrf_token" value="%s">' % csrf_token())


def check_csrf():
    """Run before every request: a POST must carry the session's token."""
    if request.method in ("GET", "HEAD", "OPTIONS"):
        return
    sent = request.form.get("csrf_token") or request.headers.get("X-CSRF-Token") or ""
    expected = session.get("csrf_token") or ""
    if not expected or not hmac.compare_digest(sent, expected):
        abort(400, description="This form has expired or did not come from MCCMS, so nothing was saved. "
                               "Go back, reload the page and try again.")


# ---------------------------------------------------------- login throttling
_failures = {}             # key -> [failed attempts, locked until (time.monotonic())]
_lock = threading.Lock()


def throttle_keys(email):
    """Count failures both per email and per IP address."""
    return ("email:" + email, "ip:" + (request.remote_addr or "?"))


def seconds_locked(keys):
    """Seconds left in the cool-off for any of the keys (0 = may try)."""
    now = time.monotonic()
    with _lock:
        left = max((_failures.get(k, [0, 0])[1] - now for k in keys), default=0)
    return max(0, int(left + 0.999))


def record_failure(keys):
    """Count a wrong password. The MAX_FAILURES-th one starts the cool-off and resets the count."""
    now = time.monotonic()
    with _lock:
        for k in keys:
            entry = _failures.setdefault(k, [0, 0])
            entry[0] += 1
            if entry[0] >= MAX_FAILURES:
                entry[0], entry[1] = 0, now + COOLDOWN_SECONDS


def clear_failures(keys):
    with _lock:
        for k in keys:
            _failures.pop(k, None)
