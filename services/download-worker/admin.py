"""Espace admin de l'app : comptes, etat du serveur et annonce.

Les comptes passent par l'API de l'interface web de Navidrome, avec le compte
admin du service, comme invitations.py. Un compte admin n'est jamais modifie
ni supprime ici : c'est par lui que passent l'app de l'admin et les services
du NAS.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import threading
import time
import urllib.error
from pathlib import Path

import deletion
import invitations
import navidrome_auth
import stats

MAX_ANNOUNCEMENT = 500
_USER_ID_RE = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
_announcement_lock = threading.Lock()
_session_lock = threading.Lock()
# ((adresse, compte, mot de passe), expiration, jeton)
_session: tuple[tuple[str, str, str], float, str] | None = None
_SESSION_SECONDS = 1800


class AdminError(Exception):
    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code


def _login() -> str:
    """Jeton de session du compte admin du service.

    Garde en memoire : Navidrome refuse au-dela de 5 connexions en 20 s, ce
    qu'un admin qui passe d'un onglet a l'autre depasse vite."""
    global _session
    url = os.environ.get("NAVIDROME_URL", "")
    admin = os.environ.get("NAVIDROME_USER", "")
    password = os.environ.get("NAVIDROME_PASSWORD", "")
    if not (url and admin and password):
        raise AdminError(503, "not_configured", "compte admin de Navidrome absent")
    account = (url, admin, password)
    with _session_lock:
        if _session and _session[0] == account and _session[1] > time.monotonic():
            return _session[2]
        body = {"username": admin, "password": password}
        session = _call("POST", "/auth/login", body=body)
        if not session.get("isAdmin"):
            raise AdminError(503, "not_admin", "le compte du NAS n'est pas admin")
        _session = (account, time.monotonic() + _SESSION_SECONDS, session["token"])
        return _session[2]


def _forget_session() -> None:
    global _session
    with _session_lock:
        _session = None


def _call(method: str, path: str, token: str | None = None, body=None):
    try:
        return invitations._navidrome(method, path, token, body)
    except urllib.error.HTTPError as exc:
        if exc.code == 404:
            raise AdminError(404, "unknown_user", "compte inconnu") from exc
        if exc.code == 401 and token:
            # Jeton refuse (Navidrome reinstalle...) : le prochain essai se
            # reconnecte.
            _forget_session()
        print(f"ADMIN: Navidrome a repondu {exc.code}")
        raise AdminError(502, "navidrome_refused", "Navidrome a refuse") from exc
    except (OSError, ValueError) as exc:
        print(f"ADMIN: Navidrome injoignable : {type(exc).__name__}")
        raise AdminError(
            502, "navidrome_unreachable", "Navidrome ne repond pas"
        ) from exc


# --- Comptes --------------------------------------------------------------


def list_users(days: int) -> list[dict]:
    totals = stats.per_user(days)
    empty = {"plays": 0, "seconds": 0, "downloads": 0}
    return [
        {
            "id": u["id"],
            "username": u["userName"],
            "is_admin": bool(u.get("isAdmin")),
            "created_at": u.get("createdAt"),
            "last_access_at": u.get("lastAccessAt"),
            **totals.get(u["userName"].lower(), empty),
        }
        for u in _call("GET", "/api/user", _login())
    ]


def user_activity(user_id: str, days: int) -> dict:
    return stats.user_activity(_user(user_id, _login())["userName"], days)


def _user(user_id: str, token: str) -> dict:
    if not _USER_ID_RE.match(user_id):
        raise AdminError(404, "unknown_user", "compte inconnu")
    return _call("GET", f"/api/user/{user_id}", token)


def _editable_user(user_id: str, token: str) -> dict:
    user = _user(user_id, token)
    if user.get("isAdmin"):
        raise AdminError(403, "is_admin", "un compte admin ne se modifie pas ici")
    return user


def reset_password(user_id: str, password: str, by: str) -> None:
    low, high = invitations.MIN_PASSWORD_LENGTH, invitations.MAX_PASSWORD_LENGTH
    if not low <= len(password) <= high:
        raise AdminError(400, "bad_password", f"{low} caracteres minimum")
    token = _login()
    user = _editable_user(user_id, token)
    _call("PUT", f"/api/user/{user_id}", token, {**user, "password": password})
    # Sans ca, l'ancien mot de passe ouvrirait encore les services 5 minutes.
    navidrome_auth.clear_cache()
    print(f"ADMIN: mot de passe de {user['userName']} change par {by}")


def delete_user(user_id: str, by: str) -> None:
    token = _login()
    user = _editable_user(user_id, token)
    _call("DELETE", f"/api/user/{user_id}", token)
    navidrome_auth.clear_cache()
    stats.forget_user(user["userName"])
    print(f"ADMIN: compte {user['userName']} supprime par {by}")


# --- Serveur --------------------------------------------------------------


def server_state() -> dict:
    """Bibliotheque, analyse et disque. Une partie vaut None quand Navidrome
    ne repond pas : l'ecran doit rester utile justement ce jour-la."""
    disk = shutil.disk_usage(os.environ.get("MUSIC_DIR", "/music"))
    state = {
        "disk": {"total": disk.total, "free": disk.free},
        "library": None,
        "scan": None,
        "navidrome_version": None,
        "error": None,
    }
    try:
        libraries = _call("GET", "/api/library", _login())
        state["library"] = {
            key: sum(lib.get(field) or 0 for lib in libraries)
            for key, field in (
                ("songs", "totalSongs"),
                ("albums", "totalAlbums"),
                ("artists", "totalArtists"),
                ("bytes", "totalSize"),
                ("seconds", "totalDuration"),
            )
        }
    except AdminError as exc:
        state["error"] = exc.code
        return state
    try:
        body = deletion._subsonic_get("getScanStatus.view", retries_left=0)
        scan = body.get("scanStatus") or {}
        state["navidrome_version"] = body.get("serverVersion")
        state["scan"] = {
            "running": bool(scan.get("scanning")),
            "last": scan.get("lastScan"),
        }
    except Exception as exc:  # noqa: BLE001 - le reste de l'etat reste utile
        print(f"ADMIN: etat de l'analyse illisible : {type(exc).__name__}")
    return state


# --- Annonce --------------------------------------------------------------


def _announcement_file() -> Path:
    root = Path(os.environ.get("MUSIC_DIR", "/music")) / ".vinland"
    root.mkdir(parents=True, exist_ok=True)
    return root / "announcement.json"


def announcement() -> dict | None:
    """Message affiche sur l'accueil de tout le monde, ou None."""
    with _announcement_lock:
        f = _announcement_file()
        if not f.exists():
            return None
        try:
            return json.loads(f.read_text(encoding="utf-8"))
        except ValueError:
            return None


def publish_announcement(text: str) -> dict:
    text = text.strip()
    if not 1 <= len(text) <= MAX_ANNOUNCEMENT:
        raise AdminError(400, "bad_announcement", f"1 a {MAX_ANNOUNCEMENT} caracteres")
    item = {"id": secrets.token_hex(8), "text": text, "created_at": time.time()}
    with _announcement_lock:
        target = _announcement_file()
        tmp = target.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(item, ensure_ascii=False), encoding="utf-8")
        tmp.replace(target)
    return item


def remove_announcement() -> None:
    with _announcement_lock:
        _announcement_file().unlink(missing_ok=True)
