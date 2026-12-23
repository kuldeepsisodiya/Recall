"""Shared local storage helpers. Everything lives in ~/.recall (or $RECALL_HOME)."""
import datetime
import os
import re
import sqlite3
import sys
from pathlib import Path

HOME = Path(os.environ.get("RECALL_HOME", "~/.recall")).expanduser()

STOP = set("""a an and are as at be been but by can could did do does explain define describe derive discuss
draw find for from give had has have how i in into is it its me my neat note of on or please state short so
such than that the their them then there these this to use using was we were what when where which who why
will with write you your sketch diagram kya hai hain ka ki ke ko se mein me aur kaise kyu kyun kyon hota hoti
hote matlab batao samjhao samjha bata do karo kab kaun yeh ye wo woh toh bhi par""".split())


def fail(message):
    sys.exit("recall: " + message)


def connect(name, schema):
    try:
        HOME.mkdir(parents=True, exist_ok=True)
        os.chmod(HOME, 0o700)
        path = HOME / name
        db = sqlite3.connect(str(path), timeout=20)
        db.row_factory = sqlite3.Row
        db.executescript(schema)
        os.chmod(path, 0o600)
        return db
    except (OSError, sqlite3.OperationalError) as error:
        fail(f"cannot use {HOME} ({error}). If this agent is sandboxed, allow writing there or set RECALL_HOME.")


def today():
    fixed = os.environ.get("RECALL_TODAY")
    return datetime.date.fromisoformat(fixed) if fixed else datetime.date.today()


def words(text):
    """Lower-case words, keeping Devanagari vowel signs attached."""
    return re.findall(r"[^\W_](?:[\w\u0900-\u097F]|-(?=\w))*", text.lower())


def terms(text):
    seen = []
    for word in words(text):
        if word not in STOP and word not in seen and (len(word) > 1 or word.isdigit()):
            seen.append(word)
    return seen


def clip(text, limit):
    text = text.strip()
    return text if len(text) <= limit else text[:limit].rsplit(" ", 1)[0] + " …"
