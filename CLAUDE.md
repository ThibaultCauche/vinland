# Vinland -- notes pour Claude Code

## Conventions de travail

- **Jamais de push direct sur `main`** : toute modification passe par une
  branche puis une PR vers `main`. La PR ne se fusionne que si la CI
  (`.github/workflows/ci.yml`, check `app`) est verte.
- **Branches** : `mX/slug`, ou `X` est le jalon (M0 securite, M1 socle,
  M2 architecture, M3 lecture, M4 mode soiree). Ex : `m1/ci-socle`.
- **Commits conventionnels** : `feat:` (fonctionnalite), `fix:` (bug),
  `test:`, `docs:`, `style:` (formatage seul), `refactor:`, `ci:`,
  `chore:` (dependances, outillage). Message en francais, qui explique le
  pourquoi.
- **CHANGELOG.md** : chaque PR qui change quelque chose de visible ajoute
  une ligne dans la section « Non publie ». Au moment d'une release, cette
  section est renommee avec le numero de version et la date.
- **Avant d'ouvrir une PR** :
  ```bash
  ./tool/write_stub_config.sh   # seulement si lib/config/ est vide (CI, clone neuf)
  dart format lib test
  flutter analyze               # aucune nouvelle remarque
  flutter test
  (cd services/jam-relay && dart analyze && dart test)
  ruff check services && ruff format --check services
  ```
  `tool/write_stub_config.sh` n'ecrase jamais un fichier de config existant.
- **Releases** : `release.yml` rejoue toute la CI sur le commit tague avant
  de builder ; si elle est rouge, rien n'est publie (corriger, puis tagger
  une nouvelle version).

## Publier une nouvelle version (release Windows + Android)

1. Bump `version:` dans `pubspec.yaml` (ex: `1.1.5+7` -> `1.1.6+8` -- le nombre
   avant `+` doit suivre semver, celui apres `+` s'incremente toujours de 1).
2. Commit les changements en cours (features, fixes...) avec ce bump de version.
3. Faire arriver le tout sur `main` par une PR.
4. Publier, au choix :
   - **bouton** (telephone ou navigateur) : onglet Actions > « Publier une
     version » > « Run workflow », branche `main`. Le tag est cree tout seul a
     la fin ; refuse si la version de `pubspec.yaml` est deja publiee ;
   - **tag** : `git tag vX.Y.Z && git push origin vX.Y.Z` (le tag doit
     correspondre a la partie avant `+` de `version:`, prefixee de `v`).
5. Le workflow `.github/workflows/release.yml` rejoue la CI, build Windows + Android et publie une Release GitHub avec
   `vinland-windows-vX.Y.Z.zip`, `vinland-android-vX.Y.Z.apk`, `SHA256SUMS`
   et `SHA256SUMS.minisig` en ~5-8 min.
6. Verifier : `gh run list -R ThibaultCauche/vinland -L 1` puis
   `gh run watch <run-id> -R ThibaultCauche/vinland --exit-status`, et enfin
   `gh release view vX.Y.Z -R ThibaultCauche/vinland` pour confirmer les quatre assets.

Une fois publiee, l'app la propose toute seule aux utilisateurs (verif au
lancement + au retour au premier plan) : auto-update complet sur Windows
(remplace l'exe et redemarre), telechargement + ouverture de l'installeur
systeme sur Android (l'utilisateur doit juste confirmer l'installation,
Android l'exige). Rien d'autre a faire cote distribution.

## Pieges connus sur ce pipeline (deja corriges, ne pas re-casser)

- **Runner Windows fige sur `windows-2022`** (pas `windows-latest`) dans
  `release.yml` : l'image la plus recente utilise un "Dev Drive" (D:, ReFS)
  qui declenche un bug CMake ("Cannot extract through symlink") sur
  l'archive native de `metadata_god`, plus un hard-error MSVC sur le flag
  `/await` deprecated de `permission_handler_windows`. `windows-2022` evite
  les deux.
- **`lib/config/*.dart`** (credentials.dart, avatar_config.dart,
  download_worker_config.dart, share_inbox_config.dart, lastfm_config.dart :
  seulement des URL et la cle Last.fm ; plus aucune cle des services maison
  ni webhook Discord, l'app s'authentifie aupres d'eux avec le compte
  Navidrome, voir `lib/services/service_auth.dart`)
  sont gitignores (secrets/
  URLs internes au NAS) et n'existent donc pas dans le checkout CI : le
  workflow les regenere a partir de secrets du repo GitHub avant chaque
  build (voir les etapes "Write local config files"). Si un nouveau fichier
  de ce type est ajoute en local, il faut aussi l'ajouter au workflow +
  creer le(s) secret(s) correspondant(s), et l'ajouter a
  `tool/write_stub_config.sh` (utilise par la CI), sinon la CI cassera avec
  des erreurs "getter isn't defined".
- **Secrets deja configures** sur le repo GitHub (Settings > Secrets and
  variables > Actions), pas besoin d'y retoucher sauf rotation :
  `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`,
  `AVATAR_SERVICE_BASE_URL`, `DOWNLOAD_WORKER_BASE_URL`,
  `SHARE_INBOX_BASE_URL`, `MINISIGN_SECRET_KEY`, `LASTFM_API_KEY`.
  Les anciens `DISCORD_FEEDBACK_WEBHOOK_URL`, `AVATAR_SERVICE_API_KEY`,
  `DOWNLOAD_WORKER_API_KEY` et `SHARE_INBOX_API_KEY` ne servent plus et
  peuvent etre supprimes.
- **Signature des releases (minisign)** : `release.yml` signe `SHA256SUMS`
  avec le secret `MINISIGN_SECRET_KEY` et refuse de publier si la signature
  ne se verifie pas avec `kReleasePublicKey`
  (`lib/services/release_signature.dart`). L'app refuse toute mise a jour
  dont l'empreinte n'est pas dans un `SHA256SUMS` signe par cette cle. Ne
  pas changer la paire de cles a la legere : les apps deja installees ne
  connaissent que l'ancienne cle publique et refuseraient toute release
  signee par la nouvelle (il faudrait une release de transition signee par
  l'ancienne cle qui embarque la nouvelle).
- **Actions GitHub epinglees par SHA** (version en commentaire) ; Dependabot
  les met a jour. Ne pas revenir a `@v4`.
- **Cle de signature Android** : `C:\Users\thett\vinland-release-keystore\
  vinland-release.jks` (hors repo, gitignore, alias `vinland`). Ne JAMAIS la
  regenerer : une nouvelle cle casse la compatibilite de signature avec les
  APK deja installes chez les utilisateurs (Android refuse l'update, il
  faudrait desinstaller/reinstaller et perdre les donnees locales pour tout
  le monde).
- Commandes `gh secret set` avec un vrai secret en clair dans la commande
  (ou meme via redirection depuis un fichier contenant le secret) sont
  bloquees par le garde-fou securite de l'environnement -- c'est a
  l'utilisateur de les executer lui-meme dans son propre terminal.
