"""Boite de reception de partages pour Vinland.

Phase 2 du partage titre/album/playlist (phase 1 = lien vinland:// envoye
via le partage natif OS, voir lib/services/deep_link_service.dart) : permet
d'envoyer un partage CIBLE a un ami precis plutot que de compter sur un
outil externe (SMS/WhatsApp...) pour faire passer le lien. Navidrome n'a
aucune notion de message prive entre deux comptes -- le systeme d'amis actuel
(MusicService.fetchFriends) n'est qu'un sondage des playlists PUBLIQUES de
chacun, donc forcement visible par tout le monde, jamais cible. Ce service
comble ce trou, meme principe que avatar-server/server.py (dont il reprend
le style) : un fichier par destinataire, tout protege par une cle partagee
(header X-Api-Key). Contrairement a avatar-server, la lecture N'EST PAS
libre ici : le contenu d'une boite de reception (titres partages, qui a
partage a qui) est prive a son destinataire, pas fait pour etre vu par
n'importe qui devinant un nom d'utilisateur -- l'analogie avec une photo de
profil publique ne tient pas.

Volontairement sans dependance (juste la stdlib), un seul fichier : facile a
conteneuriser sans rien installer, comme les deux autres services maison.

Routes (toutes sauf /healthz protegees par le header X-Api-Key) :
  GET    /healthz                    -> 200 ok, pour verifier que le service tourne
  POST   /shares                     -> cree un partage
                                         corps JSON: {"to": str, "from": str,
                                         "type": "track"|"album"|"playlist",
                                         "itemId": str, "title": str, "subtitle": str}
                                         reponse 201: le partage cree (id + createdAt ajoutes)
  GET    /shares/<username>          -> liste des partages en attente pour cet
                                         utilisateur, plus recent d'abord
  DELETE /shares/<username>/<id>     -> supprime un partage, ex: une fois ouvert
                                         ou ignore

Variables d'environnement :
  SHARE_INBOX_API_KEY   cle partagee attendue dans X-Api-Key pour tout sauf /healthz (obligatoire)
  SHARES_DIR            dossier de stockage (defaut : ./data)
  PORT                  port d'ecoute (defaut : 8086)
"""

import json
import os
import re
import sys
import uuid
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MAX_BODY_BYTES = 16 * 1024  # largement suffisant pour un partage (juste des ids/titres)
USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
VALID_TYPES = {"track", "album", "playlist"}
REQUIRED_FIELDS = ("to", "from", "type", "itemId", "title")


def _shares_dir() -> Path:
    d = Path(os.environ.get("SHARES_DIR", "./data"))
    d.mkdir(parents=True, exist_ok=True)
    return d


def _file_for(username: str) -> Path:
    return _shares_dir() / f"{username}.json"


def _read_shares(username: str) -> list:
    f = _file_for(username)
    if not f.exists():
        return []
    try:
        return json.loads(f.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return []


def _write_shares(username: str, shares: list) -> None:
    _file_for(username).write_text(
        json.dumps(shares, ensure_ascii=False, indent=1), encoding="utf-8"
    )


class Handler(BaseHTTPRequestHandler):
    server_version = "VinlandShareInboxServer/1.0"

    def _check_api_key(self) -> bool:
        expected = os.environ.get("SHARE_INBOX_API_KEY")
        if not expected:
            self.send_error(500, "SHARE_INBOX_API_KEY not configured on server")
            return False
        provided = self.headers.get("X-Api-Key", "")
        if provided != expected:
            self.send_error(401, "Invalid or missing X-Api-Key")
            return False
        return True

    def _send_json(self, status: int, payload) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        parts = self.path.split("?", 1)[0].strip("/").split("/")
        # Le reverse proxy en amont (tailscale serve --set-path=/shares) retire
        # ce prefixe avant de transmettre la requete -- meme logique que
        # avatar-server : on accepte les deux formes.
        if parts and parts[0] == "shares":
            parts = parts[1:]
        if len(parts) != 1 or not USERNAME_RE.match(parts[0]):
            self.send_error(404)
            return

        # Contrairement a avatar-server (image de profil, faite pour etre vue
        # par n'importe qui) : le contenu d'une boite de reception (titres
        # partages, qui a partage a qui) est prive a son destinataire. GET
        # requiert donc aussi la cle -- n'importe qui connaissant/devinant un
        # nom d'utilisateur ne doit pas pouvoir lire ses partages en attente.
        if not self._check_api_key():
            return

        self._send_json(200, _read_shares(parts[0]))

    def do_POST(self):
        # Meme logique de prefixe optionnel que do_GET/do_DELETE : une fois
        # "shares" retire (si present), il ne doit plus rien rester. Cas
        # particulier a gerer explicitement ici (contrairement a GET/DELETE,
        # qui ont toujours au moins un segment -- l'username) : quand le
        # reverse proxy (tailscale serve --set-path=/shares) a deja retire
        # le prefixe et qu'on vise la racine du service, le chemin restant
        # est vide -- "".split("/") donne [''] et non [], a accepter aussi.
        parts = self.path.split("?", 1)[0].strip("/").split("/")
        if parts and parts[0] == "shares":
            parts = parts[1:]
        if parts not in ([], [""]):
            self.send_error(404)
            return
        if not self._check_api_key():
            return

        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_BODY_BYTES:
            self.send_error(413, f"Body must be 1..{MAX_BODY_BYTES} bytes")
            return
        try:
            data = json.loads(self.rfile.read(length))
        except json.JSONDecodeError:
            self.send_error(400, "Invalid JSON body")
            return

        if not isinstance(data, dict) or any(
            not isinstance(data.get(f), str) or not data.get(f) for f in REQUIRED_FIELDS
        ):
            self.send_error(
                400, f"Missing/invalid field, expected all of {REQUIRED_FIELDS}"
            )
            return
        if data["type"] not in VALID_TYPES:
            self.send_error(400, f"type must be one of {sorted(VALID_TYPES)}")
            return
        to = data["to"]
        if not USERNAME_RE.match(to):
            self.send_error(400, "Invalid 'to' username")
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

        shares = _read_shares(to)
        shares.insert(0, share)
        # Garde-fou : pas de croissance illimitee si un destinataire n'ouvre
        # jamais l'app pendant longtemps.
        shares = shares[:200]
        _write_shares(to, shares)

        self._send_json(201, share)

    def do_DELETE(self):
        parts = self.path.split("?", 1)[0].strip("/").split("/")
        if parts and parts[0] == "shares":
            parts = parts[1:]
        if len(parts) != 2 or not USERNAME_RE.match(parts[0]):
            self.send_error(404)
            return
        if not self._check_api_key():
            return

        username, share_id = parts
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
    if not os.environ.get("SHARE_INBOX_API_KEY"):
        print(
            "ERREUR: la variable d'environnement SHARE_INBOX_API_KEY doit etre definie "
            "(cle partagee a coller aussi dans lib/config/share_inbox_config.dart cote app).",
            file=sys.stderr,
        )
        sys.exit(1)
    _shares_dir()
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print(
        f"Vinland share-inbox server listening on :{port}, storing in {_shares_dir()}"
    )
    server.serve_forever()


if __name__ == "__main__":
    main()
