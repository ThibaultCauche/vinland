import '../models/track.dart';

/// Etat de la synchro des likes avec Navidrome, garde par appareil et par
/// compte (userdata/likes_sync_<compte>.json).
///
/// Deux bugs relevés par l'audit de decembre 2026 :
/// - un like ou un retrait fait sans reseau n'arrivait jamais sur le NAS
///   (une seule tentative d'etoile Navidrome, jamais renvoyee) ;
/// - un titre retire des likes sur un appareil restait like sur les autres
///   pour toujours (la synchro n'ajoutait que des likes, et l'etat local
///   gagnait toujours).
///
/// [pending] garde chaque like/retrait pas encore confirme par le NAS, pour
/// le renvoyer a la synchro suivante. [starredSnapshot] est la liste des
/// titres likes sur le NAS a la synchro precedente : un titre qui en
/// disparait a ete retire ailleurs, et ce retrait est applique ici.
class LikeSyncState {
  LikeSyncState({Map<String, bool>? pending, this.starredSnapshot})
      : pending = pending ?? {};

  /// Id du titre -> like voulu (true) ou retrait voulu (false).
  final Map<String, bool> pending;

  /// Titres likes sur le NAS a la derniere synchro reussie. Null tant
  /// qu'aucune synchro n'a eu lieu avec cette version : on ne retire alors
  /// rien (impossible de savoir ce qui a change).
  Set<String>? starredSnapshot;

  factory LikeSyncState.fromJson(Map<String, dynamic> json) {
    final pending = <String, bool>{};
    final rawPending = json['pending'];
    if (rawPending is Map) {
      rawPending.forEach((k, v) {
        if (v is bool) pending[k.toString()] = v;
      });
    }
    final rawSnapshot = json['starredSnapshot'];
    return LikeSyncState(
      pending: pending,
      starredSnapshot: rawSnapshot is List
          ? rawSnapshot.map((e) => e.toString()).toSet()
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'pending': pending,
        if (starredSnapshot != null)
          'starredSnapshot': starredSnapshot!.toList()..sort(),
      };
}

/// Applique a [tracks] les likes et les retraits faits sur d'autres
/// appareils, d'apres [starred] (titres likes sur le NAS maintenant, avec
/// leur date de like) et [state]. Un titre dont le like/retrait local n'est
/// pas encore arrive sur le NAS ([LikeSyncState.pending]) n'est pas touche :
/// le choix fait ici gagne tant qu'il n'est pas envoye.
///
/// Met a jour [LikeSyncState.starredSnapshot]. Renvoie vrai si un titre a
/// change. A n'appeler qu'avec une liste [starred] reellement recue du NAS
/// (jamais avec une liste vide faute de reseau : tout serait retire).
bool applyServerLikeChanges(
  Iterable<Track> tracks,
  Map<String, DateTime?> starred,
  LikeSyncState state,
) {
  final previous = state.starredSnapshot;
  var changed = false;
  for (final t in tracks) {
    if (state.pending.containsKey(t.id)) continue;
    if (starred.containsKey(t.id)) {
      if (!t.isLiked) {
        t.isLiked = true;
        t.dateAdded = starred[t.id] ?? t.dateAdded;
        changed = true;
      } else if (t.dateAdded == null && starred[t.id] != null) {
        t.dateAdded = starred[t.id];
        changed = true;
      }
    } else if (t.isLiked && previous != null && previous.contains(t.id)) {
      // Like sur le NAS a la derniere synchro, plus maintenant : retire
      // sur un autre appareil.
      t.isLiked = false;
      t.superLiked = false;
      changed = true;
    }
  }
  state.starredSnapshot = starred.keys.toSet();
  return changed;
}
