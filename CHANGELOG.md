# Journal des modifications

Toutes les évolutions notables de Vinland sont notées ici.

Le format suit [Keep a Changelog](https://keepachangelog.com/fr/1.1.0/) et
le projet suit le [versionnage sémantique](https://semver.org/lang/fr/).
Les versions jusqu'à 1.2.2 ont été reconstituées à partir des messages de
commit.

## [Non publié]

### Ajouté
- Espace admin : Paramètres > « Espace admin » (compte admin). Écoutes par
  jour et par heure, titres et artistes les plus écoutés, activité de chaque
  compte et ce qu'il écoute, demandes de titres avec relance des échecs, état
  des services et du disque.
- Espace admin : envoyer un lien de nouveau mot de passe, supprimer un
  compte, et afficher une annonce en haut de l'accueil de tout le monde.
- Sondages : l'administrateur pose une question depuis l'espace admin, avec
  des réponses au choix (une seule ou plusieurs), une réponse écrite, ou les
  deux. Elle s'affiche en haut de l'accueil de chacun jusqu'à sa réponse, et
  l'onglet « Messages » montre les résultats.
- L'app prévient chaque personne que l'administrateur voit ses écoutes, et
  n'envoie rien avant.
- Inviter quelqu'un : Paramètres > « Inviter quelqu'un » (compte admin) crée
  un lien personnel, valable une fois et 7 jours. La personne choisit son
  nom et son mot de passe, dans l'app ou sur la page du lien, et son compte
  est prêt.
- « Importer ma musique » reprend un compte entier : plusieurs playlists à
  la fois, avec leur nom et leur ordre, en plus des titres likés. Accepte
  les fichiers CSV, JSON et ZIP (export officiel Spotify, Exportify, Google
  Takeout pour YouTube Music) et le lien d'une playlist publique Deezer.
- Les titres d'une playlist importée absents du NAS s'affichent en gris à
  leur place, sur téléphone et PC. Dès qu'ils arrivent sur le NAS, ils la
  reprennent tout seuls.
- La liste des titres manquants suit le compte sur tous ses appareils.
- « Tout télécharger » pour les titres manquants, proposé dès la fin d'un
  import. Le NAS s'en occupe un par un, même app fermée, et signale ceux
  qu'il ne trouve pas.
- Super-likes : appui long sur le cœur (ou menu du titre). Ils restent sur
  le téléphone pour écouter sans réseau, sans télécharger tous les likes,
  sont les mêmes sur tous les appareils et ont leur filtre dans « Titres
  likés ».
- Glisser un titre vers la droite l'ajoute à la file d'attente. Elle sépare
  maintenant « Ta file d'attente » (les titres choisis, joués d'abord et
  gardés quand on lance autre chose) et « Suite automatique ».
- Mot de passe oublié : un admin envoie un lien pour en choisir un nouveau.
  « Changer mon mot de passe » dans les paramètres.
- Publier une version depuis un téléphone : bouton « Run workflow » de
  « Publier une version », dans l'onglet Actions de GitHub.
- NAS : outil de mise à jour automatique des services depuis GitHub, avec
  retour à l'ancienne version si un service ne répond plus
  (`services/nas-updater/`, à installer une fois).

### Corrigé
- Sur téléphone, une playlist s'affiche dans son ordre, plus dans celui de
  la bibliothèque.
- Importer des titres likés garde leur ordre d'origine.
- File d'attente : un titre retiré ou déplacé restait affiché à son ancienne
  place.
- Après un super-like, l'appui suivant sur le cœur ne faisait rien.
- NAS : deux téléchargements en même temps ne mélangent plus leurs fichiers.
- NAS : la mesure du volume à chaque téléchargement, déjà installée sur le
  NAS, manquait dans le code de `main`.
- NAS : l'outil de mise à jour automatique marche aussi dans un dossier
  partagé TrueNAS, où changer les droits des fichiers est interdit.
- NAS : `nas_update.py --adopter jam-relay` reprend le relais des soirées,
  lancé avec `docker run`, pour qu'il se mette à jour comme les autres.

## [2.5.0] - 2026-12-21

Albums complets, artistes suivis, podcasts, volume égalisé, vagues au
rythme, likes fiables entre appareils. Comprend aussi les corrections
prévues pour 2.4.1 (jamais publiée). Notes pour les amis :
[docs/release-notes/v2.5.0.md](docs/release-notes/v2.5.0.md).

### Ajouté
- Album déjà en partie sur le NAS : un bouton « Télécharger N titres
  manquants » récupère d'un coup tout ce qui manque (téléphone et PC).
- Ajouter un album entier à une playlist, depuis la page de l'album (le
  bouton « + ») ou son menu « … », avec la possibilité de créer la
  playlist sur place.
- Page d'un artiste : « Tout télécharger » envoie au NAS tous ses titres
  qui manquent (albums, EP et singles, sans doublon), un par un, même en
  quittant la page ; la file reprend au lancement suivant si l'app est
  fermée en cours de route.
- S'abonner à un artiste : Vinland vérifie ses sorties au lancement puis
  toutes les 6 heures et prévient d'une nouveauté. Option par artiste
  « Télécharger les nouvelles sorties » pour qu'elles arrivent seules sur
  le NAS. Les abonnements suivent le compte : les mêmes sur le PC,
  le téléphone et tout nouvel appareil.
- Podcasts : nouvelle section « Podcasts » dans la bibliothèque
  (téléphone et PC). Recherche dans l'annuaire des podcasts (« La
  dernière » de Radio Nova...) ou ajout par l'adresse du flux RSS pour un
  podcast absent de l'annuaire, abonnement, derniers
  épisodes, écoute en direct ou téléchargement sur l'appareil pour une
  écoute sans réseau, reprise là où on s'était arrêté, téléchargement
  automatique des nouveaux épisodes en option. Abonnements, positions
  d'écoute et épisodes écoutés suivent le compte, d'un appareil à
  l'autre. Le mini-lecteur reste visible sur les pages podcasts.
- Bibliothèque : nouvelle section « Artistes » (téléphone et PC) avec les
  nouvelles sorties, les artistes suivis et tous les artistes du NAS.

### Modifié
- « Volume égalisé » est activé par défaut (par titre) : un titre
  beaucoup plus fort que les autres est baissé au niveau du reste. Il
  s'appuie sur les tags de volume que le NAS écrit maintenant à chaque
  téléchargement. « Non » reste disponible dans Paramètres > Lecture.
- Visuel du lecteur (Android) : les vagues suivent maintenant le tempo du
  morceau. L'app mesure en continu la pulsation des basses et lance une
  vague à chaque temps, à intervalles réguliers, au lieu de chercher
  chaque coup un par un (beaucoup étaient ratés, les vagues tombaient au
  hasard). Il faut 2 à 3 secondes pour trouver le rythme d'un titre ;
  sans pulsation nette (piano, voix seule), seul le halo respire.
- Le code des services du NAS (téléchargements, partages, avatars) est
  maintenant dans le dépôt, sous `services/`, avec ses tests en CI.

### Corrigé
- Un titre tout juste téléchargé apparaît tout de suite dans son album :
  le bouton « télécharger » ne revient plus à la fin, il ne faut plus
  attendre plusieurs minutes ni repasser par l'accueil.
- Page album sur téléphone : le bouton « + » n'ajoutait que le premier
  titre de l'album à la playlist.
- Page album : un titre téléchargé sous le nom de son single (par
  exemple « RHYNO (from GTAVI: The Album) », rangé à part par le NAS)
  est reconnu dans l'album complet. Il n'affiche plus « télécharger » et
  se lit avec le reste de l'album.
- Android : quand le GPS ou une appli de sport parle, la musique baisse
  nettement (environ 4 fois moins fort) le temps de l'annonce, puis
  remonte en douceur. Avant, elle restait presque au même volume et
  couvrait la voix. Après une annonce, le volume égalisé du titre est
  bien gardé (il était remis à fond). Pendant un appel, la musique se met
  en pause et reprend ensuite, comme avant.
- Likes entre appareils : un titre retiré des likes sur le PC est aussi
  retiré sur le téléphone (et inversement) à la synchro suivante.
- Un like ou un retrait fait sans réseau n'est plus perdu : il est
  renvoyé au NAS dès que le réseau revient, même après un redémarrage.
- Une courte coupure réseau pendant un téléchargement ne l'affiche plus
  en échec alors que le NAS le termine.

- « Titres likés » : un titre liké sur un autre appareil (ou tout juste
  téléchargé) n'est plus rangé tout en bas de la liste. Il apparaît en
  haut, à la date de son like ; les titres déjà mal rangés se remettent
  en place à la prochaine ouverture de l'app.
- Bluetooth : brancher un casque ou une voiture de confiance relance
  vraiment la musique. Avant, la notification « Reprise de la lecture »
  s'affichait puis rien ne se passait.
- Plusieurs appareils : choisir un titre sur le téléphone pendant que le
  PC est ouvert mais en pause le joue sur le téléphone, plus sur le PC.
- Plusieurs appareils : « Reprendre ici » garde toute la file d'attente,
  et un titre choisi à distance garde la suite de son album ou de sa
  playlist (avant, il ne restait qu'une musique dans la file).

### Sécurité
- Services du NAS : la suppression automatique des morceaux et le scan
  des tags de toute la bibliothèque ne peuvent plus être lancés à
  distance tant qu'ils ne sont pas activés sur le NAS. La clé de l'app
  étant lisible dans l'APK public, n'importe qui pouvait les déclencher.
- Plus aucune clé des services du NAS ni webhook Discord dans l'app :
  les photos de profil, les partages entre amis, les téléchargements et
  les retours sont authentifiés avec ton compte Navidrome. Chacun ne lit
  que ses propres partages et ne change que sa propre photo ; la
  maintenance de la bibliothèque est réservée aux admins.

## [2.4.0] - 2026-12-09

Partage depuis TikTok, YouTube et SoundCloud, téléchargements sans
fenêtre bloquante. Notes pour les amis :
[docs/release-notes/v2.4.0.md](docs/release-notes/v2.4.0.md).

### Ajouté
- Partage depuis TikTok : dans TikTok, « Partager » puis « Vinland »
  envoie la vidéo sans quitter TikTok. Vinland lit le titre et l'artiste
  du son, like le morceau s'il est déjà dans la bibliothèque, et sinon
  propose de le télécharger (rien n'est téléchargé sans validation). Les
  « sons originaux » se complètent à la main.
- Page « Partagé à Vinland » (Bibliothèque sur téléphone, menu du profil
  sur PC) : les vidéos partagées, leur état, et un bouton pour coller un
  lien TikTok sur PC.
- Sons absents de Deezer : partager une vidéo YouTube ou SoundCloud à
  Vinland (ou coller son lien dans « Corriger la musique ») télécharge le
  son depuis ce lien, après validation du titre et de l'artiste. Demande
  la mise à jour du service de téléchargement sur le NAS.
- Pourcentage de téléchargement sur la ligne du titre (le cercle qui
  tourne reste pour les titres en attente). Il est estimé d'après l'étape
  en cours (recherche, téléchargement, rangement), et le vrai pourcentage
  le remplacera dès que le service du NAS l'enverra.

### Corrigé
- Plus aucune grosse fenêtre de téléchargement qui bloque l'app : la
  recherche, les pages artiste, discographie, album à découvrir et titres
  manquants affichent désormais l'avancement sur la ligne du titre, comme
  les autres pages.
- Les titres likés ou ajoutés depuis un autre appareil apparaissent sans
  relancer l'app : synchro au retour au premier plan, et toutes les
  5 minutes sur PC tant que l'app reste ouverte.
- Menu Périphériques : quand la musique joue sur ton autre appareil (PC ou
  téléphone), il est affiché comme appareil en cours de lecture, « Cet
  appareil » n'est plus coché, et le bouton s'appelle « Écouter sur cet
  appareil » (avant : « Reprendre ici (PC) », trompeur).

## [2.3.0] - 2026-11-02

Écoute hors-ligne complète, sur Android et sur PC. Notes pour les amis :
[docs/release-notes/v2.3.0.md](docs/release-notes/v2.3.0.md).

### Ajouté
- Écoute hors-ligne : quand le NAS ne répond plus (ou avec le nouveau
  « Mode hors-ligne », pour économiser la 4G), seuls les titres
  téléchargés se lancent ; les autres sont grisés et sautés, un bandeau
  le signale et l'app se reconnecte seule dès que le NAS revient.
- Page « Musique téléchargée » (Paramètres, Bibliothèque, menu du profil
  sur PC) : titres téléchargés, place prise, lecture / aléatoire, qualité
  des téléchargements (128, 192 ou 320 kbps) et « Tout supprimer ».
- Un album, une playlist ou les titres likés téléchargés récupèrent tout
  seuls leurs nouveaux titres à chaque synchro.
- Petite flèche verte sur les titres disponibles hors connexion ; sur PC,
  « Supprimer le téléchargement » dans le menu « ... ».

### Corrigé
- Les pochettes sont téléchargées avec les titres : plus de cases vides
  sans réseau (ni dans la notification Android).
- Téléchargements plus rapides (3 à la fois) et plus sûrs : plus de
  fichier à moitié écrit après une coupure, plus de gros fichier gardé
  en mémoire ; sur PC ils vont dans le dossier de l'app plutôt que dans
  « Documents » (les anciens restent lisibles).

## [2.2.0] - 2026-10-14

Visuel animé sur Android, boutons dans la barre des tâches Windows,
écran télé prêt pour la Chromecast. Notes pour les amis :
[docs/release-notes/v2.2.0.md](docs/release-notes/v2.2.0.md).

### Ajouté
- Chromecast : écran télé Vinland à la place du « Default Media Receiver »
  de Google, avec la grille d'hexagones qui pulse, la pochette, le titre
  et les paroles synchronisées. S'active une fois le récepteur enregistré
  chez Google (voir `cast-receiver/README.md`) ; d'ici là, rien ne change.
- Android : visuel animé dans le mini lecteur et le grand lecteur : des
  vagues de lumière douces partent de la pochette sur les vraies basses
  (pas sur une intro au piano), calées sur le son du haut-parleur, et un
  cercle lumineux autour de la pochette s'allume avec la voix. Il prend
  la couleur de la pochette, couvre tout le grand lecteur et se coupe
  dans Paramètres > Lecture.
  Android demande une fois l'accès au son (« micro ») ; sans lui, le
  visuel respire tout seul. Réservé à Android : rien sur Windows, même dans
  une fenêtre étroite.
- Windows : boutons précédent, lecture/pause et suivant dans l'aperçu qui
  s'affiche au survol de l'icône Vinland dans la barre des tâches, comme
  Spotify.

### Modifié
- La couleur d'ambiance suit la couleur principale de la pochette plutôt
  qu'un petit détail coloré, s'affiche dès le lancement de l'app et est
  préparée d'avance pour les morceaux suivants.
- Android : les pochettes des deux morceaux suivants sont chargées
  d'avance, plus de case vide d'une seconde au changement de morceau.
- Les derniers boutons violets (« Arrêter » et « Retour à la soirée » du
  blind test, boutons des fenêtres de confirmation) passent au vert
  Vinland : le vert est maintenant la couleur par défaut de toute l'app.

### Corrigé
- Déplacer le curseur juste après un changement de morceau (pendant son
  chargement) ne fait plus repartir le morceau du début.

## [2.1.1] - 2026-10-14

### Modifié
- Mode Soirée, blind test et bilan musical reprennent le style du reste de
  l'app : fond choisi dans Personnalisation, cartes grises et vert
  Vinland à la place de l'orange et des couleurs vives. Les réponses du
  blind test sont maintenant repérées par une lettre (A, B, C, D).

### Corrigé
- Chromecast : les titres téléchargés sur le téléphone passent maintenant
  sur la Chromecast (lus depuis le serveur). Avant, le blind test, qui
  pioche surtout dans les titres likés, n'arrivait pas à jouer l'extrait
  sur la télé.
- Chromecast : une coupure de connexion (téléphone qui perd le Wi-Fi un
  instant, mise en veille) ne fait plus repartir la musique sur le
  téléphone pendant qu'elle continue sur la télé : l'app reprend la main
  sur la Chromecast toute seule.

## [2.1.0] - 2026-10-14

Paroles synchronisées, playlists intelligentes, bilan musical, blind test,
Android Auto et Chromecast. Notes pour les amis :
[docs/release-notes/v2.1.0.md](docs/release-notes/v2.1.0.md).

### Ajouté
- Paroles synchronisées : bouton « Paroles » dans le lecteur (mobile) et la
  barre de lecture (PC). La ligne en cours est mise en avant et suit la
  musique, un tap sur une ligne y saute. Les paroles viennent de Navidrome
  (tags du fichier ou `.lrc` à côté), sinon de LRCLIB ; à défaut de
  minutage, le texte s'affiche simplement.
- Accueil : rangée « Playlists intelligentes » qui se remplissent toutes
  seules à partir de ta bibliothèque : Ajoutés ce mois-ci, Jamais écoutés,
  Tes classiques, Likés oubliés, À redécouvrir, et une par décennie
  (Années 80, Années 2000...). Elles se mettent à jour d'elles-mêmes ;
  « Ajouter à ma bibliothèque » en fait une vraie playlist.
- Bilan musical (« Ton année en musique ») depuis l'accueil, sur mobile et
  PC : minutes écoutées, artiste n°1, top titres, albums et genres, mois et
  jour records, premier titre de l'année, et « Écouter ton top ». L'app
  tient maintenant un journal des écoutes de l'appareil pour le bilan par
  année ; avant lui, « Depuis toujours » part des compteurs d'écoute.
- Récap de soirée : durée, DJ de la soirée et artiste le plus joué.
- Mode Soirée : blind test (menu de l'hôte > « Blind test »). Un extrait
  d'un titre de la bibliothèque passe sur l'enceinte, les invités
  choisissent parmi 4 réponses colorées sur leur téléphone. Plus on répond
  vite, plus on marque. Classement après chaque manche et podium final,
  aussi sur l'écran d'ambiance. La file de la soirée attend la fin du jeu.
  Demande le relais à jour sur le NAS.
- Android Auto : Vinland apparaît dans la voiture avec tes titres likés,
  tes écoutes de la semaine, un aléatoire, tes playlists et les nouveautés
  du NAS, plus la commande vocale (« Ok Google, mets … sur Vinland »).
- Chromecast : le menu « Périphériques » liste les Chromecast du Wi-Fi.
  Un tap envoie la musique sur la télé ou l'enceinte, au même endroit du
  titre ; la file, les boutons et le volume continuent de se piloter
  depuis l'app (téléphone et PC).

## [2.0.2] - 2026-10-14

### Ajouté
- Accueil : rangée « Humeur » sous « Ton mood » (Triste, Joyeux, Mélancolique,
  Énervé, Motivé, Romantique, Planant), tirée des tags Last.fm et ramenée
  aux titres de ta bibliothèque. Visible une fois la clé Last.fm configurée.

## [2.0.1] - 2026-10-13

Corrections trouvées en testant la 2.0 sur PC et téléphone, plus la radio
d'un titre et les moods.

### Ajouté
- « Lancer la radio » sur un titre (menu du lecteur, des titres likés et des
  titres sur PC) : joue le titre puis une trentaine de titres proches de ta
  bibliothèque.
- Accueil : section « Ton mood » (Chill, Rock, Rap, Électro, Pop, BO &
  classique) qui lance en aléatoire les titres du genre choisi.

### Corrigé
- Lecture : après une coupure (autre appli qui prend le son, réseau), un
  titre mp3 ne repart plus du début pendant que le compteur continue.
- Lecture aléatoire : lancer un titre d'une liste mélange maintenant toute la
  liste, pas seulement les titres placés après lui (la file restait vide en
  lançant le dernier titre).
- Recherche : un titre déjà sur le NAS dont l'artiste principal a un nom
  court (« Gotye/Kimbra », « Muse/… ») n'apparaissait plus comme lisible.
- Téléchargement : l'app attend maintenant toute la durée possible côté NAS.
  Un titre tout juste sorti n'est plus introuvable jusqu'au lendemain.
- Un like fait sur un autre appareil (ex. le PC) apparaît au prochain
  lancement, même pour un titre que l'appareil ne connaissait pas encore.
- Synchro complète (au plus une fois toutes les 6 h) : ta bibliothèque reste
  visible et lisible pendant qu'elle tourne, au lieu de se vider puis se
  remplir petit à petit.
- Mobile : supprimer une playlist demande maintenant confirmation, comme sur
  PC.

## [2.0.0] - 2026-10-13

Version du mode Soirée, et de tout ce qu'il a fallu remettre d'aplomb
avant : sécurité du Jam et des mises à jour, lecture sans blanc, cache
qui ne perd plus rien, code découpé et testé. Notes pour les amis :
[docs/release-notes/v2.0.0.md](docs/release-notes/v2.0.0.md).

### Ajouté
- Mode Soirée, extras : écran d'ambiance pour la télé (grande pochette sur
  un fond à ses couleurs, titre, qui l'a proposé, les 3 suivants, QR code
  pour rejoindre ; plein écran, Échap pour sortir) ; radio automatique
  quand la file est vide (titres similaires de Navidrome, sinon artistes
  proches selon Deezer présents sur le NAS, sinon même artiste, jamais un
  titre déjà passé dans la soirée) ; récap de fin de soirée gardé en
  playlist « Soirée du JJ/MM » avec qui a proposé quoi, à partager avec
  les amis ; pack hors-ligne pour télécharger une playlist à l'avance
  avec sa progression. Le relais dit maintenant qui a proposé le titre en
  cours (`now_playing.by`).
- Mode Soirée dans l'app (menu Jam > « Mode soirée ») : l'hôte lance une
  soirée, affiche un QR code plein écran, voit la file avec qui a proposé
  quoi, lance un titre ou met un veto, retire ou exclut un invité, change le
  code. Les invités scannent le QR (ou tapent le code), choisissent un
  pseudo, cherchent, proposent et votent. La file de la soirée passe
  toute seule sur le lecteur de l'hôte, sa propre file reprend quand elle
  est vide. Réglages : titres max par invité, votes activés ou non.
  Reconnexion automatique après une coupure, et « Revenir à la soirée »
  après un redémarrage. Un invité sans compte peut entrer depuis l'écran
  de connexion.
- Mode Soirée, côté relais : protocole hôte/invités (`docs/soiree-protocole.md`),
  code court + jetons signés, recherche en lecture seule dans Navidrome pour
  les invités sans compte, file équitable (alternance entre invités, votes,
  3 titres en attente max, pas de doublon), veto et bannissement par l'hôte,
  et un client en ligne de commande pour tester (`jam_relay/bin/party_cli.dart`).
- CI GitHub Actions sur chaque PR et chaque push sur `main` : formatage,
  analyse et tests de l'app, analyse et tests du relais Jam, couverture de
  tests en artefact.
- Script `tool/write_stub_config.sh` pour générer des `lib/config/*.dart`
  vides et lancer l'analyse et les tests sans les secrets.
- Premier test du relais Jam (un hôte crée la session, un ami la rejoint).
- Dependabot, modèles de PR et d'issue, ce journal.
- Clé d'API OpenSubsonic optionnelle côté service Navidrome (à la place du
  jeton md5), pour les versions de Navidrome qui la gèrent.
- Plus de blanc entre deux titres : le titre suivant est préchargé sur un
  second lecteur pendant les 20 dernières secondes du titre en cours.
- Fondu enchaîné réglable de 0 à 12 s (Paramètres > Lecture, désactivé par
  défaut), jamais entre deux pistes qui se suivent sur un même album (live,
  mix).
- Volume égalisé (ReplayGain, par titre ou par album) à partir des tags
  renvoyés par Navidrome (Paramètres > Lecture, désactivé par défaut).
- Jam : les appareils restent alignés sans micro-coupures. Horloge commune
  mesurée avec le relais (ping/pong), petits écarts rattrapés en accélérant
  ou ralentissant la lecture de 3 % au plus, seek seulement au-delà d'une
  seconde.
- Jam : réglage « Décalage audio » par appareil (casque ou enceinte
  Bluetooth en retard), réglable pendant l'écoute ; appui long dessus pour
  voir l'écart mesuré avec l'hôte.
- Chaque release publie `SHA256SUMS` et sa signature minisign
  `SHA256SUMS.minisig`.
- Dossier `services/` pour les services du NAS : `docker-compose.yml`
  (ports liés à `127.0.0.1`, volumes nommés), modèle `.env.example`,
  `README.md` (déploiement, routes Tailscale), Dockerfile générique pour les
  services Python.
- Job CI `services` : `ruff`, `pytest` quand un service a des tests, et
  validation du `docker compose`.
- Documentation : architecture, décisions d'architecture (ADR), sécurité,
  confidentialité, liens et badges dans le README.

### Modifié
- Identifiant Android inchangé (`com.example.vinland`) : la 2.0
  s'installe par-dessus la 1.2.2 comme une mise à jour normale, sans
  perdre les données (voir [ADR 0007](docs/adr/0007-garder-identifiant-android.md)).
- La synchro perso ne sonde plus le relais toutes les 20 s pour toujours :
  le délai double à chaque essai (jusqu'à 5 min) et repart à 20 s au retour
  dans l'app.
- Le relais Jam passe de `jam_relay/` à `services/jam-relay/`.
- Une release ne part plus si la CI est rouge sur le commit tagué.
- Interne, sans changement visible : la lecture et la file d'attente
  quittent `AppState` pour `PlayerController` et `domain/queue.dart`
  (testés avec un faux moteur audio), les thèmes pour `ThemeController`
  et la navigation plein écran pour `OverlayNavigator`. `AppState` ne
  dépend plus d'aucun écran.
- Interne : le Jam et la synchro perso quittent `AppState` pour
  `JamController`, qui pilote la lecture à travers une interface et se
  teste à deux appareils avec un faux relais. `MusicService`,
  `NavidromeService`, `JamService` et `DiscoveryService` ne sont plus des
  singletons : ils sont créés une fois dans `main.dart` et injectés.
- Interne : les pages artiste, album, album Deezer, recherche,
  discographie et profil d'ami partagent leur logique entre mobile et
  Windows (`lib/features/`, testée sans NAS ni Deezer) ; les deux versions
  ne gardent que leur mise en page.
- La CI refuse toute remarque de `flutter analyze`, même « info » (91
  remarques historiques corrigées, règles `unawaited_futures`,
  `avoid_print`, `prefer_final_locals` et `always_declare_return_types`
  activées).
- Tout le code Dart est formaté avec `dart format`.
- Le jeton Subsonic n'est plus écrit sur le disque : le cache de
  bibliothèque, les albums, l'historique de recherche et la pochette
  épinglée ne gardent que des ids, et les URL sont reconstruites à la
  demande. Le sel change à chaque démarrage. Les anciens caches sont
  convertis au premier lancement.
- Le cache de bibliothèque quitte `Documents` (souvent synchronisé
  OneDrive) pour le dossier support de l'app.
- Les logs masquent les paramètres secrets des URL (`t=`, `s=`, `p=`,
  `apiKey=`...).
- Un nouveau serveur en `http://` n'est accepté que sur Tailscale ou le
  réseau local ; ailleurs, `https://` est exigé. Android passe par un
  `network_security_config.xml` explicite.
- La synchro de la bibliothèque récupère les titres par pages de 500
  (`search3`) au lieu d'un appel par album : quelques dizaines de requêtes
  au lieu de plus de mille. Si elle est interrompue, la bibliothèque
  précédente est gardée (au lieu d'une bibliothèque tronquée) et la synchro
  est retentée au lancement suivant.
- Les appels au serveur passent par un client Subsonic testé
  (`lib/data/subsonic/`) qui distingue les refus du serveur des coupures
  réseau, et ne réessaie que ces dernières.
- La mise à jour automatique (Windows et Android) vérifie la signature de
  la release et l'empreinte du fichier téléchargé, et refuse avec un
  message clair un fichier modifié ou une release non signée.
- Sur Windows, la mise à jour extrait d'abord dans un dossier temporaire
  puis remplace toute l'installation (plus de fichiers orphelins d'une
  ancienne version) et revient à l'ancienne version si la copie échoue.
- Une vérification de mise à jour par heure au plus, et l'app attend la fin
  du blocage quand GitHub limite les requêtes (soirées derrière une même
  box).
- Les actions GitHub sont épinglées par SHA.

### Sécurité
- Jam : reprendre l'hébergement d'une session existante exige désormais le
  secret d'hôte remis par le relais à la création (protocole v2). Un ami qui
  connaît le code ne peut plus détourner la session ; un transfert d'hôte
  remet un nouveau secret au nouvel hôte.
- Synchro perso : l'identifiant ne se calcule plus à partir du pseudo. Il
  dérive d'un secret aléatoire propre au compte, partagé entre ses appareils
  par une playlist privée.
- Codes de Jam entre amis sur 16 octets aléatoires (au lieu de 6).
- Relais Jam : messages de 256 Ko max, 200 sessions, 50 participants par
  session, 1 000 connexions, ping toutes les 20 s, fermeture des connexions
  qui ne rejoignent rien en 30 s, journal sans contenu.
- Au premier lancement, l'app demande ce que tu partages avec tes amis
  (likes, écoutes récentes, titre en cours). Un nouveau compte ne partage
  plus rien par défaut ; un compte existant retrouve ses réglages
  actuels, à confirmer.

### Corrigé
- Plus de plantage possible si on quitte l'écran pendant une connexion à
  Navidrome, une recherche ou le choix d'un fichier à importer.
- Une app tuée pendant une sauvegarde ou une synchro ne perd plus les
  titres hors ligne, les playlists locales, les épingles ni l'ordre des
  likes : écriture atomique avec copie de secours (`.bak`) rechargée si le
  fichier est abîmé, et données perso dans un fichier à part
  (`userdata_<compte>.json`) que la synchro de bibliothèque ne réécrit
  jamais. L'ancien fichier est découpé tout seul au premier lancement.
- Sur Windows, la page d'un album au titre court (« 99 ») n'affiche plus
  les titres d'un autre album dont le nom le contient (« 99 Nights »).
- Sur Windows, une playlist partagée par un ami s'ouvre même quand aucun
  de ses titres n'est sur votre NAS, comme sur mobile.
- Un like, un renommage ou une suppression de playlist refusé par le
  serveur n'est plus affiché comme réussi (Subsonic répond « 200 » même en
  cas d'erreur).
- Les grosses playlists (plusieurs centaines de titres) se mettent à jour :
  la liste part dans le corps d'une requête POST, plus dans une URL trop
  longue.
- Une coupure réseau ne crée plus de playlist miroir en double (likes,
  écoutes récentes, épingles, « en cours ») ni de titres en double dans une
  playlist.
- Synchro perso : « Reprendre ici » relance bien le titre sur cet appareil
  (il demandait à l'autre appareil de rejouer son propre titre).
- Jam : le changement de titre de l'hôte part tout de suite vers les
  participants au lieu d'attendre le battement suivant.
- Import de playlist : un fichier CSV de plusieurs milliers de titres ne
  donne plus de titres en « Ã© » (un accent coupé entre deux blocs de
  lecture faisait basculer tout le bloc en latin1).
- Import d'un export Spotify en JSON : l'album s'affiche par son nom, plus
  en « {name: ...} ».

### Supprimé
- Variante « compacte » des cartes d'album de la page artiste, qui n'était
  plus utilisée nulle part.

## [1.2.2] - 2026-10-08

### Corrigé
- Le lecteur se figeait après le 2e titre enchaîné (`loadAndPlay` attendait
  la fin du titre et le verrou `_autoContinuing` restait posé). Republication
  de la 1.2.1 après la purge de l'historique.

### Supprimé
- La bande originale d'Arcane embarquée dans les assets, et le code de
  lecture de fichiers audio intégrés à l'app. L'historique du dépôt a été
  purgé (1,1 Go retirés).

### Modifié
- Le vérificateur de mise à jour pointe vers le nouveau nom d'utilisateur
  GitHub.
- Vrai README à la place de celui de `flutter create`.

## [1.2.1] - 2026-10-08

Version retirée : son tag pointait sur l'ancien historique. Voir 1.2.2.

## [1.2.0] - 2026-09-16

### Ajouté
- Refonte du Jam : file d'attente partagée de l'hôte vers les participants,
  écoute à la demande sans hébergement explicite, transfert d'hébergement à
  un ami nommé, contrôle à distance depuis plusieurs appareils.
- Copie de la playlist d'un ami dans sa propre bibliothèque.

### Corrigé
- Présence des amis plus fiable (vrai hors-ligne, état « En cours » si
  l'ami est déjà dans le Jam).
- Réserve de bas de page et barre de défilement de la bibliothèque
  identiques sur tous les écrans.

## [1.1.13] - 2026-09-15

### Ajouté
- « Lire ensuite ».

### Corrigé
- Auto-update Windows : le script de mise à jour était tué en silence
  (`ProcessStartMode.detached`).
- Bouton lecture/pause désynchronisé au premier titre.
- La reprise Bluetooth relançait le titre précédent.

## [1.1.12] - 2026-09-15

### Corrigé
- Fuite de données entre comptes : likes et playlists qui changeaient de
  compte, playlist d'ami invisible.

### Sécurité
- Durcissement de la sécurité et nettoyage du code mort.

## [1.1.11] - 2026-09-14

### Corrigé
- Disparition des contrôles média Android (notification et écran de
  verrouillage).

## [1.1.10] - 2026-09-14

### Corrigé
- L'auto-update Windows échouait en silence.

### Ajouté
- Demande d'exemption d'optimisation de batterie sur Android.

## [1.1.9] - 2026-09-14

### Ajouté
- Partage de titre, d'album et de playlist (vers l'extérieur et via une
  boîte de réception).

### Corrigé
- L'ordre des titres likés se reperdait.

## [1.1.8] - 2026-09-14

### Ajouté
- Import de fichiers locaux vers le NAS.

### Corrigé
- File d'attente sur desktop et auto-updateur.

## [1.1.7] - 2026-09-13

### Ajouté
- Filet de sécurité contre le blocage en fin de titre.

### Corrigé
- La synchro perso bloquait tous les boutons.
- Fond transparent en overlay.

## [1.1.6] - 2026-09-13

### Ajouté
- Logo Vinland et visuel desktop retravaillé.

### Corrigé
- Blocage de la lecture automatique en réseau instable.

## [1.1.5] - 2026-09-13

### Ajouté
- Auto-update Android complet.

### Corrigé
- Détection de mise à jour sur desktop.

## [1.1.4] - 2026-09-13

### Ajouté
- File d'attente gérée par l'app.
- Vue album dédiée sur desktop, rapprochement titres/artistes centralisé.

### Corrigé
- Biais de lecture.

## [1.1.3] - 2026-09-12

Première version publiée par le workflow de release GitHub Actions.

### Ajouté
- Jam (écoute collaborative), avatars, playlists partagées,
  personnalisation.

### Corrigé
- Workflow de release : config locale générée depuis les secrets, runner
  `windows-2022`, build Windows via `cmd`.

## [1.0.0] - 2026-09-10

### Ajouté
- Première version : lecture depuis Navidrome, bibliothèque, page Amis,
  reprise auto Bluetooth, retours via Discord, auto-update Windows.

[Non publié]: https://github.com/ThibaultCauche/vinland/compare/v2.5.0...HEAD
[2.5.0]: https://github.com/ThibaultCauche/vinland/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/ThibaultCauche/vinland/compare/v2.3.0...v2.4.0
[2.3.0]: https://github.com/ThibaultCauche/vinland/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/ThibaultCauche/vinland/compare/v2.1.1...v2.2.0
[2.1.1]: https://github.com/ThibaultCauche/vinland/compare/v2.1.0...v2.1.1
[2.1.0]: https://github.com/ThibaultCauche/vinland/compare/v2.0.2...v2.1.0
[2.0.2]: https://github.com/ThibaultCauche/vinland/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/ThibaultCauche/vinland/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/ThibaultCauche/vinland/compare/v1.2.2...v2.0.0
[1.2.2]: https://github.com/ThibaultCauche/vinland/compare/v1.2.0...v1.2.2
[1.2.1]: https://github.com/ThibaultCauche/vinland/releases/tag/v1.2.1
[1.2.0]: https://github.com/ThibaultCauche/vinland/compare/v1.1.13...v1.2.0
[1.1.13]: https://github.com/ThibaultCauche/vinland/compare/v1.1.12...v1.1.13
[1.1.12]: https://github.com/ThibaultCauche/vinland/compare/v1.1.11...v1.1.12
[1.1.11]: https://github.com/ThibaultCauche/vinland/compare/v1.1.10...v1.1.11
[1.1.10]: https://github.com/ThibaultCauche/vinland/compare/v1.1.9...v1.1.10
[1.1.9]: https://github.com/ThibaultCauche/vinland/compare/v1.1.8...v1.1.9
[1.1.8]: https://github.com/ThibaultCauche/vinland/compare/v1.1.7...v1.1.8
[1.1.7]: https://github.com/ThibaultCauche/vinland/compare/v1.1.6...v1.1.7
[1.1.6]: https://github.com/ThibaultCauche/vinland/compare/v1.1.5...v1.1.6
[1.1.5]: https://github.com/ThibaultCauche/vinland/compare/v1.1.4...v1.1.5
[1.1.4]: https://github.com/ThibaultCauche/vinland/compare/v1.1.3...v1.1.4
[1.1.3]: https://github.com/ThibaultCauche/vinland/compare/v1.0.0...v1.1.3
[1.0.0]: https://github.com/ThibaultCauche/vinland/releases/tag/v1.0.0
