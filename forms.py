"""Small helpers for reading HTML forms."""


def blank_to_none(value):
    """Empty form fields arrive as '' - the database needs NULL instead."""
    value = (value or "").strip()
    return value or None


def missing_fields(form, required):
    """Labels of required fields that were left empty.

    `required` maps a field name to the label shown to the user.
    """
    return [label for name, label in required.items() if not blank_to_none(form.get(name))]
