"""Sondages : un admin pose une question, chaque compte repond une fois.

Une question porte des reponses au choix (une seule ou plusieurs), une
reponse ecrite, ou les deux. L'admin voit qui a repondu quoi, et l'app le dit
a la personne avant qu'elle reponde.

Base SQLite dans <MUSIC_DIR>/.vinland/polls.db (dossier ignore par Navidrome).
"""

from __future__ import annotations

import json
import os
import secrets
import sqlite3
import threading
import time
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path

MAX_QUESTION = 200
MAX_OPTIONS = 10
MAX_OPTION = 100
MAX_TEXT = 1000

_lock = threading.Lock()

_SCHEMA = """
CREATE TABLE IF NOT EXISTS polls(
  id TEXT PRIMARY KEY, question TEXT, options TEXT, multiple INTEGER,
  allow_text INTEGER, created_at REAL, closed_at REAL);
CREATE TABLE IF NOT EXISTS answers(
  poll TEXT, user TEXT, username TEXT, choices TEXT, text TEXT,
  answered_at REAL, PRIMARY KEY(poll, user));
"""


class PollError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code


@contextmanager
def _db() -> Iterator[sqlite3.Connection]:
    root = Path(os.environ.get("MUSIC_DIR", "/music")) / ".vinland"
    root.mkdir(parents=True, exist_ok=True)
    with _lock:
        db = sqlite3.connect(root / "polls.db", timeout=10)
        try:
            db.row_factory = sqlite3.Row
            db.executescript(_SCHEMA)
            with db:
                yield db
        finally:
            db.close()


def _question(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "question": row["question"],
        "options": json.loads(row["options"]),
        "multiple": bool(row["multiple"]),
        "allow_text": bool(row["allow_text"]),
    }


# --- Cote admin -----------------------------------------------------------


def create(payload: dict) -> dict:
    question = payload.get("question")
    options = payload.get("options") or []
    if not isinstance(question, str) or not isinstance(options, list):
        raise PollError(400, "bad_poll", "question ou reponses invalides")
    question = question.strip()
    options = [o.strip() for o in options if isinstance(o, str) and o.strip()]
    if not 1 <= len(question) <= MAX_QUESTION:
        raise PollError(400, "bad_poll", f"question : 1 a {MAX_QUESTION} caracteres")
    if len({o.casefold() for o in options}) != len(options):
        raise PollError(400, "bad_poll", "deux reponses identiques")
    if len(options) == 1 or len(options) > MAX_OPTIONS:
        raise PollError(400, "bad_poll", f"2 a {MAX_OPTIONS} reponses, ou aucune")
    if any(len(o) > MAX_OPTION for o in options):
        raise PollError(400, "bad_poll", f"reponse : {MAX_OPTION} caracteres max")
    poll_id = secrets.token_hex(8)
    with _db() as db:
        db.execute(
            "INSERT INTO polls VALUES(?,?,?,?,?,?,NULL)",
            (
                poll_id,
                question,
                json.dumps(options, ensure_ascii=False),
                bool(options) and payload.get("multiple") is True,
                # Sans reponse au choix, il ne reste que le texte.
                not options or payload.get("allow_text") is True,
                time.time(),
            ),
        )
    return {"id": poll_id}


def results() -> list[dict]:
    """Tous les sondages, du plus recent au plus ancien, avec les reponses."""
    with _db() as db:
        answers: dict[str, list[dict]] = {}
        for r in db.execute("SELECT * FROM answers ORDER BY answered_at"):
            answers.setdefault(r["poll"], []).append(
                {
                    "username": r["username"],
                    "choices": json.loads(r["choices"]),
                    "text": r["text"],
                }
            )
        return [
            {
                **_question(row),
                "created_at": row["created_at"],
                "closed": row["closed_at"] is not None,
                "answers": answers.get(row["id"], []),
            }
            for row in db.execute("SELECT * FROM polls ORDER BY created_at DESC")
        ]


def close(poll_id: str) -> None:
    with _db() as db:
        done = db.execute(
            "UPDATE polls SET closed_at = COALESCE(closed_at, ?) WHERE id = ?",
            (time.time(), poll_id),
        )
        if not done.rowcount:
            raise PollError(404, "unknown_poll", "sondage inconnu")


def delete(poll_id: str) -> None:
    with _db() as db:
        if not db.execute("DELETE FROM polls WHERE id = ?", (poll_id,)).rowcount:
            raise PollError(404, "unknown_poll", "sondage inconnu")
        db.execute("DELETE FROM answers WHERE poll = ?", (poll_id,))


def forget_user(username: str) -> None:
    with _db() as db:
        db.execute("DELETE FROM answers WHERE user = ?", (username.lower(),))


# --- Pour tout le monde ---------------------------------------------------


def pending(username: str) -> list[dict]:
    """Sondages ouverts auxquels ce compte n'a pas repondu, dans l'ordre."""
    with _db() as db:
        return [
            _question(row)
            for row in db.execute(
                "SELECT * FROM polls WHERE closed_at IS NULL AND id NOT IN "
                "(SELECT poll FROM answers WHERE user = ?) ORDER BY created_at",
                (username.lower(),),
            )
        ]


def answer(poll_id: str, username: str, payload: dict) -> None:
    choices = payload.get("choices") or []
    text = payload.get("text") or ""
    if not isinstance(choices, list) or not isinstance(text, str):
        raise PollError(400, "bad_answer", "reponse invalide")
    text = text.strip()
    with _db() as db:
        row = db.execute("SELECT * FROM polls WHERE id = ?", (poll_id,)).fetchone()
        if row is None or row["closed_at"] is not None:
            raise PollError(404, "poll_closed", "sondage termine")
        poll = _question(row)
        if (
            any(
                type(c) is not int or not 0 <= c < len(poll["options"]) for c in choices
            )
            or len(set(choices)) != len(choices)
            or (len(choices) > 1 and not poll["multiple"])
            or (text and not poll["allow_text"])
            or len(text) > MAX_TEXT
            or not (choices or text)
        ):
            raise PollError(400, "bad_answer", "reponse invalide")
        try:
            db.execute(
                "INSERT INTO answers VALUES(?,?,?,?,?,?)",
                (
                    poll_id,
                    username.lower(),
                    username,
                    json.dumps(sorted(choices)),
                    text,
                    time.time(),
                ),
            )
        except sqlite3.IntegrityError as exc:
            raise PollError(409, "already_answered", "deja repondu") from exc
