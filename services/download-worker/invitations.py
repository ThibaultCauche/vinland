"""Creation de compte par invitation, et nouveau mot de passe par lien.

Un admin de Navidrome cree une invitation depuis l'app et envoie le lien a la
personne. Celle-ci choisit son nom et son mot de passe, et ce module cree le
compte sur Navidrome. Le NAS etant joignable depuis Internet (Tailscale
Funnel), connaitre son adresse ne suffit pas : il faut un code tire au hasard,
utilisable une seule fois et valable INVITATION_DAYS jours.

Vit dans download-worker parce que c'est le seul service qui connait deja un
compte admin de Navidrome (NAVIDROME_USER / NAVIDROME_PASSWORD) : rien a
regler de plus sur le NAS.

Meme mecanisme pour un mot de passe oublie : l'admin cree un lien pour un
compte existant, et la personne choisit son nouveau mot de passe. Jamais pour
un compte admin : un lien qui traine ne doit pas donner les cles du serveur.

Seule l'empreinte du code est ecrite sur le disque (<MUSIC_DIR>/.vinland/
invitations.json, dossier ignore par Navidrome comme .trash). Le mot de passe
choisi n'est ni ecrit ni journalise.
"""

from __future__ import annotations

import contextlib
import hashlib
import html
import json
import os
import re
import secrets
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

INVITATION_DAYS = 7
MAX_PENDING = 50
MIN_PASSWORD_LENGTH = 8
MAX_PASSWORD_LENGTH = 128
DOWNLOAD_URL = "https://github.com/ThibaultCauche/vinland/releases/latest"

# Memes caracteres que les noms acceptes par share-inbox.
USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{3,32}$")
CODE_RE = re.compile(r"^[A-Za-z0-9_-]{16,64}$")

_lock = threading.Lock()
# Invitations dont le compte est en cours de creation : deux envois
# simultanes du meme lien ne doivent pas creer deux comptes.
_in_progress: set[str] = set()


class InvitationError(Exception):
    """Refus a renvoyer tel quel a l'app : statut HTTP, code court, message."""

    def __init__(self, status: int, code: str, message: str):
        super().__init__(message)
        self.status = status
        self.code = code


def _file() -> Path:
    root = Path(os.environ.get("MUSIC_DIR", "/music")) / ".vinland"
    root.mkdir(parents=True, exist_ok=True)
    return root / "invitations.json"


def _read() -> list[dict]:
    f = _file()
    if not f.exists():
        return []
    # Fichier illisible : on laisse l'erreur remonter plutot que de repartir
    # de zero et d'effacer les invitations en attente.
    return json.loads(f.read_text(encoding="utf-8"))


def _write(items: list[dict]) -> None:
    target = _file()
    tmp = target.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(items, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(target)


def _digest(code: str) -> str:
    return hashlib.sha256(code.encode("ascii")).hexdigest()


def _pending(items: list[dict]) -> list[dict]:
    now = time.time()
    return [i for i in items if i["expires_at"] > now]


def _public(item: dict) -> dict:
    return {
        "id": item["id"],
        "label": item["label"],
        "invited_by": item["invited_by"],
        "username": item.get("username"),
        "created_at": item["created_at"],
        "expires_at": item["expires_at"],
    }


# --- Cote admin -----------------------------------------------------------


def _add(invited_by: str, server_url: str, label: str, **extra) -> dict:
    """Le code n'est renvoye qu'ici, une seule fois."""
    if not re.match(r"^https?://[^\s\"'<>@]+$", server_url):
        raise InvitationError(400, "bad_server_url", "adresse du serveur invalide")
    code = secrets.token_urlsafe(18)
    item = {
        "id": secrets.token_hex(8),
        "code_sha256": _digest(code),
        "label": label.strip()[:60],
        "invited_by": invited_by,
        "server_url": server_url.rstrip("/"),
        "created_at": time.time(),
        "expires_at": time.time() + INVITATION_DAYS * 86400,
        **extra,
    }
    with _lock:
        # Un nouveau lien de mot de passe annule le precedent du meme compte.
        items = [
            i
            for i in _pending(_read())
            if "user_id" not in extra or i.get("user_id") != extra["user_id"]
        ]
        if len(items) >= MAX_PENDING:
            raise InvitationError(
                429, "too_many", "trop d'invitations en attente, annule-en une"
            )
        _write([item, *items])
    return {**_public(item), "code": code}


def create(invited_by: str, server_url: str, label: str) -> dict:
    """Nouvelle invitation."""
    return _add(invited_by, server_url, label)


def create_password_reset(invited_by: str, server_url: str, username: str) -> dict:
    """Lien pour choisir un nouveau mot de passe."""
    with _navidrome_errors("de donner ce compte"):
        user = _find_user(_admin_token(), username)
    if user is None:
        raise InvitationError(404, "unknown_user", "compte inconnu")
    if user.get("isAdmin"):
        raise InvitationError(
            403, "admin_account", "le mot de passe d'un admin se change sur Navidrome"
        )
    return _add(
        invited_by, server_url, "", username=user["userName"], user_id=user["id"]
    )


def list_accounts() -> list[str]:
    """Comptes dont le mot de passe peut etre change par un lien."""
    with _navidrome_errors("de donner la liste des comptes"):
        users = _navidrome("GET", "/api/user?_start=0&_end=0", _admin_token())
    return sorted((u["userName"] for u in users if not u.get("isAdmin")), key=str.lower)


def list_pending() -> list[dict]:
    with _lock:
        return [_public(i) for i in _pending(_read())]


def revoke(invitation_id: str) -> bool:
    with _lock:
        items = _read()
        remaining = [i for i in items if i["id"] != invitation_id]
        if len(remaining) == len(items):
            return False
        _write(remaining)
        return True


# --- Cote invite (sans compte) --------------------------------------------


def _find(code: str) -> dict:
    if CODE_RE.match(code):
        digest = _digest(code)
        for item in _pending(_read()):
            if secrets.compare_digest(item["code_sha256"], digest):
                return item
    raise InvitationError(
        404, "unknown_invitation", "invitation inconnue, deja utilisee ou expiree"
    )


def describe(code: str) -> dict:
    with _lock:
        item = _find(code)
    return {
        "invited_by": item["invited_by"],
        # Present seulement pour un lien de nouveau mot de passe.
        "username": item.get("username"),
        "expires_at": item["expires_at"],
        "min_password_length": MIN_PASSWORD_LENGTH,
    }


def accept(code: str, username: str, password: str) -> dict:
    """Cree le compte (ou change son mot de passe) et consomme le lien. Si
    Navidrome refuse (nom deja pris...), le lien reste utilisable."""
    with _lock:
        item = _find(code)
    reset = "user_id" in item
    # Le nom d'un lien de mot de passe est fixe : celui envoye est ignore.
    username = item["username"] if reset else username.strip()
    if not reset and not USERNAME_RE.match(username):
        raise InvitationError(
            400,
            "bad_username",
            "nom : 3 a 32 lettres sans accent, chiffres, point, tiret",
        )
    if not MIN_PASSWORD_LENGTH <= len(password) <= MAX_PASSWORD_LENGTH:
        raise InvitationError(
            400,
            "bad_password",
            f"mot de passe : {MIN_PASSWORD_LENGTH} caracteres minimum",
        )
    with _lock:
        item = _find(code)
        if item["id"] in _in_progress:
            raise InvitationError(409, "in_progress", "creation deja en cours")
        _in_progress.add(item["id"])
    try:
        if reset:
            _set_navidrome_password(item["user_id"], password)
        else:
            _create_navidrome_user(username, password)
        with _lock:
            _write([i for i in _read() if i["id"] != item["id"]])
    finally:
        with _lock:
            _in_progress.discard(item["id"])
    done = "mot de passe change" if reset else "compte cree"
    print(f"INVITATION: {done} pour {username} (par {item['invited_by']})")
    return {"username": username, "server_url": item["server_url"]}


# --- Navidrome ------------------------------------------------------------


def _navidrome(method: str, path: str, token: str | None = None, body=None):
    base = os.environ.get("NAVIDROME_URL", "").rstrip("/")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["X-ND-Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(
        f"{base}{path}",
        data=None if body is None else json.dumps(body).encode("utf-8"),
        method=method,
        headers=headers,
    )
    with urllib.request.urlopen(req, timeout=15) as resp:
        return json.loads(resp.read())


@contextlib.contextmanager
def _navidrome_errors(action: str):
    """Traduit une panne ou un refus de Navidrome en InvitationError."""
    try:
        yield
    except urllib.error.HTTPError as exc:
        detail = exc.read(500).decode("utf-8", "replace")
        if "unique" in detail:
            raise InvitationError(
                409, "username_taken", "ce nom est deja pris"
            ) from exc
        print(f"INVITATION: Navidrome a repondu {exc.code}")
        raise InvitationError(
            502, "navidrome_refused", f"Navidrome a refuse {action}"
        ) from exc
    except (OSError, ValueError, KeyError) as exc:
        print(f"INVITATION: Navidrome injoignable : {type(exc).__name__}")
        raise InvitationError(
            502, "navidrome_unreachable", "Navidrome ne repond pas"
        ) from exc


def _admin_token() -> str:
    """L'API Subsonic de Navidrome ne sait pas gerer les comptes : on passe
    par celle de son interface web, avec le compte admin du service."""
    admin = os.environ.get("NAVIDROME_USER", "")
    password = os.environ.get("NAVIDROME_PASSWORD", "")
    if not (os.environ.get("NAVIDROME_URL") and admin and password):
        raise InvitationError(
            503, "not_configured", "compte admin de Navidrome absent sur le NAS"
        )
    session = _navidrome(
        "POST", "/auth/login", body={"username": admin, "password": password}
    )
    if not session.get("isAdmin"):
        raise InvitationError(
            503, "not_admin", "le compte Navidrome utilise par le NAS n'est pas admin"
        )
    return session["token"]


def _find_user(token: str, username: str) -> dict | None:
    # Navidrome ignore la casse des noms a la connexion : « Alice » ne doit
    # pas pouvoir se creer a cote de « alice ».
    for user in _navidrome("GET", "/api/user?_start=0&_end=0", token):
        if user.get("userName", "").lower() == username.lower():
            return user
    return None


def _create_navidrome_user(username: str, password: str) -> None:
    with _navidrome_errors("la creation du compte"):
        token = _admin_token()
        if _find_user(token, username) is not None:
            raise InvitationError(409, "username_taken", "ce nom est deja pris")
        _navidrome(
            "POST",
            "/api/user",
            token,
            {
                "userName": username,
                "name": username,
                "email": "",
                "password": password,
                "isAdmin": False,
            },
        )


def _set_navidrome_password(user_id: str, password: str) -> None:
    with _navidrome_errors("le nouveau mot de passe"):
        token = _admin_token()
        user = _navidrome("GET", f"/api/user/{user_id}", token)
        # Devenu admin depuis la creation du lien.
        if user.get("isAdmin"):
            raise InvitationError(
                403,
                "admin_account",
                "le mot de passe d'un admin se change sur Navidrome",
            )
        # Navidrome remplace toute la fiche : renvoyer aussi le reste.
        _navidrome("PUT", f"/api/user/{user_id}", token, {**user, "password": password})


# --- Page ouverte par le lien ---------------------------------------------

_PAGE = """<!doctype html>
<html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>Vinland</title>
<style>
body{{margin:0;min-height:100vh;display:flex;align-items:center;
justify-content:center;background:#121212;color:#fff;
font:16px/1.5 system-ui,sans-serif}}
main{{max-width:22rem;padding:2rem 1.5rem}}
h1{{margin:0 0 .5rem;font-size:1.75rem}}
p{{color:#b3b3b3;margin:0 0 1.5rem}}
a{{display:block;padding:.9rem;margin:0 0 .75rem;border-radius:.5rem;
text-align:center;text-decoration:none;font-weight:600;
background:#1db954;color:#000}}
a.second{{background:#2a2a2a;color:#fff}}
a:focus-visible{{outline:3px solid #fff;outline-offset:2px}}
</style></head><body><main>{body}</main></body></html>
"""


def page(code: str) -> tuple[int, str]:
    """Page web du lien d'invitation. Ne consomme rien : les messageries
    ouvrent les liens toutes seules pour en montrer un apercu."""
    try:
        info = describe(code)
    except InvitationError:
        return 404, _PAGE.format(
            body="<h1>Lien expiré</h1><p>Ce lien a déjà servi ou n'est "
            "plus valable. Demande un nouveau lien à la personne qui te "
            "l'a envoyé.</p>"
        )
    if info["username"]:
        name = html.escape(info["username"])
        return 200, _PAGE.format(
            body=f"<h1>Nouveau mot de passe</h1><p>Pour le compte {name}. "
            "Ouvre Vinland sur cet appareil pour le choisir.</p>"
            f'<a href="vinland://invitation?code={code}">'
            "Choisir mon mot de passe</a>"
        )
    who = html.escape(info["invited_by"])
    return 200, _PAGE.format(
        body=f"<h1>Bienvenue sur Vinland</h1><p>{who} t'invite à écouter sa "
        "musique. Installe l'application, puis reviens sur cette page pour "
        "créer ton compte.</p>"
        f'<a class="second" href="{DOWNLOAD_URL}">1. Installer Vinland</a>'
        f'<a href="vinland://invitation?code={code}">2. Créer mon compte</a>'
    )
