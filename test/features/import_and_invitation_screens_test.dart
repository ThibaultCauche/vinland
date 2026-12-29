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
import 'package:vinland/services/music_service.dart';
import 'package:vinland/services/streaming_import_service.dart';
import 'package:vinland/theme/mobile_theme.dart';
import 'package:vinland/theme/solid_color_effect.dart';

import '../fakes/fake_app_state.dart';
import '../fakes/fake_screen_deps.dart';

class _State extends FakeAppState {
  _State(super.lib);

  List<MatchedList>? imported;
  final connections = <(String, String, String)>[];
  bool connects = true;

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

  testWidgets('import : seules les listes cochees partent, au bon endroit',
      (tester) async {
    final state = _State(FakeLibrary(tracks: [_onNas('1', 'One More Time')]));
    await show(
        tester,
        state,
        StreamingMatchScreen(lists: [
          ImportedList(
              name: 'Road trip',
              tracks: [wanted('One More Time'), wanted('Absent')]),
          ImportedList(name: 'Refusée', tracks: [wanted('One More Time')]),
        ]));
    expect(find.text('2 titres trouvés sur 3'), findsOneWidget);
    expect(find.text('1 trouvés sur 2'), findsOneWidget);

    await tester.tap(find.byType(Checkbox).last);
    await tester.pump();
    await tester.tap(find.text('Importer'));
    await tester.pump();
    expect(state.imported!.single.name, 'Road trip');
    expect(state.imported!.single.tracks.map((r) => r.$2?.id), ['1', null]);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 10));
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

  group('invitation', () {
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
