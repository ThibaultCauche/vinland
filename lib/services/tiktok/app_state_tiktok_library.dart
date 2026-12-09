import 'package:flutter/foundation.dart';

import '../../controllers/tiktok_share_controller.dart';
import '../../domain/tiktok_share.dart';
import '../../models/track.dart';
import '../../providers/app_state.dart';
import '../discovery_service.dart';
import '../matching_service.dart';
import '../music_service.dart';

/// Branche le partage TikTok sur la vraie bibliotheque (AppState).
class AppStateTikTokLibrary implements TikTokLibrary {
  AppStateTikTokLibrary(this._state, this._music);

  final AppState _state;
  final MusicService _music;

  @override
  void addListener(VoidCallback listener) => _state.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _state.removeListener(listener);

  @override
  bool get isReady =>
      _state.isLoggedIn &&
      !_state.isInitializing &&
      _state.isNavidromeConnected;

  @override
  String? get accountName => _state.isLoggedIn ? _state.userName : null;

  Track? _local(String artist, String title) => _state.allTracks
      .where((t) =>
          MatchingService.titlesMatch(t.title, title) &&
          MatchingService.artistsMatch(t.artist, artist))
      .firstOrNull;

  @override
  Future<String?> findTrack(String artist, String title) async {
    final local = _local(artist, title);
    if (local != null) return local.id;
    // Pas encore dans la copie locale (synchro pas finie, ajout recent) :
    // on demande au serveur.
    if (await _music.findAndAdoptTrack(artist, title)) {
      return _local(artist, title)?.id;
    }
    return null;
  }

  @override
  Future<void> ensureLiked(String trackId) async {
    final track = _state.allTracks.where((t) => t.id == trackId).firstOrNull;
    if (track == null || track.isLiked) return;
    await _state.toggleLike(trackId);
  }

  @override
  Future<String?> adoptDownloadedTrack(String artist, String title) async {
    await _state.handleTrackDownloaded(artist, title);
    return _local(artist, title)?.id;
  }
}

/// Premiere proposition Deezer pour un son TikTok : de preference un
/// resultat dont le titre et l'artiste correspondent vraiment.
Future<TikTokCandidate?> deezerCandidate(
    DiscoveryService discovery, String artist, String title) async {
  try {
    final results = await discovery.searchTracks('$artist $title', limit: 10);
    if (results.isEmpty) return null;
    final best = results
            .where((t) =>
                MatchingService.titlesMatch(t.title, title) &&
                MatchingService.artistsMatch(t.artistName, artist))
            .firstOrNull ??
        results
            .where((t) => MatchingService.titlesMatch(t.title, title))
            .firstOrNull;
    if (best == null) return null;
    return TikTokCandidate(
      title: best.title,
      artist: best.artistName,
      album: best.albumName == 'Inconnu' ? null : best.albumName,
      coverUrl: best.coverUrl,
    );
  } catch (e) {
    debugPrint('[TikTok] recherche Deezer en echec: $e');
    return null;
  }
}
