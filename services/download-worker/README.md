# download-worker

Service de telechargement automatique pour Vinland. Recoit "artiste - titre"
depuis l'app (typiquement un morceau trouve via la decouverte Deezer mais
absent du NAS), tente d'abord un telechargement torrent via **Lidarr**
(qualite/fiabilite superieure, surtout pour les artistes niche -- voir
`lidarr.py`), et si Lidarr n'est pas configure ou n'a rien trouve, retombe
sur [spotDL](https://github.com/spotDL/spotify-downloader) (recherche
Spotify pour les metadonnees, audio recupere sur YouTube Music/YouTube).
Dans les deux cas, le resultat est range dans la bibliotheque Navidrome
partagee puis un scan Navidrome est declenche pour qu'il apparaisse sans
attendre le scan periodique.

spotDL a ete choisi comme plan de repli plutot que Spotiflac/Spotiflac
Next : ces derniers donnent un vrai FLAC via Tidal/Qobuz/Deezer/Amazon mais
leur moteur reel (les "extensions" de connexion a ces plateformes) n'est
pas inclus dans le paquet Python/CLI open-source -- il faut un registre
d'extensions ferme, manifestement lie a l'app payante. spotDL n'a besoin
d'aucun compte (juste l'API publique Spotify pour les metadonnees) et
fonctionne immediatement en headless. Qualite audio moindre (YouTube au
lieu du vrai FLAC ou d'un rip torrent), d'ou Lidarr comme premier essai
desormais que cette stack tourne deja sur le NAS de l'utilisateur.

## Lidarr (essaye avant spotdl)

`lidarr.py` parle a l'API REST de Lidarr : cherche/ajoute l'artiste,
monitore l'album demande (et seulement celui-la, pas toute la
discographie), declenche une recherche, et attend que Lidarr ait grab +
importe tous les fichiers de l'album (statistics.trackFileCount >=
trackCount). Seulement tente si un **nom d'album** est connu -- Lidarr
raisonne par album, pas par piste, contrairement a spotdl.

Prerequis cote NAS (une seule fois, dans l'UI de Lidarr -- rien de tout ca
n'est automatise ici) :
1. Un dossier racine (Settings > Media Management > Root Folders) qui
   pointe vers **le meme stockage que Navidrome**, comme MUSIC_DIR pour
   spotdl.
2. Au moins un indexer **musique** ajoute dans Prowlarr et synchronise vers
   Lidarr (Prowlarr > Settings > Apps > Lidarr) -- les indexers
   generalistes films/series ont peu ou pas de musique, c'est la cause la
   plus frequente d'un album niche introuvable.
3. Un client de telechargement (qBittorrent) configure dans Lidarr
   (Settings > Download Clients), import automatique active.

Variables d'environnement : `LIDARR_URL`, `LIDARR_API_KEY` (obligatoires
pour activer ce chemin -- absent = comportement identique a avant, spotdl
seul), `LIDARR_ROOT_FOLDER` / `LIDARR_QUALITY_PROFILE_ID` /
`LIDARR_METADATA_PROFILE_ID` (optionnels, sinon le 1er configure dans
Lidarr est utilise), `LIDARR_TIMEOUT_SECONDS` (defaut 900 = 15 min avant
repli sur spotdl -- un torrent peut prendre plus longtemps qu'un
telechargement YouTube direct).

Limite connue (v1) : une meme requete concurrente pour plusieurs titres du
meme album (bouton "Telecharger (N titres)" cote app) declenche N
recherches Lidarr independantes pour le meme album au lieu d'une seule
mutualisee -- redondant mais pas casse (Lidarr ignore une recherche
redondante une fois l'album deja monitore/en cours). A optimiser plus tard
si ca devient genant (coalescer les requetes par artiste+album cote
worker).

Le champ `"stage"` de chaque job (`GET /downloads/<job_id>`) permet a l'app
d'afficher l'etape en cours (recherche Lidarr, telechargement, repli
spotdl, mise a jour bibliotheque...) plutot qu'un simple spinner -- voir
`_set_stage()` dans `server.py` pour la liste des valeurs possibles.

## Deployer sur le NAS (a cote de Navidrome)

1. Copier ce dossier sur le NAS, remplir les valeurs `change-moi` dans
   `docker-compose.yml` (cle API, URL/identifiants Navidrome), et surtout
   pointer le volume `music_data` vers le **meme stockage que Navidrome**
   (voir le commentaire en tete du fichier) -- sinon les fichiers
   telecharges ne seront jamais vus par Navidrome.

2. Lancer :

   ```bash
   docker compose up -d --build
   ```

3. Exposer `/downloads` sur le **meme hostname Funnel** que Navidrome
   (comme pour `avatar-server` et `jam_relay`, pas besoin d'un nouveau
   nom de domaine/certificat) :

   ```bash
   tailscale serve --bg --set-path=/download-worker http://127.0.0.1:8090
   tailscale funnel --bg 443 on
   ```

4. Cote app, remplir `lib/config/download_worker_config.dart` (gitignore,
   a creer sur le modele de `avatar_config.dart`) avec l'URL Funnel +
   `/download-worker` et la meme cle API que dans `docker-compose.yml`.

## Tester en local avant de deployer

```bash
pip install -r requirements.txt
DOWNLOAD_WORKER_API_KEY=test MUSIC_DIR=./test-music python server.py
```

```bash
curl -X POST http://localhost:8090/downloads \
  -H "X-Api-Key: test" -H "Content-Type: application/json" \
  -d '{"artist": "Daft Punk", "title": "One More Time"}'
# -> {"job_id": "...", "status": "queued"}

curl http://localhost:8090/downloads/<job_id> -H "X-Api-Key: test"
```

Sans `NAVIDROME_URL`/`NAVIDROME_USER`/`NAVIDROME_PASSWORD`, le
telechargement fonctionne quand meme -- seul le scan Navidrome
post-telechargement est saute (log un avertissement au demarrage).

## Importer des fichiers audio locaux (POST /imports)

Recoit un ou plusieurs fichiers audio locaux (upload depuis l'app, ex: mp3
recuperes ailleurs qu'en streaming) en `multipart/form-data`, les range dans
`<MUSIC_DIR>/_manual-imports/<job_id>/`, declenche un scan Navidrome et
attend sa fin (au lieu d'un delai fixe -- utile pour un gros lot, ex: toute
la bibliotheque "titres likes" d'un ami exportee ailleurs), puis tente de
retrouver le `song_id` Subsonic de chaque fichier (tags ID3 via mutagen,
repli sur le nom de fichier "Artiste - Titre.mp3") pour que l'app puisse
l'ajouter directement a une playlist sans que l'utilisateur ait a chercher
le morceau lui-meme.

```bash
curl -X POST http://localhost:8090/imports \
  -H "X-Api-Key: test" \
  -F "files=@/chemin/vers/Morceau 1.mp3" \
  -F "files=@/chemin/vers/Morceau 2.mp3"
# -> {"job_id": "...", "status": "queued", "file_count": 2}

curl http://localhost:8090/imports/<job_id> -H "X-Api-Key: test"
# -> job avec, par fichier, artist/title lus et song_id si trouve
```

Un fichier dont le `song_id` reste `null` n'a pas ete retrouve par la
recherche Subsonic (tags absents/inhabituels, scan pas encore termine cote
Navidrome...) -- l'app doit alors le signaler a l'utilisateur plutot que de
l'ajouter silencieusement.

## Suppression automatique des morceaux peu ecoutes

Regle : un morceau ni ecoute, ni like, ni present dans une playlist depuis
`DELETION_TRASH_AFTER_DAYS` jours (30 par defaut, mesures depuis sa derniere
activite -- derniere ecoute ou date d'ajout au NAS si jamais ecoute) est
deplace dans `<MUSIC_DIR>/.trash/` (invisible pour Navidrome, dossier
commencant par un point). S'il n'a toujours pas d'activite
`DELETION_PURGE_AFTER_DAYS` jours plus tard (14 par defaut), il est supprime
definitivement. Voir `deletion.py` pour le detail.

Necessite d'abord que l'app fasse remonter les ecoutes au NAS
(`NavidromeService.scrobble`, appele par `AppState.playTrack`) -- sans ca,
Navidrome ne sait pas quand un morceau a ete ecoute.

**Desactivee par defaut** (`DELETION_ENABLED=false`) -- avant de l'activer,
verifie toi-meme ce qu'elle ferait :

```bash
curl http://localhost:8090/maintenance/deletion-candidates -H "X-Api-Key: ..."
# -> previsualisation complete (rien n'est deplace), avec des compteurs de
#    diagnostic (starred_or_playlisted / too_recent / no_usable_date / eligible)
#    si le resultat semble bizarre

curl http://localhost:8090/maintenance/trash -H "X-Api-Key: ..."
# -> ce qui est actuellement en corbeille et dans combien de jours ce sera purge

curl -X POST http://localhost:8090/maintenance/run-deletion-check -H "X-Api-Key: ..."
# -> declenche un vrai passage (deplacement + purge) immediatement, sans
#    attendre le prochain passage planifie -- utile pour tester
```

Limite connue (v1) : "ecoute"/"like" ne sont verifies que pour le compte
Navidrome configure (`NAVIDROME_USER`), pas encore agrege sur plusieurs
comptes si la famille utilise un jour des comptes Navidrome separes --
Subsonic associe ecoutes/likes au compte authentifie, il faudrait alors
interroger chaque compte. "Dans une playlist" est deja correct tous
utilisateurs confondus (`getPlaylists.view` renvoie toutes les playlists du
serveur).

## Autres limites connues (a ameliorer plus tard)

- Jobs de telechargement suivis en memoire uniquement : un redemarrage du
  conteneur perd l'historique des telechargements en cours/recents.
  Acceptable a l'echelle d'un usage familial, mais a revoir (fichier JSON ou
  SQLite) si ca devient genant.

## Invitations (création de compte)

`invitations.py` crée un compte Navidrome pour la personne qui reçoit un
lien. Rien à régler : il utilise `NAVIDROME_USER` / `NAVIDROME_PASSWORD`,
**qui doivent être ceux d'un compte admin** de Navidrome.

| Route | Accès | Rôle |
|---|---|---|
| `POST /invitations` | admin | crée un lien |
| `GET /invitations` | admin | liens en attente |
| `DELETE /invitations/<id>` | admin | annule un lien |
| `GET /accounts` | admin | comptes non admin |
| `POST /password-resets` | admin | lien pour refaire le mot de passe d'un compte non admin |
| `GET /invite/<code>` | public | page web du lien |
| `GET /invite/<code>/info` | public | qui invite |
| `POST /invite/<code>` | public | crée le compte (jamais admin), ou change son mot de passe |

Un code sert une fois et expire au bout de 7 jours. Seule son empreinte
SHA-256 est gardée, dans `<MUSIC_DIR>/.vinland/invitations.json`, et il est
masqué dans les journaux.

## Espace admin

Routes `/admin/*` (compte admin de Navidrome seulement) : `admin.py` pour les
comptes, l'état du serveur et l'annonce, `stats.py` pour les écoutes,
`polls.py` pour les sondages. La
liste est en tête de `server.py`. Rien à régler, mêmes identifiants que les
invitations.

L'app envoie les écoutes de chaque compte (`POST /plays`). Elles sont gardées
en totaux par jour dans `<MUSIC_DIR>/.vinland/stats.db`, 400 jours au plus.
Les sondages sont dans `<MUSIC_DIR>/.vinland/polls.db` : une réponse par compte
(`GET /polls`, `POST /polls/<id>/answer`), que seul un admin peut lire.
Un compte admin ne peut être ni supprimé ni modifié par ces routes.

## Téléchargements en série (titres manquants)

`batches.py` télécharge toute la liste d'un compte, un titre à la fois
(l'autre place reste libre pour les demandes individuelles). `POST /batches`
ajoute des titres, `GET /batches` donne l'avancement, `DELETE /batches`
arrête. La file est dans `<MUSIC_DIR>/.vinland/batches.json` et reprend après
un redémarrage. Pause d'une demi-heure après 5 échecs de suite, ou s'il reste
moins de `BATCH_MIN_FREE_GB` (10 par défaut).

## Volume égalisé (ReplayGain)

Après chaque téléchargement ou import, `loudness.py` mesure le volume perçu
du titre (EBU R128, ffmpeg) et l'écrit dans ses tags ReplayGain. L'app s'en
sert pour baisser les titres trop forts (Paramètres > Lecture > Volume
égalisé).

Pour la bibliothèque déjà en place (une fois, puis après un import à la
main) — dans le shell du NAS :

```sh
docker exec vinland-download-worker python loudness.py /music
```

Les titres déjà tagués sont sautés (`--force` pour tout remesurer). Compter
quelques secondes par titre ; Navidrome relit les tags au scan suivant.
