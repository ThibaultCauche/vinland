import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vinland/services/invitation_service.dart';

const _code = 'abcDEF123_-abcDEF123_-xx';

void main() {
  group('lien colle', () {
    test('lien web, lien de l\'app, message entier ou code seul', () {
      for (final text in [
        'https://nas.ts.net/download-worker/invite/$_code',
        'vinland://invitation?code=$_code',
        'vinland://invitation/?code=$_code',
        'Rejoins-moi :\nhttps://nas.ts.net/invite/$_code\nà plus !',
        ' $_code ',
      ]) {
        expect(parseInvitationCode(text), _code, reason: text);
      }
    });

    test('autre chose est refuse', () {
      for (final text in ['', 'bonjour', 'https://nas.ts.net', 'invite/ab']) {
        expect(parseInvitationCode(text), isNull, reason: text);
      }
    });
  });

  InvitationService service(int status, Object? body,
          {void Function(http.Request)? onRequest}) =>
      InvitationService(
        baseUrl: 'https://nas.ts.net/w',
        client: MockClient((request) async {
          onRequest?.call(request);
          return http.Response(jsonEncode(body), status);
        }),
      );

  test('creer son compte envoie nom et mot de passe au lien', () async {
    late http.Request sent;
    final account = await service(
      201,
      {'username': 'lea', 'server_url': 'https://nas.ts.net'},
      onRequest: (r) => sent = r,
    ).accept(code: _code, username: 'lea', password: 'motdepasse');
    expect(sent.url.toString(), 'https://nas.ts.net/w/invite/$_code');
    expect(
        jsonDecode(sent.body), {'username': 'lea', 'password': 'motdepasse'});
    expect(account.serverUrl, 'https://nas.ts.net');
  });

  test('un refus donne un message clair', () async {
    Future<String> messageOf(int status, Object? body) async {
      try {
        await service(status, body).invitedBy(_code);
      } on InvitationException catch (e) {
        return e.message;
      }
      return '';
    }

    expect(await messageOf(409, {'code': 'username_taken'}), contains('pris'));
    expect(await messageOf(404, {'code': 'unknown_invitation'}),
        contains('déjà servi'));
    // NAS pas encore a jour : pas de code dans la reponse.
    expect(await messageOf(404, {'error': 'not found'}),
        contains("n'accepte pas encore"));
  });

  test('l\'admin recoit un lien complet a envoyer', () async {
    final link = await service(201, {'code': _code})
        .create(serverUrl: 'https://nas.ts.net', label: 'Léa');
    expect(link, 'https://nas.ts.net/w/invite/$_code');
    expect(parseInvitationCode(link), _code);
  });
}
