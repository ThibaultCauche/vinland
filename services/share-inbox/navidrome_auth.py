"""Authentification des services maison par le compte Navidrome de chacun.

Avant, l'app envoyait une cle partagee (X-Api-Key) compilee dans l'APK et le
zip Windows, publics sur GitHub : n'importe qui pouvait la lire et agir au
nom de n'importe quel utilisateur. Maintenant l'app envoie les memes
identifiants Subsonic que pour Navidrome (jeton md5 + sel, ou cle d'API
OpenSubsonic), en en-tetes :

  X-Subsonic-User    nom d'utilisateur (encode URL)
  X-Subsonic-Token   md5(mot de passe + sel)
  X-Subsonic-Salt    le sel
ou
  X-Subsonic-ApiKey  cle d'API OpenSubsonic

Le service les fait verifier par Navidrome (getUser.view, qui renvoie aussi
le role admin) et garde la reponse quelques minutes en memoire pour ne pas
interroger Navidrome a chaque requete. Le mot de passe ne transite jamais.

Periode de transition : tant que ACCEPT_LEGACY_API_KEY vaut "true" (defaut),
l'ancienne cle X-Api-Key est encore acceptee pour les apps pas encore a jour,
mais elle ne donne aucune identite (donc jamais les droits admin). Passer
ACCEPT_LEGACY_API_KEY=false une fois tout le monde a jour.

Fichier identique dans chaque service (copie volontaire : chaque service
reste un dossier autonome a construire). La CI verifie que les copies ne
divergent pas.

Variables d'environnement :
  NAVIDROME_URL            URL de Navidrome vue depuis le service (obligatoire
                           pour la nouvelle authentification)
  ACCEPT_LEGACY_API_KEY    "true" (defaut) ou "false"
"""

from __future__ import annotations

import hashlib
import hmac
import json
import os
import threading
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass

CACHE_OK_SECONDS = 300
CACHE_KO_SECONDS = 30
_CACHE_MAX = 500


@dataclass(frozen=True)
class Identity:
    """Qui fait la requete. username None = ancienne cle partagee (aucune
    identite connue, jamais admin)."""

    username: str | None
    is_admin: bool = False

    @property
    def legacy(self) -> bool:
        return self.username is None

    def is_user(self, name: str) -> bool:
        """Vrai si la requete vient de [name] (Navidrome ignore la casse)."""
        return self.username is not None and self.username.lower() == name.lower()


_cache: dict[str, tuple[float, Identity | None]] = {}
_cache_lock = threading.Lock()


def _navidrome_url() -> str:
    return os.environ.get("NAVIDROME_URL", "").rstrip("/")


def legacy_key_accepted() -> bool:
    return os.environ.get("ACCEPT_LEGACY_API_KEY", "true").strip().lower() != "false"


def _subsonic_get(endpoint: str, params: dict) -> dict | None:
    """Reponse "subsonic-response" de Navidrome, ou None si refus/erreur."""
    base = _navidrome_url()
    if not base:
        return None
    query = urllib.parse.urlencode(
        {**params, "v": "1.16.1", "c": "vinland-services", "f": "json"}
    )
    try:
        with urllib.request.urlopen(
            f"{base}/rest/{endpoint}?{query}", timeout=10
        ) as resp:
            body = json.loads(resp.read())
    except Exception:  # noqa: BLE001 - Navidrome injoignable = pas d'identite
        return None
    data = body.get("subsonic-response") or {}
    return data if data.get("status") == "ok" else None


def _verify(auth: dict) -> Identity | None:
    """Demande a Navidrome qui sont ces identifiants. Avec une cle d'API, le
    nom n'est pas dans la requete : Navidrome renvoie l'utilisateur connecte
    a getUser sans nom ; sinon tokenInfo (OpenSubsonic) le donne."""
    username = auth.get("u")
    if username is None:
        data = _subsonic_get("getUser.view", auth)
        if data is None:
            info = _subsonic_get("tokenInfo.view", auth)
            username = ((info or {}).get("tokenInfo") or {}).get("username")
            if not username:
                return None
            data = _subsonic_get("getUser.view", {**auth, "username": username})
    else:
        data = _subsonic_get("getUser.view", {**auth, "username": username})
    user = (data or {}).get("user")
    if not user:
        return None
    return Identity(
        username=str(user.get("username") or username),
        is_admin=bool(user.get("adminRole")),
    )


def _auth_params(headers) -> dict | None:
    api_key = (headers.get("X-Subsonic-ApiKey") or "").strip()
    if api_key:
        return {"apiKey": api_key}
    user = urllib.parse.unquote((headers.get("X-Subsonic-User") or "").strip())
    token = (headers.get("X-Subsonic-Token") or "").strip()
    salt = (headers.get("X-Subsonic-Salt") or "").strip()
    if user and token and salt:
        return {"u": user, "t": token, "s": salt}
    return None


def identify(headers, legacy_key_env: str) -> Identity | None:
    """Identite de la requete, ou None si elle n'est pas authentifiee.

    [legacy_key_env] : nom de la variable qui contient l'ancienne cle du
    service (ex. SHARE_INBOX_API_KEY), acceptee pendant la transition."""
    auth = _auth_params(headers)
    if auth is not None:
        key = hashlib.sha256(
            json.dumps(auth, sort_keys=True).encode("utf-8")
        ).hexdigest()
        now = time.monotonic()
        with _cache_lock:
            hit = _cache.get(key)
            if hit is not None and hit[0] > now:
                return hit[1]
        identity = _verify(auth)
        ttl = CACHE_OK_SECONDS if identity is not None else CACHE_KO_SECONDS
        with _cache_lock:
            if len(_cache) >= _CACHE_MAX:
                _cache.clear()
            _cache[key] = (now + ttl, identity)
        return identity

    expected = os.environ.get(legacy_key_env, "")
    provided = headers.get("X-Api-Key", "")
    if (
        legacy_key_accepted()
        and expected
        and provided
        and hmac.compare_digest(provided.encode(), expected.encode())
    ):
        return Identity(username=None)
    return None


def clear_cache() -> None:
    """Pour les tests."""
    with _cache_lock:
        _cache.clear()
