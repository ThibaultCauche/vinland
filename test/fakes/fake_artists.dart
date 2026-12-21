import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:vinland/controllers/artist_controller.dart';
import 'package:vinland/models/discovered_album.dart';
import 'package:vinland/models/discovered_artist.dart';
import 'package:vinland/models/discovered_track.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/services/profile_mirror.dart';

/// Bibliotheque en memoire pour les artistes suivis.
class FakeArtistLibrary extends ChangeNotifier implements ArtistFollowLibrary {
  FakeArtistLibrary({this.isReady = true, List<Track>? tracks})
      : allTracks = tracks ?? [];

  @override
  bool isReady;

  @override
  String? accountName = 'thibault';

  @override
  List<Track> allTracks;

  final downloaded = <String>[];

  void ready() {
    isReady = true;
    notifyListeners();
  }

  @override
  Future<void> handleTrackDownloaded(String artist, String title) async {
    downloaded.add('$artist - $title');
  }
}

/// Deezer en memoire.
class FakeArtistCatalog implements ArtistCatalog {
  final artists = <String, DiscoveredArtist>{};
  final releases = <int, List<DiscoveredAlbum>>{};
  final tracks = <int, List<DiscoveredTrack>>{};
  int releaseCalls = 0;

  @override
  Future<DiscoveredArtist?> findArtist(String name) async => artists[name];

  @override
  Future<List<DiscoveredAlbum>> artistReleases(int artistId) async {
    releaseCalls++;
    return releases[artistId] ?? [];
  }

  @override
  Future<List<DiscoveredTrack>> releaseTracks(int albumId) async =>
      tracks[albumId] ?? [];
}

/// Stockage en memoire (le vrai ecrit un fichier par compte).
class MemoryArtistFollowStore implements ArtistFollowStore {
  final data = <String, ArtistFollowData>{};

  @override
  Future<ArtistFollowData> load(String account) async =>
      data[account] ?? const ArtistFollowData();

  @override
  Future<void> save(String account, ArtistFollowData value) async =>
      data[account] = value;
}

/// Profil du compte en memoire (le vrai est sur Navidrome).
class MemoryProfileMirror implements ProfileMirror {
  final data = <String, Map<String, dynamic>>{};
  int writes = 0;

  @override
  Future<Map<String, dynamic>?> read(String key) async =>
      data[key] == null ? null : jsonDecode(jsonEncode(data[key]));

  @override
  Future<bool> write(String key, Map<String, dynamic> value) async {
    writes++;
    data[key] = jsonDecode(jsonEncode(value));
    return true;
  }
}
