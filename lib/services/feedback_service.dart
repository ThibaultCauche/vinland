import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/share_inbox_config.dart';
import 'service_auth.dart';

enum FeedbackType { bug, idea, other }

extension FeedbackTypeLabel on FeedbackType {
  String get label => switch (this) {
        FeedbackType.bug => 'Bug',
        FeedbackType.idea => 'Idee',
        FeedbackType.other => 'Autre',
      };
}

/// Envoie un retour utilisateur dans le salon Discord dedie. Le webhook
/// Discord ne quitte plus le NAS : avant, il etait compile dans l'app
/// publique et n'importe qui pouvait poster dans le salon. share-inbox le
/// relaie (POST /feedback, voir services/share-inbox/server.py), apres
/// avoir verifie le compte Navidrome de l'envoyeur (voir ServiceAuth).
class FeedbackService {
  bool get isConfigured => kShareInboxBaseUrl.isNotEmpty;

  Future<bool> send({
    required FeedbackType type,
    required String title,
    required String description,
    required String username,
    required String appVersion,
    required String platform,
  }) async {
    if (!isConfigured) return false;
    try {
      final response = await http
          .post(
            Uri.parse('$kShareInboxBaseUrl/feedback'),
            headers: {
              'Content-Type': 'application/json',
              ...ServiceAuth.headers(),
            },
            body: jsonEncode({
              'type': type.label,
              'title': title,
              'description': description,
              // Seulement lu par le NAS pour les anciennes cles : sinon le
              // nom vient du compte Navidrome verifie.
              'username': username,
              'appVersion': appVersion,
              'platform': platform,
            }),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      return false;
    }
  }
}
