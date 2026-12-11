"""Boite de reception de partages pour Vinland, et relais des retours.

Phase 2 du partage titre/album/playlist (phase 1 = lien vinland:// envoye
via le partage natif OS, voir lib/services/deep_link_service.dart) : permet
d'envoyer un partage CIBLE a un ami precis plutot que de compter sur un
outil externe (SMS/WhatsApp...) pour faire passer le lien. Navidrome n'a
aucune notion de message prive entre deux comptes -- le systeme d'amis actuel
(MusicService.fetchFriends) n'est qu'un sondage des playlists PUBLIQUES de
chacun, donc forcement visible par tout le monde, jamais cible. Ce service
comble ce trou : un fichier par destinataire.

Authentification : compte Navidrome de chacun (voir navidrome_auth.py). On ne
lit et on ne vide que SA boite de reception, et un partage envoye porte
toujours le vrai nom de son auteur (le champ "from" envoye par l'app est
remplace). L'ancienne cle partagee X-Api-Key reste acceptee pendant la
transition (ACCEPT_LEGACY_API_KEY), avec les droits d'avant.

Relais des retours (POST /feedback) : le webhook Discord etait compile dans
l'app, donc public ; il ne quitte plus le NAS (DISCORD_WEBHOOK_URL).

Volontairement sans dependance (juste la stdlib) : facile a conteneuriser
sans rien installer, comme les autres services maison.

Routes (toutes sauf /healthz authentifiees) :
  GET    /healthz                    -> 200 ok
  POST   /shares                     -> cree un partage
                                         corps JSON: {"to": str, "from": str,
                                         "type": "track"|"album"|"playlist",
                                         "itemId": str, "title": str, "subtitle": str}
                                         reponse 201: le partage cree (id + createdAt ajoutes)
  GET    /shares/<username>          -> partages en attente de cet utilisateur
                                         (le sien seulement), plus recent d'abord
  DELETE /shares/<username>/<id>     -> supprime un partage (le sien seulement)
  POST   /feedback                   -> retour envoye dans le salon Discord
                                         corps JSON: {"type": "Bug"|"Idee"|"Autre",
                                         "title": str, "description": str,
                                         "appVersion": str, "platform": str}
                                         reponse 204 ; 429 si trop de retours

Variables d'environnement :
  NAVIDROME_URL          URL de Navidrome vue depuis le conteneur (ex.
                         http://host.docker.internal:30043)
  SHARE_INBOX_API_KEY    ancienne cle partagee, acceptee pendant la transition
  ACCEPT_LEGACY_API_KEY  "false" pour refuser l'ancienne cle (defaut "true")
  DISCORD_WEBHOOK_URL    webhook du salon de retours (optionnel : sans lui,
                         POST /feedback repond 503)
  SHARES_DIR             dossier de stockage (defaut : ./data)
  PORT                   port d'ecoute (defaut : 8086)
"""

import json
import os
import re
import sys
import threading
import time
import urllib.request
import uuid
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import navidrome_auth

MAX_BODY_BYTES = 16 * 1024  # largement suffisant pour un partage (juste des ids/titres)
USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
VALID_TYPES = {"track", "album", "playlist"}
REQUIRED_FIELDS = ("to", "from", "type", "itemId", "title")
FEEDBACK_TYPES = {"Bug", "Idee", "Autre"}
FEEDBACK_PER_WINDOW = 5
FEEDBACK_WINDOW_SECONDS = 600
LEGACY_KEY_ENV = "SHARE_INBOX_API_KEY"

_feedback_times: dict[str, list[float]] = {}
_feedback_lock = threading.Lock()
# Un seul ecrivain a la fois par fichier de boite : deux partages simultanes
# vers la meme personne ne doivent pas s'ecraser.
_write_lock = threading.Lock()


def _shares_dir() -> Path:
    d = Path(os.environ.get("SHARES_DIR", "./data"))
    d.mkdir(parents=True, exist_ok=True)
    return d


def _file_for(username: str) -> Path:
    # Navidrome ignore la casse des noms : une seule boite par personne.
    return _shares_dir() / f"{username.lower()}.json"


def _read_shares(username: str) -> list:
    f = _file_for(username)
    if not f.exists():
        legacy = _shares_dir() / f"{username}.json"
        if not legacy.exists():
            return []
        f = legacy
    try:
        return json.loads(f.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return []


def _write_shares(username: str, shares: list) -> None:
    target = _file_for(username)
    tmp = target.with_suffix(".json.tmp")
    tmp.write_text(json.dumps(shares, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(target)
    legacy = _shares_dir() / f"{username}.json"
    if legacy != target and legacy.exists():
        legacy.unlink()


def _feedback_allowed(who: str) -> bool:
    now = time.monotonic()
    with _feedback_lock:
        recent = [
            t for t in _feedback_times.get(who, []) if now - t < FEEDBACK_WINDOW_SECONDS
        ]
        if len(recent) >= FEEDBACK_PER_WINDOW:
            _feedback_times[who] = recent
            return False
        recent.append(now)
        _feedback_times[who] = recent
        return True


def _post_to_discord(webhook: str, payload: dict) -> bool:
    req = urllib.request.Request(
        webhook,
        data=json.dumps(payload).encode("utf-8"),
        method="POST",
        headers={
            "Content-Type": "application/json",
            "User-Agent": "vinland-share-inbox",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            return 200 <= resp.status < 300
    except Exception:  # noqa: BLE001 - Discord injoignable : l'app affiche un echec
        return False


class Handler(BaseHTTPRequestHandler):
    server_version = "VinlandShareInboxServer/2.0"

    def _identify(self):
        """Identite de l'appelant, ou None apres avoir repondu 401."""
        identity = navidrome_auth.identify(self.headers, LEGACY_KEY_ENV)
        if identity is None:
            self._send_json(401, {"error": "authentification Navidrome requise"})
        return identity

    def _send_json(self, status: int, payload) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _parts(self) -> list[str]:
        # Le reverse proxy en amont (tailscale serve --set-path=/shares) retire
        # ce prefixe avant de transmettre la requete : on accepte les deux
        # formes. "".split("/") donne [''] : la racine vaut [].
        parts = [p for p in self.path.split("?", 1)[0].strip("/").split("/") if p]
        if parts and parts[0] == "shares":
            parts = parts[1:]
        return parts

    def _read_json(self):
        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(413, {"error": f"Body must be 1..{MAX_BODY_BYTES} bytes"})
            return None
        try:
            data = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            self._send_json(400, {"error": "Invalid JSON body"})
            return None
        if not isinstance(data, dict):
            self._send_json(400, {"error": "JSON object expected"})
            return None
        return data

    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        parts = self._parts()
        if len(parts) != 1 or not USERNAME_RE.match(parts[0]):
            self.send_error(404)
            return
        identity = self._identify()
        if identity is None:
            return
        # Le contenu d'une boite (titres partages, qui a partage a qui) est
        # prive a son destinataire.
        if not identity.legacy and not identity.is_user(parts[0]):
            self._send_json(403, {"error": "ce n'est pas ta boite de reception"})
            return
        self._send_json(200, _read_shares(parts[0]))

    def do_POST(self):
        if self.path.split("?", 1)[0].rstrip("/") in ("/feedback", "/shares/feedback"):
            self._handle_feedback()
            return
        if self._parts():
            self.send_error(404)
            return
        identity = self._identify()
        if identity is None:
            return
        data = self._read_json()
        if data is None:
            return

        if not identity.legacy:
            # Le vrai auteur, pas celui annonce par l'app.
            data["from"] = identity.username
        if any(
            not isinstance(data.get(f), str) or not data.get(f) for f in REQUIRED_FIELDS
        ):
            self._send_json(
                400, {"error": f"Missing/invalid field, expected {REQUIRED_FIELDS}"}
            )
            return
        if data["type"] not in VALID_TYPES:
            self._send_json(
                400, {"error": f"type must be one of {sorted(VALID_TYPES)}"}
            )
            return
        to = data["to"]
        if not USERNAME_RE.match(to):
            self._send_json(400, {"error": "Invalid 'to' username"})
            return

        share = {
            "id": uuid.uuid4().hex,
            "to": to,
            "from": data["from"],
            "type": data["type"],
            "itemId": data["itemId"],
            "title": data["title"],
            "subtitle": data.get("subtitle") or "",
            "createdAt": datetime.now(UTC).isoformat(),
        }

        with _write_lock:
            shares = _read_shares(to)
            shares.insert(0, share)
            # Garde-fou : pas de croissance illimitee si un destinataire n'ouvre
            # jamais l'app pendant longtemps.
            _write_shares(to, shares[:200])

        self._send_json(201, share)

    def _handle_feedback(self):
        identity = self._identify()
        if identity is None:
            return
        data = self._read_json()
        if data is None:
            return
        webhook = os.environ.get("DISCORD_WEBHOOK_URL", "")
        if not webhook:
            self._send_json(503, {"error": "relais des retours non configure"})
            return
        kind = data.get("type") if data.get("type") in FEEDBACK_TYPES else "Autre"
        title = str(data.get("title") or "").strip()[:90]
        description = str(data.get("description") or "").strip()[:3500]
        if not title or not description:
            self._send_json(400, {"error": "title et description requis"})
            return
        who = identity.username or str(data.get("username") or "inconnu")[:64]
        if not _feedback_allowed(identity.username or self.client_address[0]):
            self._send_json(429, {"error": "trop de retours, reessaie plus tard"})
            return
        version = str(data.get("appVersion") or "?")[:40]
        platform = str(data.get("platform") or "?")[:40]
        ok = _post_to_discord(
            webhook,
            {
                "thread_name": f"[{kind}] {title}",
                "content": f"**Par** : {who}\n**Version** : {version} ({platform})\n\n{description}",
                # Aucun @everyone / @here / mention de role depuis l'app.
                "allowed_mentions": {"parse": []},
            },
        )
        if not ok:
            self._send_json(502, {"error": "Discord n'a pas accepte le message"})
            return
        self.send_response(204)
        self.end_headers()

    def do_DELETE(self):
        parts = self._parts()
        if len(parts) != 2 or not USERNAME_RE.match(parts[0]):
            self.send_error(404)
            return
        identity = self._identify()
        if identity is None:
            return
        username, share_id = parts
        if not identity.legacy and not identity.is_user(username):
            self._send_json(403, {"error": "ce n'est pas ta boite de reception"})
            return

        with _write_lock:
            shares = _read_shares(username)
            remaining = [s for s in shares if s.get("id") != share_id]
            if len(remaining) != len(shares):
                _write_shares(username, remaining)
        self.send_response(204)
        self.end_headers()

    def log_message(self, format, *args):
        sys.stderr.write(f"{self.address_string()} - {format % args}\n")


def main():
    port = int(os.environ.get("PORT", "8086"))
    if not os.environ.get("NAVIDROME_URL"):
        print(
            "AVERTISSEMENT: NAVIDROME_URL non defini -- seule l'ancienne cle "
            "X-Api-Key peut etre verifiee, les apps a jour seront refusees.",
            file=sys.stderr,
        )
    _shares_dir()
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print(
        f"Vinland share-inbox server listening on :{port}, storing in {_shares_dir()}"
    )
    server.serve_forever()


if __name__ == "__main__":
    main()
