"""Client Lidarr pour le download-worker de Vinland.

But : avant de retomber sur spotdl/YouTube (qualite audio moindre, souvent
absent pour les artistes niche), tenter un telechargement torrent via la
stack deja installee sur le NAS de l'utilisateur (Lidarr + Prowlarr comme
source d'indexers + qBittorrent comme client de telechargement, tous
configures directement dans Lidarr -- ce module ne parle qu'a l'API REST de
Lidarr, jamais a qBittorrent/Prowlarr directement).

Lidarr raisonne par ALBUM, pas par piste : on ne peut donc tenter Lidarr que
si un nom d'album est connu (voir try_download). Quand ce n'est pas le cas
(single Deezer "Inconnu"), server.py saute directement au repli spotdl.

Prerequis cote NAS avant que ceci fonctionne (a faire une fois dans l'UI de
Lidarr, rien ici ne le configure automatiquement) :
  - Un dossier racine (Settings > Media Management > Root Folders) qui
    pointe vers LE MEME stockage que Navidrome (comme MUSIC_DIR pour spotdl).
  - Au moins un indexer musique dans Prowlarr, synchronise vers Lidarr
    (Prowlarr > Settings > Apps > Lidarr) -- les indexers generalistes
    (films/series) ont peu ou pas de musique.
  - Un client de telechargement (qBittorrent) configure dans Lidarr
    (Settings > Download Clients), avec l'import automatique active.

Variables d'environnement :
  LIDARR_URL                    ex: http://localhost:8686 ou une URL Funnel
                                 (optionnel : si absent, Lidarr est juste
                                 saute et server.py retombe sur spotdl)
  LIDARR_API_KEY                cle API Lidarr (Settings > General)
  LIDARR_ROOT_FOLDER            chemin racine cote Lidarr pour un artiste pas
                                 encore connu de lui (defaut : le 1er dossier
                                 racine configure dans Lidarr)
  LIDARR_QUALITY_PROFILE_ID     defaut : le 1er profil qualite configure
  LIDARR_METADATA_PROFILE_ID    defaut : le 1er profil metadonnees configure
"""

from __future__ import annotations

import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from collections.abc import Callable
from functools import lru_cache

OnStage = Callable[[str], None]


def _base_url() -> str:
    return os.environ.get("LIDARR_URL", "").rstrip("/")


def configured() -> bool:
    return bool(_base_url() and os.environ.get("LIDARR_API_KEY"))


def _request(
    method: str,
    path: str,
    params: dict | None = None,
    json_body: dict | None = None,
    timeout: int = 20,
):
    url = _base_url() + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    data = json.dumps(json_body).encode("utf-8") if json_body is not None else None
    req = urllib.request.Request(
        url,
        data=data,
        method=method,
        headers={
            "X-Api-Key": os.environ["LIDARR_API_KEY"],
            "Content-Type": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        body = resp.read()
        return json.loads(body) if body else None


def _normalize(text: str) -> str:
    return re.sub(r"[^\w]+", "", text.lower())


@lru_cache(maxsize=1)
def _default_quality_profile_id() -> int:
    override = os.environ.get("LIDARR_QUALITY_PROFILE_ID")
    if override:
        return int(override)
    return _request("GET", "/api/v1/qualityprofile")[0]["id"]


@lru_cache(maxsize=1)
def _default_metadata_profile_id() -> int:
    override = os.environ.get("LIDARR_METADATA_PROFILE_ID")
    if override:
        return int(override)
    return _request("GET", "/api/v1/metadataprofile")[0]["id"]


@lru_cache(maxsize=1)
def _root_folder() -> str:
    override = os.environ.get("LIDARR_ROOT_FOLDER")
    if override:
        return override
    return _request("GET", "/api/v1/rootfolder")[0]["path"]


def _find_existing_artist(name: str) -> dict | None:
    target = _normalize(name)
    for artist in _request("GET", "/api/v1/artist") or []:
        if _normalize(artist.get("artistName", "")) == target:
            return artist
    return None


def _get_or_add_artist(name: str) -> dict | None:
    """Retrouve l'artiste dans la bibliotheque Lidarr existante, ou l'ajoute
    depuis la recherche MusicBrainz sinon. monitored=False au niveau artiste
    (et searchForMissingAlbums=False) : on ne veut PAS que Lidarr se mette a
    chercher toute la discographie, seulement l'album demande -- voir
    try_download qui monitore cet album precis apres coup."""
    existing = _find_existing_artist(name)
    if existing is not None:
        return existing
    lookups = _request("GET", "/api/v1/artist/lookup", params={"term": name}) or []
    if not lookups:
        return None
    match = lookups[0]
    payload = {
        "artistName": match.get("artistName", name),
        "foreignArtistId": match["foreignArtistId"],
        "qualityProfileId": _default_quality_profile_id(),
        "metadataProfileId": _default_metadata_profile_id(),
        "rootFolderPath": _root_folder(),
        "monitored": False,
        "monitorNewItems": "none",
        "addOptions": {"monitor": "none", "searchForMissingAlbums": False},
    }
    return _request("POST", "/api/v1/artist", json_body=payload)


def _find_album(artist_id: int, album_title: str) -> dict | None:
    albums = _request("GET", "/api/v1/album", params={"artistId": artist_id}) or []
    target = _normalize(album_title)
    if not target:
        return None
    for album in albums:
        if _normalize(album.get("title", "")) == target:
            return album
    # Repli tolerant (ex: "Album (Deluxe Edition)" cote Lidarr vs "Album"
    # cote Deezer) : un sous-titre en plus/en moins ne doit pas faire
    # echouer le matching.
    for album in albums:
        normalized = _normalize(album.get("title", ""))
        if target in normalized or normalized in target:
            return album
    return None


def _find_album_with_retry(
    artist_id: int, album_title: str, attempts: int = 6, delay: float = 5.0
) -> dict | None:
    """Un artiste tout juste ajoute n'a pas encore sa discographie peuplee
    par Lidarr (fetch async en arriere-plan cote Lidarr) -- retente plutot
    que d'abandonner immediatement."""
    for i in range(attempts):
        album = _find_album(artist_id, album_title)
        if album is not None:
            return album
        if i < attempts - 1:
            time.sleep(delay)
    return None


def _monitor_album(album: dict) -> None:
    if album.get("monitored"):
        return
    updated = dict(album)
    updated["monitored"] = True
    _request("PUT", f"/api/v1/album/{album['id']}", json_body=updated)


def _trigger_album_search(album_id: int) -> None:
    _request(
        "POST",
        "/api/v1/command",
        json_body={"name": "AlbumSearch", "albumIds": [album_id]},
    )


def _album_fully_downloaded(album: dict) -> bool:
    stats = album.get("statistics") or {}
    total = stats.get("trackCount", 0)
    have = stats.get("trackFileCount", 0)
    return total > 0 and have >= total


def _wait_for_album(album_id: int, timeout_seconds: int) -> bool:
    """Sonde jusqu'a ce que Lidarr ait grab + importe tous les fichiers de
    l'album (statistics.trackFileCount >= trackCount), ou abandonne au
    timeout. Pas de delai fixe devine : un grab torrent peut prendre de
    quelques secondes (indexer rapide, petit fichier) a plusieurs dizaines
    de minutes (seed lent) -- LIDARR_TIMEOUT_SECONDS cote appelant borne ca."""
    time.sleep(5)  # laisse Lidarr lancer sa recherche avant le 1er poll
    deadline = time.monotonic() + timeout_seconds
    while time.monotonic() < deadline:
        try:
            album = _request("GET", f"/api/v1/album/{album_id}")
        except Exception:  # noqa: BLE001 - hoquet reseau, on retente jusqu'au timeout
            time.sleep(10)
            continue
        if album is not None and _album_fully_downloaded(album):
            return True
        time.sleep(10)
    return False


def try_download(
    artist: str, album: str, on_stage: OnStage, timeout_seconds: int
) -> bool:
    """Tente de faire telecharger l'album entier (pas juste la piste
    demandee -- Lidarr grab par album) via Lidarr/Prowlarr/qBittorrent.
    Renvoie True si les fichiers sont maintenant sur le disque partage
    (l'appelant fait son propre diff avant/apres pour les lister, ce module
    ne touche jamais au systeme de fichiers), False si Lidarr n'est pas
    configure ou n'a pas abouti -- l'appelant doit alors retomber sur spotdl.
    Ne leve jamais : toute erreur (Lidarr injoignable, artiste/album
    introuvable, aucun indexer configure...) est avalee et journalisee,
    parce qu'un souci Lidarr ne doit jamais faire echouer completement une
    demande de telechargement qui aurait pu aboutir via spotdl."""
    if not configured():
        return False
    try:
        on_stage("lidarr_searching_artist")
        artist_obj = _get_or_add_artist(artist)
        if artist_obj is None:
            print(f"LIDARR: artiste introuvable: {artist!r}", file=sys.stderr)
            return False

        on_stage("lidarr_searching_album")
        album_obj = _find_album_with_retry(artist_obj["id"], album)
        if album_obj is None:
            print(f"LIDARR: album introuvable: {artist!r} - {album!r}", file=sys.stderr)
            return False

        if _album_fully_downloaded(album_obj):
            return True  # deja dans la bibliotheque Lidarr, rien a re-telecharger

        _monitor_album(album_obj)
        _trigger_album_search(album_obj["id"])
        on_stage("lidarr_downloading")
        return _wait_for_album(album_obj["id"], timeout_seconds)
    except Exception as exc:  # noqa: BLE001 - voir docstring : jamais fatal
        print(f"LIDARR error, repli sur spotdl: {exc}", file=sys.stderr)
        return False
