import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'navidrome_service.dart';

/// Marqueur (champ "comment") des playlists privees qui transportent une
/// partie du profil (artistes suivis, podcasts...) d'un appareil a l'autre.
/// La cle de la partie suit ce prefixe, puis ':' et le JSON.
const profileMirrorTagPrefix = 'vinland:profile:';

/// Une partie du profil gardee sur le compte Navidrome, pour retrouver
/// exactement le meme profil sur le PC, le telephone ou un nouvel appareil
/// (meme mecanisme que les epingles de l'accueil : une playlist privee vide
/// dont le commentaire contient les donnees).
abstract class ProfileMirror {
  /// Donnees enregistrees sur le serveur. null : rien encore, ou serveur
  /// injoignable (dans les deux cas on garde ce qu'on a sur l'appareil).
  Future<Map<String, dynamic>?> read(String key);

  /// Enregistre les donnees sur le serveur (remplace les precedentes).
  Future<bool> write(String key, Map<String, dynamic> data);
}

/// Lit le JSON de la partie [key] parmi les playlists du compte [username].
/// S'il y en a plusieurs (deux appareils qui l'ont creee en meme temps), la
/// plus petite par id gagne, comme pour le secret de synchro perso.
@visibleForTesting
(String, Map<String, dynamic>)? findProfileMirror(
    List<Map<String, dynamic>> playlists, String? username, String key) {
  final prefix = '$profileMirrorTagPrefix$key:';
  final candidates = playlists
      .where((pl) =>
          pl['owner'] == username &&
          (pl['comment'] as String? ?? '').startsWith(prefix))
      .toList()
    ..sort((a, b) => (a['id'] as String).compareTo(b['id'] as String));
  for (final pl in candidates) {
    try {
      final json =
          jsonDecode((pl['comment'] as String).substring(prefix.length));
      if (json is Map<String, dynamic>) return (pl['id'] as String, json);
    } catch (e) {
      debugPrint('[Profil] $key illisible: $e');
    }
  }
  return null;
}

/// Sur le serveur Navidrome du compte connecte.
class NavidromeProfileMirror implements ProfileMirror {
  NavidromeProfileMirror(this._navidrome, {required this.labels});

  final NavidromeService _navidrome;

  /// Nom de la playlist technique par cle (ex. 'artists' -> 'Vinland:
  /// artistes suivis'), visible seulement dans les autres clients Subsonic.
  final Map<String, String> labels;

  final Map<String, String> _ids = {};

  @override
  Future<Map<String, dynamic>?> read(String key) async {
    if (!_navidrome.isConnected) return null;
    final playlists = await _navidrome.fetchPlaylistsOrNull();
    if (playlists == null) return null;
    final found = findProfileMirror(playlists, _navidrome.username, key);
    if (found == null) return null;
    _ids[key] = found.$1;
    return found.$2;
  }

  @override
  Future<bool> write(String key, Map<String, dynamic> data) async {
    if (!_navidrome.isConnected) return false;
    final comment = '$profileMirrorTagPrefix$key:${jsonEncode(data)}';
    var id = _ids[key];
    if (id == null) {
      // Liste illisible (coupure) : surtout ne pas creer de doublon.
      final playlists = await _navidrome.fetchPlaylistsOrNull();
      if (playlists == null) return false;
      id = findProfileMirror(playlists, _navidrome.username, key)?.$1;
      if (id == null) {
        id = await _navidrome.createServerPlaylist(
            labels[key] ?? 'Vinland: profil',
            comment: comment,
            public: false);
        if (id == null) return false;
        _ids[key] = id;
        return true;
      }
      _ids[key] = id;
    }
    final ok = await _navidrome.setPlaylistMeta(id, comment: comment);
    // Playlist supprimee depuis un autre client : on la recreera.
    if (!ok) _ids.remove(key);
    return ok;
  }
}

/// Publie une partie du profil sur le serveur au plus une fois toutes les
/// [delay] (une position d'ecoute change toutes les 15 s, inutile d'ecrire
/// a chaque fois).
class DebouncedProfileWriter {
  DebouncedProfileWriter(this._mirror, this.key,
      {this.delay = const Duration(seconds: 3)});

  final ProfileMirror _mirror;
  final String key;
  final Duration delay;
  Timer? _timer;
  Map<String, dynamic> Function()? _pending;

  void schedule(Map<String, dynamic> Function() snapshot) {
    _pending = snapshot;
    _timer ??= Timer(delay, flush);
  }

  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    final pending = _pending;
    _pending = null;
    if (pending == null) return;
    try {
      await _mirror.write(key, pending());
    } catch (e) {
      debugPrint('[Profil] envoi $key impossible: $e');
    }
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}
