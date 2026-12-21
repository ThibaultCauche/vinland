"""Regle de suppression automatique des morceaux peu ecoutes pour Vinland.

Regle (definie avec l'utilisateur) : un morceau ni ecoute, ni like, ni present
dans une playlist depuis 30 jours (mesures depuis sa derniere activite -- la
plus recente entre derniere ecoute et date d'ajout au NAS s'il n'a jamais ete
ecoute) est deplace dans une corbeille locale sur le NAS. S'il n'a toujours
pas d'activite 14 jours plus tard, il est supprime definitivement.

Jamais de suppression directe : la corbeille (<MUSIC_DIR>/.trash/...) reste
sur le meme volume, dans un dossier commence par un point que Navidrome
ignore par defaut au scan (donc le morceau disparait de la bibliotheque des
qu'il y est deplace, sans attendre le passage en corbeille -- Navidrome ne le
"voit" plus). Chaque fichier trashe est accompagne d'un sidecar
"<fichier>.trashed_at" (timestamp ISO) : c'est la seule maniere de savoir
depuis quand il y est, puisque Navidrome ne connait plus ce fichier une fois
sorti de son arborescence scannee.

Limite connue (v1) : "ecoute"/"like" sont verifies seulement pour le compte
Navidrome configure (NAVIDROME_USER), pas encore agrege sur tous les comptes
utilisateurs si la famille utilise plusieurs comptes Navidrome un jour --
Subsonic associe ecoutes/likes au compte authentifie, il faudrait alors
interroger chaque compte separement (identifiants a ajouter en config).
"getPlaylists.view" en revanche renvoie deja toutes les playlists du serveur
quand on interroge avec un compte admin, donc "dans une playlist" est deja
correct tous utilisateurs confondus.
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import secrets
import shutil
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path

logger = logging.getLogger(__name__)

TRASH_DIRNAME = ".trash"
TRASHED_AT_SUFFIX = ".trashed_at"
_BATCH_SIZE = 16  # meme taille de lot que fetchAllTracks cote app (voir
# navidrome_service.dart) -- au-dela, des handshakes TLS concurrents sur le
# tunnel Tailscale ont echoue chez l'utilisateur.


def _navidrome_base_url() -> str:
    return os.environ.get("NAVIDROME_URL", "").rstrip("/")


def _navidrome_creds_configured() -> bool:
    return bool(
        _navidrome_base_url()
        and os.environ.get("NAVIDROME_USER")
        and os.environ.get("NAVIDROME_PASSWORD")
    )


def _subsonic_get(
    endpoint: str, params: dict | None = None, timeout: int = 15, retries_left: int = 2
):
    """Un appel Subsonic authentifie avec NAVIDROME_USER/PASSWORD, meme schema
    d'auth (salt + md5(password+salt)) que lib/services/navidrome_service.dart
    et server.py::_trigger_navidrome_scan.

    Reessaie sur echec transitoire ("The handshake operation timed out"),
    meme souci que fetchAlbumTracks cote app (navidrome_service.dart) : le
    tunnel Tailscale n'aime pas trop de handshakes TLS concurrents (on en
    ouvre jusqu'a _BATCH_SIZE a la fois ici), et un appel qui echoue sans
    retry perd silencieusement tout ce qu'il devait rapporter -- inacceptable
    pour une regle qui decide de supprimer des fichiers.
    """
    user = os.environ["NAVIDROME_USER"]
    password = os.environ["NAVIDROME_PASSWORD"]
    salt = secrets.token_hex(6)
    token = hashlib.md5((password + salt).encode("utf-8")).hexdigest()
    query = {
        "u": user,
        "t": token,
        "s": salt,
        "v": "1.16.1",
        "c": "vinland-download-worker",
        "f": "json",
        **(params or {}),
    }
    url = f"{_navidrome_base_url()}/rest/{endpoint}?{urllib.parse.urlencode(query)}"
    try:
        with urllib.request.urlopen(url, timeout=timeout) as resp:
            body = json.loads(resp.read().decode("utf-8"))
        return body.get("subsonic-response", {})
    except Exception:
        if retries_left <= 0:
            raise
        time.sleep(0.4)
        return _subsonic_get(
            endpoint, params, timeout=timeout, retries_left=retries_left - 1
        )


@dataclass
class SongInfo:
    id: str
    title: str
    artist: str
    album: str
    path: (
        str  # relatif a la racine musique Navidrome, ex: "Artist/Album/01 - Titre.mp3"
    )
    created: str | None  # date d'ajout ISO
    played: str | None = None  # derniere lecture ISO (rempli plus tard)
    play_count: int = 0
    starred: bool = False
    in_playlist: bool = False


def _list_all_songs() -> list[SongInfo]:
    """Parcourt toute la bibliotheque (comme fetchAllTracks cote app) pour
    obtenir chaque morceau avec son chemin fichier relatif."""
    albums: list[dict] = []
    offset = 0
    page_size = 500
    while True:
        data = _subsonic_get(
            "getAlbumList2.view",
            {
                "type": "alphabeticalByName",
                "size": str(page_size),
                "offset": str(offset),
            },
        )
        page = (data.get("albumList2") or {}).get("album") or []
        if not page:
            break
        albums.extend(page)
        if len(page) < page_size:
            break
        offset += page_size

    songs: list[SongInfo] = []

    def fetch_album_songs(album_id: str) -> list[SongInfo]:
        try:
            data = _subsonic_get("getAlbum.view", {"id": album_id})
        except Exception as exc:  # noqa: BLE001
            # Un album qui echoue meme apres les retries de _subsonic_get ne
            # doit pas faire perdre tous les autres -- au pire ses titres ne
            # sont pas consideres ce passage-ci, retentera au prochain.
            logger.warning("getAlbum.view failed for %s: %s", album_id, exc)
            return []
        entries = (data.get("album") or {}).get("song") or []
        result = []
        for s in entries:
            path = s.get("path")
            if not path:
                continue
            result.append(
                SongInfo(
                    id=str(s["id"]),
                    title=str(s.get("title", "")),
                    artist=str(s.get("artist", "")),
                    album=str(s.get("album", "")),
                    path=str(path),
                    created=s.get("created"),
                )
            )
        return result

    with ThreadPoolExecutor(max_workers=_BATCH_SIZE) as pool:
        for batch_result in pool.map(
            fetch_album_songs, [a["id"] for a in albums if a.get("id")]
        ):
            songs.extend(batch_result)

    return songs


def _list_starred_song_ids() -> set[str]:
    # Contrairement a fetch_album_songs (qui avale une erreur par album pour
    # ne pas perdre tout le reste), une erreur ici n'est PAS avalee : rater
    # la liste des morceaux likes risquerait de considerer un morceau aime
    # comme "pas like" et de le rendre supprimable a tort -- mieux vaut faire
    # echouer tout le passage de verification que de prendre ce risque.
    data = _subsonic_get("getStarred2.view")
    starred = (data.get("starred2") or {}).get("song") or []
    return {str(s["id"]) for s in starred}


def _list_playlisted_song_ids() -> set[str]:
    # Meme raisonnement que _list_starred_song_ids : pas d'erreur avalee ici,
    # rater une playlist rendrait a tort ses morceaux supprimables.
    data = _subsonic_get("getPlaylists.view")
    playlists = (data.get("playlists") or {}).get("playlist") or []
    ids: set[str] = set()

    def fetch_playlist_songs(playlist_id: str) -> set[str]:
        pdata = _subsonic_get("getPlaylist.view", {"id": playlist_id})
        entries = (pdata.get("playlist") or {}).get("entry") or []
        return {str(e["id"]) for e in entries}

    with ThreadPoolExecutor(max_workers=_BATCH_SIZE) as pool:
        for batch_ids in pool.map(
            fetch_playlist_songs, [p["id"] for p in playlists if p.get("id")]
        ):
            ids |= batch_ids

    return ids


def _fill_played_info(songs: list[SongInfo]) -> None:
    """Un appel getSong.view par morceau (donne played/playCount du point de
    vue du compte configure) -- en lots paralleles, comme le reste."""

    def fetch(song: SongInfo) -> None:
        try:
            data = _subsonic_get("getSong.view", {"id": song.id}, timeout=10)
            entry = data.get("song") or {}
            song.played = entry.get("played")
            song.play_count = int(entry.get("playCount", 0) or 0)
        except Exception as exc:  # noqa: BLE001
            logger.warning("getSong.view failed for %s: %s", song.id, exc)

    with ThreadPoolExecutor(max_workers=_BATCH_SIZE) as pool:
        list(pool.map(fetch, songs))


def _last_activity_iso(song: SongInfo) -> str | None:
    """La plus recente entre derniere ecoute et date d'ajout -- baseline pour
    un morceau jamais ecoute (pas d'activite = date d'ajout, pas "jamais"
    litteralement, sinon un morceau tout juste telecharge serait supprimable
    des le lendemain)."""
    candidates = [d for d in (song.played, song.created) if d]
    return max(candidates) if candidates else None


def _parse_iso(value: str) -> float | None:
    try:
        # Navidrome renvoie des dates ISO8601 avec 'Z' ; fromisoformat (3.11+)
        # ne le digere pas telle quelle sur toutes les versions de Python.
        from datetime import datetime

        return datetime.fromisoformat(value).timestamp()
    except Exception:  # noqa: BLE001
        return None


@dataclass
class DeletionCandidate:
    song: SongInfo
    last_activity: str | None
    days_inactive: float | None


@dataclass
class DeletionStats:
    """Compteurs de diagnostic -- utilises par /maintenance/deletion-candidates
    pour comprendre pourquoi un resultat semble incoherent (ex: 0 candidat
    sur une grosse bibliotheque) sans avoir a rejouer la logique a la main."""

    total_songs: int = 0
    starred_or_playlisted: int = 0
    no_usable_date: int = 0
    too_recent: int = 0
    eligible: int = 0


def find_deletion_candidates(
    trash_after_days: int,
) -> tuple[list[DeletionCandidate], DeletionStats]:
    """Calcule, sans rien deplacer, la liste des morceaux eligibles a la
    corbeille selon la regle (+ des compteurs de diagnostic). Utilise a la
    fois par le mode dry-run et par le vrai passage de suppression, pour
    qu'ils ne puissent jamais diverger."""
    songs = _list_all_songs()
    starred_ids = _list_starred_song_ids()
    playlisted_ids = _list_playlisted_song_ids()
    _fill_played_info(songs)

    stats = DeletionStats(total_songs=len(songs))
    now = time.time()
    candidates = []
    for song in songs:
        song.starred = song.id in starred_ids
        song.in_playlist = song.id in playlisted_ids
        if song.starred or song.in_playlist:
            stats.starred_or_playlisted += 1
            continue

        last_activity = _last_activity_iso(song)
        last_ts = _parse_iso(last_activity) if last_activity else None
        if last_ts is None:
            # Pas de date d'ajout ni de lecture exploitable -- on ne touche
            # jamais a un morceau dont on ne peut pas dater l'activite, par
            # prudence (mieux vaut garder un morceau a tort que supprimer un
            # morceau recent a tort).
            stats.no_usable_date += 1
            continue

        days_inactive = (now - last_ts) / 86400
        if days_inactive < trash_after_days:
            stats.too_recent += 1
            continue

        stats.eligible += 1
        candidates.append(
            DeletionCandidate(
                song=song, last_activity=last_activity, days_inactive=days_inactive
            )
        )

    return candidates, stats


def _trash_dir(music_dir: Path) -> Path:
    d = music_dir / TRASH_DIRNAME
    d.mkdir(parents=True, exist_ok=True)
    return d


def move_to_trash(music_dir: Path, candidates: list[DeletionCandidate]) -> list[str]:
    """Deplace chaque fichier candidat vers <music_dir>/.trash/<meme chemin
    relatif>, avec un sidecar horodate. Retourne les chemins effectivement
    deplaces."""
    moved: list[str] = []
    for c in candidates:
        source = music_dir / c.song.path
        if not source.exists():
            logger.warning("Trash: source introuvable, ignore: %s", source)
            continue

        dest = _trash_dir(music_dir) / c.song.path
        dest.parent.mkdir(parents=True, exist_ok=True)
        try:
            shutil.move(str(source), str(dest))
        except Exception as exc:  # noqa: BLE001
            logger.warning("Trash: echec du deplacement de %s: %s", source, exc)
            continue

        sidecar = Path(str(dest) + TRASHED_AT_SUFFIX)
        sidecar.write_text(str(time.time()), encoding="utf-8")
        moved.append(str(dest))

    return moved


def purge_old_trash(music_dir: Path, purge_after_days: int) -> list[str]:
    """Supprime definitivement ce qui est en corbeille depuis plus de
    [purge_after_days] jours (horodatage lu dans le sidecar, seule source de
    verite puisque Navidrome ne connait plus ces fichiers)."""
    trash = _trash_dir(music_dir)
    now = time.time()
    purged: list[str] = []

    for sidecar in trash.rglob(f"*{TRASHED_AT_SUFFIX}"):
        audio_file = Path(str(sidecar)[: -len(TRASHED_AT_SUFFIX)])
        try:
            trashed_at = float(sidecar.read_text(encoding="utf-8").strip())
        except Exception:  # noqa: BLE001, S112 - sidecar illisible : ignore
            continue

        if (now - trashed_at) / 86400 < purge_after_days:
            continue

        if audio_file.exists():
            audio_file.unlink()
        sidecar.unlink()
        purged.append(str(audio_file))

        # Nettoie les dossiers artiste/album devenus vides dans la corbeille.
        parent = audio_file.parent
        while parent != trash and parent.exists() and not any(parent.iterdir()):
            parent.rmdir()
            parent = parent.parent

    return purged
