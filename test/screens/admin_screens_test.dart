import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vinland/providers/app_state.dart';
import 'package:vinland/screens/admin/admin_screen.dart';
import 'package:vinland/screens/admin/admin_widgets.dart';
import 'package:vinland/screens/invite_people_screen.dart';
import 'package:vinland/services/admin_service.dart';
import 'package:vinland/services/invitation_service.dart';
import 'package:vinland/services/play_reporter.dart';
import 'package:vinland/theme/mobile_theme.dart';
import 'package:vinland/theme/solid_color_effect.dart';
import 'package:vinland/widgets/announcement_banner.dart';
import 'package:vinland/widgets/listening_notice.dart';

import '../fakes/fake_app_state.dart';
import '../fakes/fake_screen_deps.dart';

class _State extends FakeAppState {
  _State() : super(FakeLibrary());

  @override
  MobileThemeMode get mobileThemeMode => MobileThemeMode.solid;
  @override
  Color get mobileThemeColor => const Color(0xFF121212);
  @override
  SolidColorEffect get mobileSolidEffect => SolidColorEffect.flat;
  @override
  String? get serverUrl => 'https://nas.ts.net';
  @override
  bool get isLoggedIn => true;
  @override
  bool get needsSharingConsent => false;
  @override
  String? get userName => 'lea';
}

/// NAS en memoire : retient les appels et repond comme download-worker.
class _Nas {
  final calls = <String>[];
  Map<String, dynamic>? announcement;
  int status = 200;
  bool empty = false;

  static Map<String, dynamic> _activity() => {
        'per_day': [
          for (var i = 0; i < 30; i++)
            {
              'day': DateTime(2026, 11, 30 + i).toIso8601String(),
              'plays': 20 + (i * 37) % 60,
              'listeners': 1 + i % 5,
            },
        ],
        'top_tracks': [
          {'id': '1', 'title': 'Harder', 'artist': 'Daft Punk', 'plays': 42},
          {'id': '2', 'title': 'Alive', 'artist': 'Daft Punk', 'plays': 12},
        ],
        'top_artists': [
          {'name': 'Daft Punk', 'plays': 54},
        ],
      };

  Object _answer(http.Request r) {
    final path = r.url.path;
    if (path == '/w/admin/overview') {
      return {
        'since': empty ? null : '2026-10-01',
        'totals': {
          'plays': empty ? 0 : 1284,
          'seconds': 270000,
          'downloads': 31,
          'listeners': 8,
        },
        'previous': empty
            ? null
            : {
                'plays': 1000,
                'seconds': 270000,
                'downloads': 62,
                'listeners': 8,
              },
        'per_hour': [for (var h = 0; h < 24; h++) h < 7 ? 0 : h * 3],
        ..._activity(),
      };
    }
    if (path == '/w/admin/users') {
      return {
        'users': [
          {
            'id': 'u1',
            'username': 'Thibault',
            'is_admin': true,
            'last_access_at': DateTime.now().toUtc().toIso8601String(),
            'plays': 300,
            'seconds': 60000,
          },
          {
            'id': 'u2',
            'username': 'Lea',
            'is_admin': false,
            'created_at': '2026-10-02T10:00:00Z',
            'plays': 984,
            'seconds': 210000,
          },
        ],
      };
    }
    if (path.endsWith('/activity')) {
      return {'plays': 984, 'seconds': 210000, 'downloads': 4, ..._activity()};
    }
    if (path == '/w/admin/downloads') {
      return {
        'active': [
          {'artist': 'Air', 'title': 'La femme', 'status': 'running'},
        ],
        'batches': {'waiting': 1200, 'paused': 'disk_full'},
        'recent': [
          {
            'artist': 'Justice',
            'title': 'Genesis',
            'status': 'failed',
            'error': 'introuvable sur YouTube',
            'finished_at': 1798540000,
          },
          {
            'artist': 'Phoenix',
            'title': 'Lisztomania',
            'status': 'done',
            'finished_at': 1798530000,
          },
        ],
      };
    }
    if (path == '/w/admin/server') {
      return {
        'disk': {'total': 4000000000000, 'free': 200000000000},
        'library': {
          'songs': 2976,
          'albums': 812,
          'artists': 640,
          'bytes': 31000000000,
        },
        'scan': {'running': false, 'last': '2026-12-29T08:00:00Z'},
        'navidrome_version': '0.66.0 (759695ae)',
        'error': null,
      };
    }
    if (path == '/w/admin/announcement') {
      announcement = r.method == 'DELETE'
          ? null
          : {'id': 'a1', 'text': (jsonDecode(r.body) as Map)['text']};
      return {'announcement': announcement};
    }
    if (path == '/w/announcement') return {'announcement': announcement};
    return {'ok': true};
  }

  AdminService get service => AdminService(
        baseUrl: 'https://nas.ts.net/w',
        client: MockClient((r) async {
          calls.add('${r.method} ${r.url.path} ${r.body}'.trim());
          if (r.url.path == '/jam') return http.Response('', 502);
          return http.Response.bytes(
              utf8.encode(jsonEncode(status == 200 ? _answer(r) : {})), status);
        }),
      );
}

void main() {
  late _Nas nas;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    nas = _Nas();
  });

  Future<void> show(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: _State(),
      child: MaterialApp(theme: ThemeData.dark(), home: screen),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('apercu : chiffres, evolution et changement de periode',
      (tester) async {
    await show(tester, AdminScreen(service: nas.service));
    expect(find.text('1\u202f284'), findsOneWidget);
    expect(find.text('+28 % vs période d\'avant'), findsOneWidget);
    expect(find.text('−50 % vs période d\'avant'), findsOneWidget);
    expect(find.textContaining('Harder'), findsOneWidget);
    await tap(tester, find.text('7 jours'));
    expect(nas.calls.where((c) => c.contains('overview')), hasLength(2));
  });

  testWidgets('apercu sans aucune mesure : le dit au lieu de graphiques vides',
      (tester) async {
    nas.empty = true;
    await show(tester, AdminScreen(service: nas.service));
    expect(find.textContaining('Aucune écoute mesurée'), findsOneWidget);
    expect(find.text('Écoutes par jour'), findsNothing);
  });

  testWidgets("NAS pas encore a jour : le message l'explique", (tester) async {
    nas.status = 404;
    await show(tester, AdminScreen(service: nas.service));
    expect(
        find.textContaining("n'a pas encore la mise à jour"), findsOneWidget);
    nas.status = 200;
    await tap(tester, find.text('Réessayer'));
    expect(find.text('1\u202f284'), findsOneWidget);
  });

  testWidgets('supprimer un compte exige de retaper son nom', (tester) async {
    await show(tester, AdminScreen(service: nas.service));
    await tap(tester, find.text('Comptes'));
    await tap(tester, find.text('Lea'));
    expect(find.textContaining('Harder'), findsOneWidget);
    await tap(tester, find.text('Supprimer le compte'));
    await tap(tester, find.text('Supprimer'));
    expect(nas.calls.where((c) => c.startsWith('DELETE')), isEmpty);
    await tester.enterText(find.byType(TextField), 'lea');
    await tester.pump();
    await tap(tester, find.text('Supprimer'));
    expect(nas.calls, contains('DELETE /w/admin/users/u2'));
    expect(find.text('Activité sur 30 jours'), findsOneWidget);
  });

  testWidgets('un compte admin ne propose ni suppression ni mot de passe',
      (tester) async {
    await show(tester, AdminScreen(service: nas.service));
    await tap(tester, find.text('Comptes'));
    await tap(tester, find.text('Thibault · admin'));
    expect(find.textContaining('se gère dans Navidrome'), findsOneWidget);
    expect(find.text('Supprimer le compte'), findsNothing);
  });

  testWidgets('demandes : filtrer les echecs et lire la raison',
      (tester) async {
    await show(tester, AdminScreen(service: nas.service));
    await tap(tester, find.text('Demandes'));
    expect(find.text('Lisztomania'), findsOneWidget);
    expect(find.text('1\u202f200'), findsOneWidget);
    expect(find.textContaining('presque plein'), findsOneWidget);
    await tap(tester, find.text('Échecs'));
    expect(find.text('Lisztomania'), findsNothing);
    await tap(tester, find.text('Genesis'));
    expect(find.text('introuvable sur YouTube'), findsOneWidget);
  });

  testWidgets('serveur : service en panne visible, annonce publiee',
      (tester) async {
    await show(tester, AdminScreen(service: nas.service));
    await tap(tester, find.text('Serveur'));
    expect(find.text('Ne répond pas'), findsOneWidget);
    expect(find.textContaining('bientôt plein'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Coupure à 22 h');
    await tester.pump();
    await tap(tester, find.text('Publier'));
    expect(nas.announcement?['text'], 'Coupure à 22 h');
    expect(find.text('Coupure à 22 h'), findsOneWidget);
  });

  testWidgets('une annonce fermee ne revient pas, la suivante si',
      (tester) async {
    nas.announcement = {'id': 'a1', 'text': 'Bonjour'};
    Widget banner(Key key) =>
        Scaffold(body: AnnouncementBanner(key: key, service: nas.service));
    await show(tester, banner(const Key('1')));
    await tap(tester, find.byTooltip('Fermer'));
    await show(tester, banner(const Key('2')));
    expect(find.text('Bonjour'), findsNothing);
    nas.announcement = {'id': 'a2', 'text': 'Nouveau'};
    await show(tester, banner(const Key('3')));
    expect(find.text('Nouveau'), findsOneWidget);
  });

  testWidgets("l'avis sur les ecoutes se montre une fois", (tester) async {
    Widget gate(Key key) => ListeningNoticeGate(
        key: key, enabled: true, child: const Scaffold(body: Text('Accueil')));
    await show(tester, gate(const Key('1')));
    expect(find.textContaining('voit maintenant ce que tu'), findsOneWidget);
    expect(await PlayReporter.isAcknowledged('lea'), isFalse);
    await tap(tester, find.text("J'ai compris"));
    expect(await PlayReporter.isAcknowledged('lea'), isTrue);
    await show(tester, gate(const Key('2')));
    expect(find.text("J'ai compris"), findsNothing);
  });

  testWidgets('mot de passe oublie : le lien du bon compte est pret',
      (tester) async {
    await show(
      tester,
      InvitePeopleScreen(
        resetFor: 'Lea',
        service: InvitationService(
          baseUrl: 'https://nas.ts.net/w',
          client: MockClient((r) async {
            if (r.method == 'GET') {
              return http.Response('{"invitations": []}', 200);
            }
            expect(r.url.path, '/w/password-resets');
            expect((jsonDecode(r.body) as Map)['username'], 'Lea');
            return http.Response('{"code": "abc"}', 201);
          }),
        ),
      ),
    );
    expect(find.text('Nouveau mot de passe pour Lea'), findsOneWidget);
    expect(find.text('https://nas.ts.net/w/invite/abc'), findsOneWidget);
  });

  test('nombres et durees lisibles', () {
    expect(formatCount(1234567), '1\u202f234\u202f567');
    expect(formatListened(const Duration(minutes: 59)), '59 min');
    expect(formatListened(const Duration(minutes: 125)), '2 h 05');
    expect(formatBytes(31500000000), '32 Go');
    expect(formatBytes(1500000), '1,5 Mo');
    expect(formatAgo(null, DateTime(2026)), 'jamais');
  });
}
