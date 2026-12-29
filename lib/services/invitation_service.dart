import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/download_worker_config.dart';
import 'service_auth.dart';

/// Code d'invitation lu dans ce que la personne a colle : le lien web recu
/// (`https://.../invite/<code>`), le lien de l'app
/// (`vinland://invitation?code=<code>`), ou le code seul. Le message entier
/// convient aussi. Null si rien n'y ressemble.
String? parseInvitationCode(String text) {
  const code = r'([A-Za-z0-9_-]{16,64})';
  final link = RegExp('(?:/invite/|vinland://invitation/?\\?code=)$code')
      .firstMatch(text);
  if (link != null) return link.group(1);
  return RegExp('^$code\$').firstMatch(text.trim())?.group(1);
}

/// Refus ou panne, avec un message a montrer tel quel.
class InvitationException implements Exception {
  const InvitationException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Invitation en attente, vue par l'admin.
class PendingInvitation {
  const PendingInvitation({
    required this.id,
    required this.label,
    required this.expiresAt,
  });

  final String id;
  final String label;
  final DateTime expiresAt;

  factory PendingInvitation.fromJson(Map<String, dynamic> json) =>
      PendingInvitation(
        id: json['id'].toString(),
        label: (json['label'] ?? '').toString(),
        expiresAt: _date(json['expires_at']),
      );
}

/// Compte tout juste cree : ce qu'il faut pour s'y connecter.
typedef CreatedAccount = ({String serverUrl, String username});

DateTime _date(Object? seconds) => DateTime.fromMillisecondsSinceEpoch(
    ((seconds as num? ?? 0) * 1000).round());

/// Client des invitations (voir services/download-worker/invitations.py).
class InvitationService {
  InvitationService({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? kDownloadWorkerServiceBaseUrl;

  final http.Client _client;
  final String _baseUrl;

  static const _timeout = Duration(seconds: 25);

  bool get isConfigured => _baseUrl.isNotEmpty;

  String linkFor(String code) => '$_baseUrl/invite/$code';

  Future<Map<String, dynamic>> _call(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool authenticated = false,
  }) async {
    if (!isConfigured) {
      throw const InvitationException(
          "Cette version de l'app ne connaît pas l'adresse du serveur.");
    }
    final request = http.Request(method, Uri.parse('$_baseUrl$path'));
    if (authenticated) request.headers.addAll(ServiceAuth.headers());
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
      debugPrint('Invitation: ${e.runtimeType}');
      throw const InvitationException(
          'Le serveur ne répond pas. Réessaie dans un instant.');
    }
    Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      data = null;
    }
    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        data is Map<String, dynamic>) {
      return data;
    }
    throw InvitationException(_messageFor(
        response.statusCode, data is Map ? data['code']?.toString() : null));
  }

  static String _messageFor(int status, String? code) => switch (code) {
        'unknown_invitation' =>
          "Ce lien a déjà servi ou n'est plus valable. Demande un nouveau "
              'lien.',
        'username_taken' => 'Ce nom est déjà pris, choisis-en un autre.',
        'bad_username' =>
          'Nom : 3 à 32 caractères, lettres sans accent, chiffres, point ou '
              'tiret.',
        'bad_password' => 'Mot de passe trop court : 8 caractères minimum.',
        'too_many' =>
          "Trop d'invitations en attente : annules-en une pour continuer.",
        'bad_server_url' =>
          "L'adresse de ton serveur ne peut pas être partagée.",
        'not_admin' ||
        'not_configured' =>
          'Le serveur ne peut pas créer de compte : son compte Navidrome '
              "n'est pas administrateur.",
        _ => switch (status) {
            401 || 403 => 'Réservé aux administrateurs du serveur.',
            // Le NAS n'a pas encore la version qui connait les invitations.
            404 => "Le serveur n'accepte pas encore les invitations.",
            _ => "Le serveur n'a pas pu répondre (erreur $status).",
          },
      };

  // --- Admin ---------------------------------------------------------------

  /// Cree une invitation et renvoie le lien a envoyer (impossible a
  /// retrouver ensuite : le serveur n'en garde que l'empreinte).
  Future<String> create({required String serverUrl, String label = ''}) async {
    final data = await _call('POST', '/invitations',
        authenticated: true, body: {'server_url': serverUrl, 'label': label});
    return linkFor(data['code'].toString());
  }

  Future<List<PendingInvitation>> pending() async {
    final data = await _call('GET', '/invitations', authenticated: true);
    return [
      for (final i in data['invitations'] as List? ?? const [])
        PendingInvitation.fromJson(Map<String, dynamic>.from(i as Map)),
    ];
  }

  Future<void> revoke(String id) =>
      _call('DELETE', '/invitations/$id', authenticated: true);

  // --- Invite --------------------------------------------------------------

  /// Nom de la personne qui invite. Verifie aussi que le lien est valable.
  Future<String> invitedBy(String code) async =>
      (await _call('GET', '/invite/$code/info'))['invited_by'].toString();

  Future<CreatedAccount> accept(
      {required String code,
      required String username,
      required String password}) async {
    final data = await _call('POST', '/invite/$code',
        body: {'username': username, 'password': password});
    return (
      serverUrl: data['server_url'].toString(),
      username: data['username'].toString(),
    );
  }
}
