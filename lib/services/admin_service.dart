import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/avatar_config.dart';
import '../config/download_worker_config.dart';
import '../config/share_inbox_config.dart';
import 'party/party_link.dart';
import 'service_auth.dart';

/// Refus ou panne, avec un message a montrer tel quel.
class AdminException implements Exception {
  const AdminException(this.message);
  final String message;

  @override
  String toString() => message;
}

int _int(Object? v) => v is num ? v.round() : 0;

DateTime? _isoDate(Object? v) =>
    v is String ? DateTime.tryParse(v)?.toLocal() : null;

DateTime? _epochDate(Object? v) =>
    v is num ? DateTime.fromMillisecondsSinceEpoch((v * 1000).round()) : null;

List<Map<String, dynamic>> _maps(Object? v) => [
      for (final e in v as List? ?? const [])
        Map<String, dynamic>.from(e as Map),
    ];

/// Totaux d'une periode, tous comptes confondus.
class AdminTotals {
  AdminTotals.fromJson(Map<String, dynamic> json)
      : plays = _int(json['plays']),
        listened = Duration(seconds: _int(json['seconds'])),
        downloads = _int(json['downloads']),
        listeners = _int(json['listeners']);

  final int plays;
  final Duration listened;
  final int downloads;

  /// Comptes qui ont ecoute au moins un titre.
  final int listeners;
}

typedef AdminDay = ({DateTime day, int plays, int listeners});
typedef AdminRank = ({String name, String? subtitle, int plays});

List<AdminDay> _days(Map<String, dynamic> json) => [
      for (final d in _maps(json['per_day']))
        (
          day: DateTime.parse(d['day'] as String),
          plays: _int(d['plays']),
          listeners: _int(d['listeners']),
        ),
    ];

List<AdminRank> _topTracks(Map<String, dynamic> json) => [
      for (final t in _maps(json['top_tracks']))
        (
          name: '${t['title']}',
          subtitle: '${t['artist'] ?? ''}',
          plays: _int(t['plays']),
        ),
    ];

List<AdminRank> _topArtists(Map<String, dynamic> json) => [
      for (final a in _maps(json['top_artists']))
        (name: '${a['name']}', subtitle: null, plays: _int(a['plays'])),
    ];

/// Ce qu'un compte a ecoute sur une periode.
class AdminUserActivity {
  AdminUserActivity.fromJson(Map<String, dynamic> json)
      : plays = _int(json['plays']),
        listened = Duration(seconds: _int(json['seconds'])),
        downloads = _int(json['downloads']),
        perDay = _days(json),
        topTracks = _topTracks(json),
        topArtists = _topArtists(json);

  final int plays;
  final Duration listened;
  final int downloads;
  final List<AdminDay> perDay;
  final List<AdminRank> topTracks;
  final List<AdminRank> topArtists;
}

class AdminOverview {
  AdminOverview.fromJson(Map<String, dynamic> json)
      : since = _isoDate(json['since']),
        totals = AdminTotals.fromJson(
            Map<String, dynamic>.from(json['totals'] as Map)),
        previous = json['previous'] is Map
            ? AdminTotals.fromJson(
                Map<String, dynamic>.from(json['previous'] as Map))
            : null,
        perDay = _days(json),
        perHour = [for (final n in json['per_hour'] as List) _int(n)],
        topTracks = _topTracks(json),
        topArtists = _topArtists(json);

  /// Premier jour mesure, null si aucune ecoute n'est encore arrivee.
  final DateTime? since;
  final AdminTotals totals;

  /// Null tant que la periode precedente n'est pas entierement mesuree.
  final AdminTotals? previous;
  final List<AdminDay> perDay;

  /// 24 valeurs, de minuit a 23 h.
  final List<int> perHour;
  final List<AdminRank> topTracks;
  final List<AdminRank> topArtists;
}

class AdminUser {
  AdminUser.fromJson(Map<String, dynamic> json)
      : id = '${json['id']}',
        username = '${json['username']}',
        isAdmin = json['is_admin'] == true,
        createdAt = _isoDate(json['created_at']),
        lastAccessAt = _isoDate(json['last_access_at']),
        plays = _int(json['plays']),
        listened = Duration(seconds: _int(json['seconds'])),
        downloads = _int(json['downloads']);

  final String id;
  final String username;
  final bool isAdmin;
  final DateTime? createdAt;
  final DateTime? lastAccessAt;
  final int plays;
  final Duration listened;
  final int downloads;
}

class AdminDownload {
  AdminDownload.fromJson(Map<String, dynamic> json)
      : artist = '${json['artist']}',
        title = '${json['title']}',
        album = json['album'] as String?,
        url = json['url'] as String?,
        status = '${json['status']}',
        error = json['error'] as String?,
        finishedAt = _epochDate(json['finished_at']);

  final String artist;
  final String title;
  final String? album;
  final String? url;
  final String status;
  final String? error;
  final DateTime? finishedAt;

  bool get failed => status == 'failed';
}

typedef AdminDownloads = ({
  List<AdminDownload> active,
  List<AdminDownload> recent,

  /// Titres des telechargements en serie pas encore commences.
  int waiting,

  /// Pourquoi ces series n'avancent pas (voir batches.py), null sinon.
  String? paused,
});

typedef AdminLibrary = ({int songs, int albums, int artists, int bytes});

class AdminServerState {
  AdminServerState.fromJson(Map<String, dynamic> json)
      : diskTotal = _int((json['disk'] as Map)['total']),
        diskFree = _int((json['disk'] as Map)['free']),
        library = switch (json['library']) {
          final Map lib => (
              songs: _int(lib['songs']),
              albums: _int(lib['albums']),
              artists: _int(lib['artists']),
              bytes: _int(lib['bytes']),
            ),
          _ => null,
        },
        scanning = (json['scan'] as Map?)?['running'] == true,
        lastScan = _isoDate((json['scan'] as Map?)?['last']),
        // « 0.66.0 (759695ae) » : seul le numero parle a un humain.
        navidromeVersion =
            (json['navidrome_version'] as String?)?.split(' ').first,
        error = json['error'] as String?;

  final int diskTotal;
  final int diskFree;
  final AdminLibrary? library;
  final bool scanning;
  final DateTime? lastScan;
  final String? navidromeVersion;

  /// Pourquoi le NAS n'arrive pas a interroger Navidrome, null si tout va.
  final String? error;
}

class Announcement {
  const Announcement({required this.id, required this.text});
  final String id;
  final String text;

  static Announcement? fromJson(Object? json) => json is Map
      ? Announcement(id: '${json['id']}', text: '${json['text']}')
      : null;
}

/// Question posee a tout le monde. Sans [options], la reponse est ecrite.
class Poll {
  Poll.fromJson(Map<String, dynamic> json)
      : id = '${json['id']}',
        question = '${json['question']}',
        options = [for (final o in json['options'] as List) '$o'],
        multiple = json['multiple'] == true,
        allowText = json['allow_text'] == true;

  final String id;
  final String question;
  final List<String> options;

  /// Plusieurs reponses peuvent etre cochees.
  final bool multiple;

  /// Une reponse ecrite est possible, seule ou en plus des choix.
  final bool allowText;
}

/// Reponse d'un compte ; [choices] sont des positions dans [Poll.options].
typedef PollAnswer = ({String username, List<int> choices, String text});

/// Sondage vu par l'admin, avec les reponses de chacun.
class PollResults extends Poll {
  PollResults.fromJson(super.json)
      : createdAt = _epochDate(json['created_at']),
        closed = json['closed'] == true,
        answers = [
          for (final a in _maps(json['answers']))
            (
              username: '${a['username']}',
              choices: [for (final c in a['choices'] as List) _int(c)],
              text: '${a['text']}',
            ),
        ],
        super.fromJson();

  final DateTime? createdAt;
  final bool closed;
  final List<PollAnswer> answers;
}

typedef ServiceHealth = ({String name, bool up});

/// Espace admin (voir services/download-worker/admin.py et stats.py). Le
/// serveur verifie le compte a chaque appel : cacher l'ecran aux autres
/// n'est qu'un confort.
class AdminService {
  AdminService({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? kDownloadWorkerServiceBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  static const _timeout = Duration(seconds: 25);

  bool get isConfigured => _baseUrl.isNotEmpty;

  Future<Map<String, dynamic>> _call(String method, String path,
      {Map<String, dynamic>? body}) async {
    if (!isConfigured) {
      throw const AdminException(
          "Cette version de l'app ne connaît pas l'adresse du serveur.");
    }
    final request = http.Request(method, Uri.parse('$_baseUrl$path'));
    request.headers.addAll(ServiceAuth.headers());
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
              await _client.send(request).timeout(_timeout))
          .timeout(_timeout);
    } catch (e) {
      debugPrint('Admin: ${e.runtimeType}');
      throw const AdminException(
          'Le serveur ne répond pas. Réessaie dans un instant.');
    }
    Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (response.statusCode == 200 && data is Map<String, dynamic>) return data;
    throw AdminException(_messageFor(
        response.statusCode, data is Map ? data['code']?.toString() : null));
  }

  static String _messageFor(int status, String? code) => switch (code) {
        'not_configured' ||
        'not_admin' =>
          "Le compte Navidrome utilisé par le NAS n'est pas administrateur.",
        'navidrome_unreachable' ||
        'navidrome_refused' =>
          "Navidrome n'a pas répondu au NAS. Réessaie dans un instant.",
        'unknown_user' => "Ce compte n'existe plus.",
        'is_admin' => 'Un compte administrateur ne se modifie pas ici.',
        'bad_announcement' => 'Écris un message de 500 caractères maximum.',
        'bad_poll' => 'Ce sondage est incomplet ou trop long.',
        'bad_answer' => "Cette réponse n'a pas été acceptée.",
        'already_answered' => 'Tu as déjà répondu à ce sondage.',
        'poll_closed' || 'unknown_poll' => 'Ce sondage est terminé.',
        'scan_failed' => "Navidrome n'a pas pu lancer l'analyse.",
        _ => switch (status) {
            401 || 403 => 'Réservé aux administrateurs du serveur.',
            404 => "Le NAS n'a pas encore la mise à jour de l'espace admin.",
            _ => "Le serveur n'a pas pu répondre (erreur $status).",
          },
      };

  Future<AdminOverview> overview(int days) async =>
      AdminOverview.fromJson(await _call('GET', '/admin/overview?days=$days'));

  Future<List<AdminUser>> users(int days) async => [
        for (final u
            in _maps((await _call('GET', '/admin/users?days=$days'))['users']))
          AdminUser.fromJson(u),
      ];

  Future<AdminUserActivity> userActivity(String userId, int days) async =>
      AdminUserActivity.fromJson(
          await _call('GET', '/admin/users/$userId/activity?days=$days'));

  Future<void> deleteUser(String userId) =>
      _call('DELETE', '/admin/users/$userId');

  Future<AdminDownloads> downloads() async {
    final data = await _call('GET', '/admin/downloads');
    return (
      active: [
        for (final d in _maps(data['active'])) AdminDownload.fromJson(d)
      ],
      waiting: _int((data['batches'] as Map?)?['waiting']),
      paused: (data['batches'] as Map?)?['paused'] as String?,
      recent: [
        for (final d in _maps(data['recent'])) AdminDownload.fromJson(d)
      ],
    );
  }

  Future<AdminServerState> server() async =>
      AdminServerState.fromJson(await _call('GET', '/admin/server'));

  Future<void> startScan() => _call('POST', '/admin/scan');

  Future<Announcement?> publishAnnouncement(String text) async =>
      Announcement.fromJson((await _call('POST', '/admin/announcement',
          body: {'text': text}))['announcement']);

  Future<void> removeAnnouncement() => _call('DELETE', '/admin/announcement');

  /// Annonce en cours. Ouvert a tous les comptes.
  Future<Announcement?> announcement() async => Announcement.fromJson(
      (await _call('GET', '/announcement'))['announcement']);

  Future<List<PollResults>> pollResults() async => [
        for (final p in _maps((await _call('GET', '/admin/polls'))['polls']))
          PollResults.fromJson(p),
      ];

  Future<void> createPoll({
    required String question,
    List<String> options = const [],
    bool multiple = false,
    bool allowText = false,
  }) =>
      _call('POST', '/admin/polls', body: {
        'question': question,
        'options': options,
        'multiple': multiple,
        'allow_text': allowText,
      });

  Future<void> closePoll(String id) => _call('POST', '/admin/polls/$id/close');

  Future<void> deletePoll(String id) => _call('DELETE', '/admin/polls/$id');

  /// Sondages en cours auxquels ce compte n'a pas repondu. Ouvert a tous.
  Future<List<Poll>> pendingPolls() async => [
        for (final p in _maps((await _call('GET', '/polls'))['polls']))
          Poll.fromJson(p),
      ];

  Future<void> answerPoll(String id,
          {List<int> choices = const [], String text = ''}) =>
      _call('POST', '/polls/$id/answer',
          body: {'choices': choices, 'text': text});

  /// Joint chaque service par la meme adresse que l'app : une panne du
  /// tunnel se voit donc aussi. Quand un service est arrete, le tunnel
  /// repond a sa place par une erreur 502.
  Future<List<ServiceHealth>> health(String? serverUrl) async {
    final relay = relayUrlFromServer(serverUrl)?.replaceFirst('ws', 'http');
    return Future.wait([
      if (serverUrl != null) _ping('Navidrome', '$serverUrl/ping'),
      if (isConfigured) _ping('Téléchargements', '$_baseUrl/healthz'),
      if (kShareInboxBaseUrl.isNotEmpty)
        _ping('Partages', '$kShareInboxBaseUrl/healthz'),
      if (kAvatarServiceBaseUrl.isNotEmpty)
        _ping('Photos de profil', '$kAvatarServiceBaseUrl/healthz'),
      if (relay != null) _ping('Jam et soirées', relay),
    ]);
  }

  Future<ServiceHealth> _ping(String name, String url) async {
    try {
      final response =
          await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 8));
      return (name: name, up: response.statusCode < 500);
    } catch (_) {
      return (name: name, up: false);
    }
  }
}
