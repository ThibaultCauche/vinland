import 'package:flutter/foundation.dart';

import '../controllers/podcast_controller.dart';
import '../models/track.dart';
import '../providers/app_state.dart';

/// Branche les podcasts sur le vrai lecteur (AppState).
class AppStatePodcastPlayback implements PodcastPlayback {
  AppStatePodcastPlayback(this._state);

  final AppState _state;

  @override
  void addListener(VoidCallback listener) => _state.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _state.removeListener(listener);

  @override
  String? get accountName => _state.isLoggedIn ? _state.userName : null;

  @override
  Track? get currentTrack => _state.currentTrack;

  @override
  bool get isPlaying => _state.isPlaying;

  @override
  Duration get position => _state.position;

  @override
  Future<void> play(Track track, List<Track> queue) =>
      _state.playTrack(track, trackList: queue);

  @override
  void seek(Duration position) => _state.seek(position);
}
