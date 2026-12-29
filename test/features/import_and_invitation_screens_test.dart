import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:vinland/models/track.dart';
import 'package:vinland/providers/app_state.dart';
import 'package:vinland/screens/invitation_screen.dart';
import 'package:vinland/screens/streaming_match_screen.dart';
import 'package:vinland/services/invitation_service.dart';
import 'package:vinland/services/missing_batch_service.dart';
import 'package:vinland/services/music_service.dart';
import 'package:vinland/services/streaming_import_service.dart';
import 'package:vinland/theme/mobile_theme.dart';
import 'package:vinland/theme/solid_color_effect.dart';
import 'package:vinland/widgets/missing_batch_panel.dart';

import '../fakes/fake_app_state.dart';
import '../fakes/fake_screen_deps.dart';

class _State extends FakeAppState {
  _State(super.lib);

  List<MatchedList>? imported;
  final connections = <(String, String, String)>[];
  bool connects = true;
  final collected = <int>[];

  @override
  List<Map<String, dynamic>> missingTracks = [];

  @override
  Future<void> collectDownloadedMissing(int arrived) async =>
      collected.add(arrived);

  @override
  Future<ImportSummary> importLibrary(List<MatchedList> lists) async {
    imported = lists;
    return (liked: 1, playlists: 1, missing: 1);
  }

  @override
  MobileThemeMode get mobileThemeMode => MobileThemeMode.solid;
  @override
  Color get mobileThemeColor => Colors.black;
  @override
  SolidColorEffect get mobileSolidEffect => SolidColorEffect.flat;

  @override
  void setTab(int index) {}

  @override
  Future<bool> configureNavidrome(
      String url, String username, String password) async {
    connections.add((url, username, password));
    return connects;
  }
}

Track _onNas(String id, String title) => Track(
    id: id,
    title: title,
    artist: 'Daft Punk',
    album: 'Discovery',
    duration: const Duration(minutes: 3),
    filePath: '/musique/$id.mp3');

void main() {
  Future<void> show(WidgetTester tester, _State state, Widget screen) async {
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(home: screen),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Map<String, String> wanted(String title) =>
      {'title': title, 'artist': 'Daft Punk', 'album': ''};

  // Faux NAS qui telecharge les titres manquants.
  late List<http.Request> batchCalls;
  late Map<String, Object?> batch;
  MissingBatchService batches() => MissingBatchService(
      baseUrl: 'https://nas.example/w',
      client: MockClient((r) async {
        batchCalls.add(r);
        return http.Response(jsonEncode(batch), 200);
      }));
  setUp(() {
    batchCalls = [];
    batch = {'total': 0, 'done': 0, 'remaining': 0, 'failed': <Object>[]};
  });

  testWidgets('import : seules les listes cochees partent, au bon endroit',
      (tester) async {
    final state = _State(FakeLibrary(tracks: [_onNas('1', 'One More Time')]));
    await show(
        tester,
        state,
        StreamingMatchScreen(batchService: batches(), lists: [
          ImportedList(
              name: 'Road trip',
              tracks: [wanted('One More Time'), wanted('Absent')]),
          ImportedList(name: 'Refusée', tracks: [wanted('One More Time')]),
        ]));
    expect(find.text('2 titres trouvés sur 3'), findsOneWidget);
    expect(find.text('1 trouvés sur 2'), findsOneWidget);

    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    state.missingTracks = [wanted('Absent')];
    await tester.tap(find.text('Importer'));
    await tester.pump();
    expect(state.imported!.single.name, 'Road trip');
    expect(state.imported!.single.tracks.map((r) => r.$2?.id), ['1', null]);
    // Tout de suite proposer de faire venir ce qui manque.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Télécharger'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
    expect(batchCalls.single.method, 'POST');
    expect(jsonDecode(batchCalls.single.body), {
      'tracks': [
        {'artist': 'Daft Punk', 'title': 'Absent', 'album': ''}
      ]
    });
  });

  testWidgets('compte neuf : la comparaison attend la fin de la synchro',
      (tester) async {
    final lib = FakeLibrary()..startSync();
    await show(
        tester,
        _State(lib),
        StreamingMatchScreen(lists: [
          ImportedList(name: 'P', tracks: [wanted('One More Time')])
        ]));
    expect(find.textContaining('titres trouvés'), findsNothing);
    lib
      ..allTracks = [_onNas('1', 'One More Time')]
      ..finishSync();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.text('1 titres trouvés sur 1'), findsOneWidget);
  });

  testWidgets('titres manquants : tout telecharger, suivre et arreter',
      (tester) async {
    final state = _State(FakeLibrary())
      ..missingTracks = [wanted('A'), wanted('B'), wanted('C')];
    final seen = <MissingBatch>[];
    await show(
        tester,
        state,
        Material(
            child: MissingBatchPanel(onChanged: seen.add, service: batches())));
    batch = {'total': 3, 'done': 0, 'remaining': 3, 'failed': <Object>[]};
    await tester.tap(find.text('Tout télécharger (3)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Télécharger'));
    await tester.pumpAndSettle();
    expect(find.text('Le serveur télécharge : 0 sur 3'), findsOneWidget);

    batch = {
      'total': 3,
      'done': 1,
      'remaining': 1,
      'failed': [wanted('B')],
      'paused': 'disk_full'
    };
    await tester.pump(const Duration(seconds: 16));
    await tester.pump();
    expect(find.text('Le serveur télécharge : 2 sur 3, 1 introuvable'),
        findsOneWidget);
    expect(find.textContaining('plus de place'), findsOneWidget);
    expect(state.collected, [1]);
    expect(seen.last.hasFailed(wanted('b')), isTrue);

    await tester.tap(find.text('Arrêter'));
    await tester.pumpAndSettle();
    expect(batchCalls.last.method, 'DELETE');
    expect(find.text('Tout télécharger (3)'), findsOneWidget);
  });

  group('invitation', () {
    testWidgets('lien de mot de passe : pas de nom a choisir', (tester) async {
      late http.Request sent;
      final state = _State(FakeLibrary());
      await show(
          tester,
          state,
          InvitationScreen(
              code: 'a' * 24,
              service: InvitationService(
                  baseUrl: 'https://nas.example/w',
                  client: MockClient((r) async {
                    if (r.method == 'GET') {
                      return http.Response(
                          '{"invited_by":"Thibault","username":"lea"}', 200);
                    }
                    sent = r;
                    return http.Response(
                        '{"server_url":"https://nas.example","username":"lea"}',
                        201);
                  }))));
      expect(find.textContaining('« lea »'), findsOneWidget);
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.at(0), 'nouveaumdp');
      await tester.enterText(fields.at(1), 'nouveaumdp');
      await tester.tap(find.text('Enregistrer'));
      await tester.pumpAndSettle();
      expect(jsonDecode(sent.body)['password'], 'nouveaumdp');
      expect(state.connections, [('https://nas.example', 'lea', 'nouveaumdp')]);
      expect(find.text('Récupérer ma musique'), findsNothing);
    });

    late List<http.Request> posts;
    InvitationService service() => InvitationService(
        baseUrl: 'https://nas.example/w',
        client: MockClient((r) async {
          if (r.method == 'POST') {
            posts.add(r);
            return http.Response(
                jsonEncode(
                    {'server_url': 'https://nas.example', 'username': 'lea'}),
                201);
          }
          return http.Response(jsonEncode({'invited_by': 'Thibault'}), 200);
        }));
    setUp(() => posts = []);

    Future<void> fill(WidgetTester tester, String confirm) async {
      final fields = find.byType(TextField);
      expect(fields, findsNWidgets(3));
      await tester.enterText(fields.at(0), 'lea');
      await tester.enterText(fields.at(1), 'motdepasse');
      await tester.enterText(fields.at(2), confirm);
      final button = find.byType(ElevatedButton).last;
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('le compte cree est connecte tout de suite', (tester) async {
      final state = _State(FakeLibrary());
      await show(
          tester, state, InvitationScreen(code: 'a' * 24, service: service()));
      await fill(tester, 'motdepasse');
      expect(posts, hasLength(1));
      expect(state.connections, [('https://nas.example', 'lea', 'motdepasse')]);
    });

    testWidgets('mots de passe differents : le lien n\'est pas consomme',
        (tester) async {
      await show(tester, _State(FakeLibrary()),
          InvitationScreen(code: 'a' * 24, service: service()));
      await fill(tester, 'autrechose');
      expect(posts, isEmpty);
      expect(find.textContaining('différents'), findsOneWidget);
    });

    testWidgets('compte cree mais connexion ratee : on le dit', (tester) async {
      final state = _State(FakeLibrary())..connects = false;
      await show(
          tester, state, InvitationScreen(code: 'a' * 24, service: service()));
      await fill(tester, 'motdepasse');
      expect(find.textContaining('est créé'), findsOneWidget);
    });
  });
}
