import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vinland/services/navidrome_service.dart';
import 'package:vinland/services/service_auth.dart';

void main() {
  test(
      'les services du NAS recoivent le jeton Navidrome, jamais le mot de passe',
      () {
    final headers =
        ServiceAuth.headersFor({'u': 'bob', 't': 'jeton', 's': 'sel'});
    expect(headers, {
      'X-Subsonic-User': 'bob',
      'X-Subsonic-Token': 'jeton',
      'X-Subsonic-Salt': 'sel',
    });
  });

  test('un pseudo avec accents passe dans un en-tete HTTP', () {
    final headers =
        ServiceAuth.headersFor({'u': 'Zoé', 't': 'jeton', 's': 'sel'});
    expect(headers['X-Subsonic-User'], 'Zo%C3%A9');
  });

  test('avec une cle d API Navidrome, seule la cle est envoyee', () {
    expect(ServiceAuth.headersFor({'apiKey': 'cle'}),
        {'X-Subsonic-ApiKey': 'cle'});
  });

  test('sans session, aucun en-tete (le service repond 401)', () {
    expect(ServiceAuth.headersFor(const {}), isEmpty);
  });

  test('la session Navidrome connectee alimente les en-tetes des services', () {
    final navidrome = NavidromeService();
    navidrome.debugSetCredentials('https://nas.example', 'bob', 'secret');
    final headers = ServiceAuth.headers();
    expect(headers['X-Subsonic-User'], 'bob');
    expect(headers['X-Subsonic-Token'], isNotEmpty);
    expect(headers.values, isNot(contains('secret')));
  });

  test(
      'plus aucune cle des services maison ni webhook Discord dans l app '
      '(l APK est public)', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.contains('${Platform.pathSeparator}config')) continue;
      final source = entity.readAsStringSync();
      for (final needle in [
        "'X-Api-Key'",
        'kAvatarServiceApiKey',
        'kDownloadWorkerServiceApiKey',
        'kShareInboxApiKey',
        'kDiscordFeedbackWebhookUrl',
        'discord.com/api/webhooks',
      ]) {
        if (source.contains(needle)) offenders.add('${entity.path}: $needle');
      }
    }
    expect(offenders, isEmpty);
  });
}
