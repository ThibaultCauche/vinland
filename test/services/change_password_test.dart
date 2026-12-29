import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vinland/data/subsonic/subsonic_client.dart';
import 'package:vinland/services/navidrome_service.dart';

/// Reponses relevees sur un vrai Navidrome 0.66.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<http.Request> requests;
  late String serverPassword;

  final web = MockClient((r) async {
    requests.add(r);
    final body = r.body.isEmpty ? const {} : jsonDecode(r.body) as Map;
    if (r.url.path == '/auth/login') {
      return body['password'] == serverPassword
          ? http.Response('{"id":"u1","token":"jeton","isAdmin":false}', 200)
          : http.Response('{"error":"Invalid username or password"}', 401);
    }
    expect(r.url.path, '/api/user/u1');
    expect(r.headers['X-ND-Authorization'], 'Bearer jeton');
    if (r.method == 'PUT') serverPassword = body['password'] as String;
    return http.Response(
        '{"id":"u1","userName":"lea","email":"","isAdmin":false}', 200);
  });

  NavidromeService service() => NavidromeService.withClient(SubsonicClient(
      httpClient: MockClient((_) async => http.Response('', 500))))
    ..debugSetCredentials('https://nas.example', 'lea', 'ancienmdp');

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    requests = [];
    serverPassword = 'ancienmdp';
  });

  test('le nouveau mot de passe est pris et garde sur l\'appareil', () async {
    final result =
        await service().changePassword('ancienmdp', 'nouveaumdp', client: web);
    expect(result, PasswordChange.done);
    final sent = jsonDecode(requests.last.body) as Map;
    expect(sent['userName'], 'lea', reason: 'Navidrome remplace la fiche');
    expect(sent['currentPassword'], 'ancienmdp');
    expect(serverPassword, 'nouveaumdp');
    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.values, contains('nouveaumdp'));
  });

  test('mauvais mot de passe actuel : rien ne change', () async {
    final result =
        await service().changePassword('faux', 'nouveaumdp', client: web);
    expect(result, PasswordChange.wrongCurrent);
    expect(serverPassword, 'ancienmdp');
  });

  test('serveur coupe', () async {
    final down = MockClient((_) async => throw http.ClientException('non'));
    expect(await service().changePassword('a', 'nouveaumdp', client: down),
        PasswordChange.unreachable);
  });
}
