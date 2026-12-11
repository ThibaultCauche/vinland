"""Service d'avatars pour Vinland.

Navidrome (l'API Subsonic) n'a aucun moyen de stocker une photo de profil
utilisateur -- le partage de likes/historique entre "amis" (voir
MusicService.fetchFriends cote app) est deja un detournement des playlists
publiques Navidrome, une astuce qui ne marche pas pour une image. Ce petit
service comble ce trou : un fichier par utilisateur, servi en lecture libre
(le reseau qui y mene -- Tailscale/Funnel -- est deja ce qui protege le
reste de l'app), en ecriture protegee par une cle partagee.

Volontairement sans dependance (juste la stdlib) : facile a conteneuriser
sans rien installer, un seul fichier a copier sur le NAS a cote de Navidrome.

Ecriture authentifiee par le compte Navidrome de chacun (voir
navidrome_auth.py) : on ne change que SA photo. Avant, une cle partagee
lisible dans l'APK public permettait de remplacer la photo de n'importe qui.
L'ancienne cle reste acceptee pendant la transition (ACCEPT_LEGACY_API_KEY).

Routes :
  GET    /avatars/<username>        -> bytes de l'image, 404 si absente (public)
  PUT    /avatars/<username>        -> remplace l'avatar (le sien seulement)
  DELETE /avatars/<username>        -> supprime l'avatar (le sien seulement)
  GET    /healthz                   -> 200 OK, pour verifier que le service tourne

Variables d'environnement :
  NAVIDROME_URL    URL de Navidrome vue depuis le conteneur
  AVATAR_API_KEY   ancienne cle partagee, acceptee pendant la transition
  ACCEPT_LEGACY_API_KEY  "false" pour refuser l'ancienne cle (defaut "true")
  AVATAR_DIR       dossier de stockage (defaut : ./data)
  PORT             port d'ecoute (defaut : 8085)
"""

import mimetypes
import os
import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import navidrome_auth

MAX_UPLOAD_BYTES = 5 * 1024 * 1024  # 5 Mo, largement suffisant pour un avatar
USERNAME_RE = re.compile(r"^[A-Za-z0-9_.-]{1,64}$")
ALLOWED_CONTENT_TYPES = {
    "image/jpeg": ".jpg",
    "image/png": ".png",
    "image/webp": ".webp",
}


def _avatar_dir() -> Path:
    d = Path(os.environ.get("AVATAR_DIR", "./data"))
    d.mkdir(parents=True, exist_ok=True)
    return d


def _find_existing(username: str) -> Path | None:
    for ext in ALLOWED_CONTENT_TYPES.values():
        candidate = _avatar_dir() / f"{username}{ext}"
        if candidate.exists():
            return candidate
    return None


class Handler(BaseHTTPRequestHandler):
    server_version = "VinlandAvatarServer/1.0"

    def _username_from_path(self) -> str | None:
        # Le reverse proxy en amont (tailscale serve --set-path=/avatars)
        # retire ce prefixe avant de transmettre la requete ici -- le service
        # ne voit donc que /<username>. On accepte aussi /avatars/<username>
        # pour rester utilisable directement (curl en local, un autre reverse
        # proxy qui ne stripperait pas le prefixe...).
        parts = self.path.split("?", 1)[0].strip("/").split("/")
        if len(parts) == 1:
            username = parts[0]
        elif len(parts) == 2 and parts[0] == "avatars":
            username = parts[1]
        else:
            return None
        return username if USERNAME_RE.match(username) else None

    def _check_owner(self, username: str) -> bool:
        """Vrai si l'appelant peut modifier la photo de [username]. Sinon a
        deja repondu 401 (pas authentifie) ou 403 (photo de quelqu'un d'autre)."""
        identity = navidrome_auth.identify(self.headers, "AVATAR_API_KEY")
        if identity is None:
            self.send_error(401, "Navidrome authentication required")
            return False
        if not identity.legacy and not identity.is_user(username):
            self.send_error(403, "Not your avatar")
            return False
        return True

    def do_GET(self):
        if self.path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return

        username = self._username_from_path()
        if username is None:
            self.send_error(404)
            return

        existing = _find_existing(username)
        if existing is None:
            self.send_error(404, "No avatar for this user")
            return

        content_type = (
            mimetypes.guess_type(str(existing))[0] or "application/octet-stream"
        )
        data = existing.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        # Le client remplace systematiquement le fichier a l'upload : un cache
        # court cote client suffit, pas besoin d'un cache-buster/ETag ici.
        self.send_header("Cache-Control", "public, max-age=300")
        self.end_headers()
        self.wfile.write(data)

    def do_PUT(self):
        username = self._username_from_path()
        if username is None:
            self.send_error(404)
            return
        if not self._check_owner(username):
            return

        content_type = self.headers.get("Content-Type", "")
        ext = ALLOWED_CONTENT_TYPES.get(content_type)
        if ext is None:
            self.send_error(
                415,
                f"Unsupported Content-Type, expected one of {list(ALLOWED_CONTENT_TYPES)}",
            )
            return

        length = int(self.headers.get("Content-Length", 0))
        if length <= 0 or length > MAX_UPLOAD_BYTES:
            self.send_error(413, f"Body must be 1..{MAX_UPLOAD_BYTES} bytes")
            return

        body = self.rfile.read(length)

        # Un utilisateur ne doit avoir qu'un seul fichier a la fois : purge
        # les autres extensions avant d'ecrire la nouvelle, sinon un ancien
        # avatar .png resterait servi en cas de bascule vers .jpg (une seule
        # extension par utilisateur, la premiere trouvee, "gagne" au GET).
        for other_ext in ALLOWED_CONTENT_TYPES.values():
            candidate = _avatar_dir() / f"{username}{other_ext}"
            if candidate.exists():
                candidate.unlink()

        target = _avatar_dir() / f"{username}{ext}"
        target.write_bytes(body)

        self.send_response(204)
        self.end_headers()

    def do_DELETE(self):
        username = self._username_from_path()
        if username is None:
            self.send_error(404)
            return
        if not self._check_owner(username):
            return

        existing = _find_existing(username)
        if existing is not None:
            existing.unlink()
        self.send_response(204)
        self.end_headers()

    def log_message(self, format, *args):
        sys.stderr.write(f"{self.address_string()} - {format % args}\n")


def main():
    port = int(os.environ.get("PORT", "8085"))
    if not os.environ.get("NAVIDROME_URL"):
        print(
            "AVERTISSEMENT: NAVIDROME_URL non defini -- seule l'ancienne cle "
            "X-Api-Key peut etre verifiee, les apps a jour seront refusees.",
            file=sys.stderr,
        )
    _avatar_dir()
    server = ThreadingHTTPServer(("0.0.0.0", port), Handler)
    print(f"Vinland avatar server listening on :{port}, storing in {_avatar_dir()}")
    server.serve_forever()


if __name__ == "__main__":
    main()
