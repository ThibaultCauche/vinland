"""Compteurs d'ecoute pour l'espace admin de l'app.

Navidrome compte les ecoutes de chaque compte, mais son API ne montre a un
admin que les siennes. L'app envoie donc chaque ecoute ici (POST /plays), et
ce module garde des totaux par jour, jamais l'heure exacte d'une ecoute :

  user_day    par compte : nombre d'ecoutes, duree, telechargements demandes
  track_day   par compte et par titre
  hour_day    par heure, tous comptes confondus
  downloads   demandes de telechargement, sans le nom du demandeur

L'admin voit donc ce que chacun ecoute. L'app le dit a chaque personne avant
d'envoyer quoi que ce soit (ListeningNotice, docs/confidentialite.md) :
collecter plus ici demande de mettre cet avis a jour.

Base SQLite dans <MUSIC_DIR>/.vinland/stats.db (dossier ignore par Navidrome).
"""

from __future__ import annotations

import os
import re
import sqlite3
import threading
import time
from collections.abc import Iterator
from contextlib import contextmanager
from datetime import UTC, date, datetime, timedelta
from pathlib import Path

KEEP_DAYS = 400
MAX_PLAYS_PER_REQUEST = 100
# Une ecoute hors ligne arrive au retour du reseau, parfois bien plus tard.
MAX_PLAY_AGE_DAYS = 60
MAX_TRACK_SECONDS = 6 * 3600
TOP_SIZE = 10

_DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_lock = threading.Lock()

_SCHEMA = """
CREATE TABLE IF NOT EXISTS user_day(
  day TEXT, user TEXT, plays INTEGER DEFAULT 0, seconds INTEGER DEFAULT 0,
  downloads INTEGER DEFAULT 0, PRIMARY KEY(day, user));
CREATE TABLE IF NOT EXISTS track_day(
  day TEXT, user TEXT, track TEXT, title TEXT, artist TEXT, plays INTEGER,
  PRIMARY KEY(day, user, track));
CREATE TABLE IF NOT EXISTS hour_day(
  day TEXT, hour INTEGER, plays INTEGER, PRIMARY KEY(day, hour));
CREATE TABLE IF NOT EXISTS downloads(
  id TEXT PRIMARY KEY, finished_at REAL, artist TEXT, title TEXT, album TEXT,
  url TEXT, status TEXT, error TEXT);
"""


@contextmanager
def _db() -> Iterator[sqlite3.Connection]:
    root = Path(os.environ.get("MUSIC_DIR", "/music")) / ".vinland"
    root.mkdir(parents=True, exist_ok=True)
    with _lock:
        db = sqlite3.connect(root / "stats.db", timeout=10)
        try:
            db.row_factory = sqlite3.Row
            db.executescript(_SCHEMA)
            with db:
                yield db
        finally:
            db.close()


def _today() -> date:
    return datetime.now(UTC).date()


def _parse_play(raw: object) -> dict | None:
    """Ecoute envoyee par l'app, ou None si elle est inutilisable."""
    if not isinstance(raw, dict):
        return None
    track, title = raw.get("id"), raw.get("title")
    day, hour, seconds = raw.get("day"), raw.get("hour"), raw.get("seconds")
    if not (isinstance(track, str) and track and isinstance(title, str) and title):
        return None
    if not (isinstance(day, str) and _DAY_RE.match(day)):
        return None
    try:
        when = date.fromisoformat(day)
    except ValueError:
        return None
    # Le jour est celui de l'appareil : un jour d'avance sur l'heure UTC.
    age = (_today() - when).days
    if not -1 <= age <= MAX_PLAY_AGE_DAYS:
        return None
    if type(hour) is not int or not 0 <= hour <= 23:
        return None
    if type(seconds) is not int or seconds < 0:
        seconds = 0
    return {
        "track": track[:200],
        "title": title[:300],
        "artist": str(raw.get("artist") or "")[:300],
        "day": day,
        "hour": hour,
        "seconds": min(seconds, MAX_TRACK_SECONDS),
    }


def record_plays(username: str, raw_plays: list) -> int:
    """Ajoute des ecoutes aux totaux et renvoie combien ont ete comptees."""
    plays = [p for p in map(_parse_play, raw_plays) if p is not None]
    if not plays:
        return 0
    with _db() as db:
        for p in plays:
            db.execute(
                "INSERT INTO user_day(day, user, plays, seconds) VALUES(?,?,1,?) "
                "ON CONFLICT(day, user) DO UPDATE SET plays = plays + 1, "
                "seconds = seconds + excluded.seconds",
                (p["day"], username.lower(), p["seconds"]),
            )
            db.execute(
                "INSERT INTO track_day VALUES(?,?,?,?,?,1) "
                "ON CONFLICT(day, user, track) DO UPDATE SET plays = plays + 1",
                (p["day"], username.lower(), p["track"], p["title"], p["artist"]),
            )
            db.execute(
                "INSERT INTO hour_day VALUES(?,?,1) "
                "ON CONFLICT(day, hour) DO UPDATE SET plays = plays + 1",
                (p["day"], p["hour"]),
            )
        _prune(db)
    return len(plays)


def _prune(db: sqlite3.Connection) -> None:
    oldest = _today() - timedelta(days=KEEP_DAYS)
    for table in ("user_day", "track_day", "hour_day"):
        db.execute(
            f"DELETE FROM {table} WHERE day < ?",
            (oldest.isoformat(),),
        )
    db.execute(
        "DELETE FROM downloads WHERE finished_at < ?",
        (time.time() - KEEP_DAYS * 86400,),
    )


def record_download_request(username: str, count: int = 1) -> None:
    if not count:
        return
    with _db() as db:
        db.execute(
            "INSERT INTO user_day(day, user, downloads) VALUES(?,?,?) "
            "ON CONFLICT(day, user) DO UPDATE "
            "SET downloads = downloads + excluded.downloads",
            (_today().isoformat(), username.lower(), count),
        )


def record_download_result(job: dict) -> None:
    with _db() as db:
        db.execute(
            "INSERT OR REPLACE INTO downloads VALUES(?,?,?,?,?,?,?,?)",
            (
                job["job_id"],
                job.get("finished_at") or time.time(),
                job["artist"],
                job["title"],
                job.get("album"),
                job.get("url"),
                job["status"],
                (job.get("error") or "")[-600:] or None,
            ),
        )


def forget_user(username: str) -> None:
    with _db() as db:
        db.execute("DELETE FROM user_day WHERE user = ?", (username.lower(),))
        db.execute("DELETE FROM track_day WHERE user = ?", (username.lower(),))


# --- Lecture --------------------------------------------------------------


def _totals(db: sqlite3.Connection, first: date, last: date) -> dict:
    row = db.execute(
        "SELECT COALESCE(SUM(plays),0) plays, COALESCE(SUM(seconds),0) seconds, "
        "COALESCE(SUM(downloads),0) downloads, "
        "COUNT(DISTINCT CASE WHEN plays > 0 THEN user END) listeners "
        "FROM user_day WHERE day BETWEEN ? AND ?",
        (first.isoformat(), last.isoformat()),
    ).fetchone()
    return dict(row)


def _period(days: int) -> tuple[date, date]:
    # Un appareil peut deja etre demain (fuseau) : ces ecoutes comptent tout
    # de suite plutot que de disparaitre jusqu'a minuit.
    last = _today()
    return last - timedelta(days=days - 1), last + timedelta(days=1)


# « user » vaut un nom en minuscules, ou None pour tous les comptes.
_WHERE = "WHERE day BETWEEN :first AND :last AND (:user IS NULL OR user = :user)"


def _activity(
    db: sqlite3.Connection, first: date, last: date, user: str | None
) -> dict:
    """Courbe par jour et classements, pour un compte ou pour tous."""
    params = {
        "first": first.isoformat(),
        "last": last.isoformat(),
        "user": user,
        "limit": TOP_SIZE,
    }
    per_day = {
        r["day"]: r
        for r in db.execute(
            "SELECT day, SUM(plays) plays, "
            "COUNT(DISTINCT CASE WHEN plays > 0 THEN user END) listeners "
            f"FROM user_day {_WHERE} GROUP BY day",
            params,
        )
    }
    series = []
    for offset in range((last - first).days + 1):
        day = (first + timedelta(days=offset)).isoformat()
        r = per_day.get(day)
        # Demain n'apparait que si un appareil y est deja.
        if day == params["last"] and r is None:
            continue
        series.append(
            {
                "day": day,
                "plays": r["plays"] if r else 0,
                "listeners": r["listeners"] if r else 0,
            }
        )
    return {
        "per_day": series,
        "top_tracks": [
            dict(r)
            for r in db.execute(
                "SELECT track id, MAX(title) title, MAX(artist) artist, "
                f"SUM(plays) plays FROM track_day {_WHERE} "
                "GROUP BY track ORDER BY plays DESC, title LIMIT :limit",
                params,
            )
        ],
        "top_artists": [
            dict(r)
            for r in db.execute(
                f"SELECT artist name, SUM(plays) plays FROM track_day {_WHERE} "
                "AND artist != '' "
                "GROUP BY artist ORDER BY plays DESC, artist LIMIT :limit",
                params,
            )
        ],
    }


def overview(days: int) -> dict:
    first, last = _period(days)
    with _db() as db:
        hours = [0] * 24
        for r in db.execute(
            "SELECT hour, SUM(plays) plays FROM hour_day "
            "WHERE day BETWEEN ? AND ? GROUP BY hour",
            (first.isoformat(), last.isoformat()),
        ):
            hours[r["hour"]] = r["plays"]
        since = db.execute(
            "SELECT MIN(day) day FROM user_day WHERE plays > 0"
        ).fetchone()["day"]
        previous_first = first - timedelta(days=days)
        return {
            "days": days,
            "since": since,
            "totals": _totals(db, first, last),
            # Absent tant que la periode d'avant n'est pas entierement
            # couverte : comparer a des jours sans mesure serait faux.
            "previous": _totals(db, previous_first, first - timedelta(days=1))
            if since and since <= previous_first.isoformat()
            else None,
            "per_hour": hours,
            **_activity(db, first, last, None),
        }


def user_activity(username: str, days: int) -> dict:
    """Ce qu'un compte a ecoute sur la periode."""
    empty = {"plays": 0, "seconds": 0, "downloads": 0}
    totals = per_user(days).get(username.lower(), empty)
    first, last = _period(days)
    with _db() as db:
        return {**totals, **_activity(db, first, last, username.lower())}


def per_user(days: int) -> dict[str, dict]:
    """Totaux de la periode par compte (nom en minuscules)."""
    first, last = _period(days)
    with _db() as db:
        return {
            r["user"]: {
                "plays": r["plays"],
                "seconds": r["seconds"],
                "downloads": r["downloads"],
            }
            for r in db.execute(
                "SELECT user, SUM(plays) plays, SUM(seconds) seconds, "
                "SUM(downloads) downloads FROM user_day "
                "WHERE day BETWEEN ? AND ? GROUP BY user",
                (first.isoformat(), last.isoformat()),
            )
        }


def recent_downloads(limit: int = 100) -> list[dict]:
    with _db() as db:
        return [
            dict(r)
            for r in db.execute(
                "SELECT id, finished_at, artist, title, album, url, status, error "
                "FROM downloads ORDER BY finished_at DESC LIMIT ?",
                (limit,),
            )
        ]
