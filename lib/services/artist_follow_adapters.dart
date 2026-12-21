import 'package:flutter/foundation.dart';

import '../controllers/artist_controller.dart';
import '../models/discovered_album.dart';
import '../models/discovered_artist.dart';
import '../models/discovered_track.dart';
import '../models/track.dart';
import '../providers/app_state.dart';
import 'discovery_service.dart';
import 'matching_service.dart';

/// Branche les artistes suivis sur la vraie bibliotheque (AppState).
class AppStateArtistLibrary implements ArtistFollowLibrary {
  AppStateArtistLibrary(this._state);

  final AppState _state;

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

  @override
  List<Track> get allTracks => _state.allTracks;

  @override
  Future<void> handleTrackDownloaded(String artist, String title) =>
      _state.handleTrackDownloaded(artist, title);
}

/// Deezer (DiscoveryService) pour les artistes suivis.
class DeezerArtistCatalog implements ArtistCatalog {
  DeezerArtistCatalog(this._discovery);

  final DiscoveryService _discovery;

  @override
  Future<DiscoveredArtist?> findArtist(String name) async {
    final results = await _discovery.searchArtists(name, limit: 5);
    for (final a in results) {
      if (MatchingService.artistsMatch(a.name, name)) return a;
    }
    return null;
  }

  @override
  Future<List<DiscoveredAlbum>> artistReleases(int artistId) =>
      _discovery.getArtistAlbums(artistId, limit: 100);

  @override
  Future<List<DiscoveredTrack>> releaseTracks(int albumId) =>
      _discovery.getAlbumTracks(albumId);
}
