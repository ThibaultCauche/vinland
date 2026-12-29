import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vinland/domain/listening_stats.dart';
import 'package:vinland/services/play_reporter.dart';
import 'package:vinland/services/service_auth.dart';

final _start = DateTime(2026, 12, 29, 21);

PlayEvent _play(int minute, {String id = 't', int second = 0}) => PlayEvent(
      at: _start.add(Duration(minutes: minute, seconds: second)),
      trackId: '$id$minute',
      title: 'Titre $minute',
      artist: 'Artiste',
      duration: const Duration(minutes: 3),
    );

void main() {
  late List<List<dynamic>> sent;
  late List<PlayEvent> history;
  late int status;
  late DateTime now;
  String? account;

  PlayReporter reporter() => PlayReporter(
        account: () => account,
        history: () async => history,
        baseUrl: 'https://nas.ts.net/w',
        clock: () => now,
        client: MockClient((r) async {
          expect(r.url.path, '/w/plays');
          expect(r.headers['X-Subsonic-User'], 'lea');
          sent.add((jsonDecode(r.body) as Map)['plays'] as List);
          return http.Response('{}', status);
        }),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServiceAuth.paramsProvider = () => {'u': 'lea', 't': 'x', 's': 'y'};
    sent = [];
    status = 200;
    account = 'lea';
    now = _start.add(const Duration(hours: 5));
    history = [_play(0), _play(10)];
  });
  tearDown(() => ServiceAuth.paramsProvider = () => null);

  test("rien ne part avant que l'avis ait ete lu", () async {
    await reporter().flush();
    expect(sent, isEmpty);
    expect(await PlayReporter.isAcknowledged('lea'), isFalse);
  });

  test("les ecoutes d'avant l'avis ne partent jamais", () async {
    await PlayReporter.acknowledge('Lea',
        at: _start.add(const Duration(minutes: 5)));
    await reporter().flush();
    expect(sent.single.single, {
      'id': 't10',
      'title': 'Titre 10',
      'artist': 'Artiste',
      'seconds': 180,
      'day': '2026-12-29',
      'hour': 21,
    });
  });

  group('avis lu', () {
    setUp(() => PlayReporter.acknowledge('lea',
        at: _start.subtract(const Duration(days: 1))));

    test('chaque ecoute part une seule fois', () async {
      await reporter().flush();
      await reporter().flush();
      expect(sent.single, hasLength(2));
    });

    test('hors ligne, elles attendent le retour du serveur', () async {
      status = 502;
      await reporter().flush();
      status = 200;
      await reporter().flush();
      expect(sent, hasLength(2));
      expect(sent.last, hasLength(2));
    });

    test('un lot refuse ne bloque pas les suivants', () async {
      status = 400;
      await reporter().flush();
      status = 200;
      history.add(_play(20));
      await reporter().flush();
      expect(sent.last.single['id'], 't20');
    });

    test('un titre passe au bout de 10 secondes ne compte pas', () async {
      history = [_play(0), _play(0, id: 'suite', second: 10)];
      await reporter().flush();
      expect(sent.single.single['id'], 'suite0');
    });

    test('un titre coupe compte pour le temps ecoute', () async {
      history = [_play(0), _play(1)];
      await reporter().flush();
      expect([for (final p in sent.single) p['seconds']], [60, 180]);
    });

    test('le titre en cours attend sa fin', () async {
      now = _start.add(const Duration(minutes: 11));
      await reporter().flush();
      expect(sent.single.single['id'], 't0');
      now = _start.add(const Duration(minutes: 14));
      await reporter().flush();
      expect(sent.last.single['id'], 't10');
    });

    test('beaucoup de retard part en plusieurs lots', () async {
      history = [for (var i = 0; i < 250; i++) _play(i * 4)];
      now = _start.add(const Duration(days: 2));
      await reporter().flush();
      expect([for (final b in sent) b.length], [100, 100, 50]);
    });

    test("changer de compte n'attribue pas les ecoutes a un autre", () async {
      final r = PlayReporter(
        account: () => account,
        history: () async {
          account = 'max';
          return history;
        },
        baseUrl: 'https://nas.ts.net/w',
        clock: () => now,
        client: MockClient((_) async => fail('rien ne doit partir')),
      );
      await r.flush();
    });
  });
}
