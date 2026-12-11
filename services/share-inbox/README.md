# share-inbox

Boite de reception des partages cibles : un ami envoie un titre, un album ou
une playlist a un autre ami precis, qui le retrouve dans l'app.

Client dans l'app : `lib/services/share_inbox_service.dart`.

Routes : `POST /shares`, `GET /shares/<user>`, `DELETE /shares/<user>/<id>` (toutes avec la cle `X-Api-Key`).
Variables : `SHARE_INBOX_API_KEY` (obligatoire), `SHARES_DIR` (defaut `./data`), `PORT` (defaut 8086).

Aucune dependance : seulement la bibliotheque standard de Python.
