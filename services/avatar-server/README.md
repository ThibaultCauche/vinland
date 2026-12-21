# avatar-server

Photos de profil : Navidrome n'en gere pas, ce service stocke un fichier
image par utilisateur et le sert a l'app.

Client dans l'app : `lib/services/avatar_service.dart`.

Routes : `GET /<user>` (public), `PUT` et `DELETE /<user>` (cle `X-Api-Key`).
Variables : `AVATAR_API_KEY` (obligatoire), `AVATAR_DIR` (defaut `./data`), `PORT` (defaut 8085).

Aucune dependance : seulement la bibliotheque standard de Python.
