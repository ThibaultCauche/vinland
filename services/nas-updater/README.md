# nas-updater

Met à jour tout seul les services Vinland du NAS quand leur code change sur
`main`. C'est le NAS qui vient chercher le code sur GitHub : rien n'est ouvert
vers Internet, et les mots de passe restent sur le NAS.

## Ce qu'il fait

Toutes les 15 minutes, il compare le code de chaque service avec GitHub.
S'il a changé :

- il attend que les tests GitHub soient verts ;
- il attend la fin des téléchargements en cours (`download-worker`) et ne
  touche au relais des soirées (`jam-relay`) qu'entre 5 h et 8 h ;
- il sauvegarde les anciens fichiers, installe les nouveaux et vérifie que le
  service répond ;
- sinon, il remet l'ancienne version et n'essaie plus celle-là. Il réessaiera
  à la prochaine modification du service.

Il ne touche jamais à `docker-compose.yml` ni à `.env`. Une nouvelle version
qui a besoin d'un nouveau réglage demande donc toujours une intervention sur
le NAS. Il ne se met pas non plus à jour lui-même : refaire l'étape 1.

Un fichier de service modifié à la main sur le NAS est remplacé par celui de
`main` (l'ancien reste dans les sauvegardes).

## Installer (une seule fois)

Dans l'interface web de TrueNAS, pas dans PowerShell. Remplacer `/mnt/POOL` par
un dossier du NAS qui survit aux mises à jour de TrueNAS.

1. **System > Shell**, coller :

   ```bash
   mkdir -p /mnt/POOL/vinland-maj
   cd /mnt/POOL/vinland-maj
   curl -fsSLO https://raw.githubusercontent.com/ThibaultCauche/vinland/main/services/nas-updater/nas_update.py
   sudo python3 nas_update.py
   ```

   Cette commande montre l'état des quatre services **sans rien changer**.
   Chaque ligne doit dire `a jour, repond`, `pret a installer` ou `attend
   entre 5 h et 8 h`. S'il y a `ECHEC` ou `NE REPOND PAS`, s'arrêter là.

   Si `jam-relay` répond « n'a pas été lancé avec docker compose », lancer une
   seule fois (coupe le relais quelques secondes, à éviter pendant une soirée) :

   ```bash
   sudo python3 nas_update.py --adopter jam-relay
   ```

   Le relais repart avec les mêmes réglages, dans `vinland-maj/jam-relay/`.
   S'il ne répond pas, l'ancien conteneur est relancé.

2. **System > Advanced Settings > Cron Jobs > Add** :

   | Champ | Valeur |
   |---|---|
   | Description | Mise à jour Vinland |
   | Command | `python3 /mnt/POOL/vinland-maj/nas_update.py --apply` |
   | Run As User | `root` |
   | Schedule | Custom, `*/15 * * * *` |
   | Hide Standard Output | décoché |

   TrueNAS envoie alors un e-mail à chaque mise à jour ou échec, si l'envoi
   d'e-mails y est configuré.

## Arrêter ou revenir en arrière

- **Arrêter** : décocher « Enabled » sur la tâche cron.
- **Revenir à une version précédente** : annuler la PR sur GitHub (bouton
  « Revert »), puis fusionner ; le NAS suivra. Les cinq dernières sauvegardes
  de chaque service sont dans `vinland-maj/donnees/sauvegardes/`.
