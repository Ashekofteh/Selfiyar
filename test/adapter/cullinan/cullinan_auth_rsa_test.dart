import 'package:bahonar_nut/adapter/cullinan/cullinan_auth.dart';
import 'package:bahonar_nut/core/auth/session_manager.dart';
import 'package:bahonar_nut/core/portal/portal.dart';
import 'package:bahonar_nut/transport/http_transport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../helpers/portal_rsa_fixture.dart';

const _captchaPath = '/UserControls/Captcha.ashx';
const _successPage = '<html><body><h1>Reservation</h1></body></html>';
const _rejectionPage =
    '<html><body><label id="lblLoginError">'
    'نام کاربری یا گذرواژه اشتباه است'
    '</label></body></html>';

/// A login page shaped like the live 8.11.2.0 page.
///
/// `loginSecurtxt` and `publicKeytxt` are `<textarea>` controls, not inputs.
/// The hidden viewstate fields are present because the POST must carry them.
String _loginPage({
  String secure = 'True',
  String? publicKey,
  String viewState = 'VSTATE-1',
  String generator = 'GEN-1',
}) {
  final keyMarkup = publicKey == null
      ? ''
      : '<textarea name="publicKeytxt" id="publicKeytxt" '
            'style="display: none;">$publicKey</textarea>';
  return '''
<html><body>
<form>
<input type="hidden" name="__VIEWSTATE" id="__VIEWSTATE" value="$viewState" />
<input type="hidden" name="__VIEWSTATEGENERATOR" id="__VIEWSTATEGENERATOR" value="$generator" />
<input name="txtUsernamePlain" type="text" id="txtUsernamePlain" />
<input name="txtPasswordPlain" type="text" id="txtPasswordPlain" />
<input name="txtCaptcha" type="text" id="txtCaptcha" maxlength="4" />
<input name="btnLogin" type="submit" id="btnLogin" value="ورود سمت سرور " />
<textarea name="loginSecurtxt" id="loginSecurtxt" style="display: none;">$secure</textarea>
$keyMarkup
</form>
</body></html>
''';
}

/// A tiny mock portal: it serves [pages] on successive `GET /` calls, a GIF on
/// the captcha endpoint, and [postResponse] for every login POST.
class _Portal {
  _Portal({required this.pages, this.postResponse = _successPage});

  final List<String> pages;
  final String postResponse;
  final List<http.Request> requests = [];
  int _pageIndex = 0;

  MockClient get client => MockClient((request) async {
    requests.add(request);

    if (request.method == 'GET' && request.url.path == '/') {
      final index = _pageIndex < pages.length ? _pageIndex : pages.length - 1;
      _pageIndex++;
      return http.Response(
        pages[index],
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    }

    if (request.method == 'GET' && request.url.path == _captchaPath) {
      return http.Response.bytes(
        const [0x47, 0x49, 0x46, 0x38, 0x39, 0x61],
        200,
        headers: {'content-type': 'image/gif'},
      );
    }

    if (request.method == 'POST' && request.url.path == '/') {
      return http.Response(
        postResponse,
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    }

    return http.Response('unexpected ${request.method} ${request.url}', 404);
  });

  int get loginGets =>
      requests.where((r) => r.method == 'GET' && r.url.path == '/').length;

  int get captchaGets => requests
      .where((r) => r.method == 'GET' && r.url.path == _captchaPath)
      .length;

  int get posts => requests.where((r) => r.method == 'POST').length;

  Map<String, String> get lastPostBody =>
      Uri.splitQueryString(requests.lastWhere((r) => r.method == 'POST').body);
}

CullinanAuth _auth(_Portal portal) => CullinanAuth(
  transport: PortalTransport(
    baseUri: Uri.parse('https://example.test/'),
    httpClient: portal.client,
  ),
  clock: () => DateTime.utc(2026, 11, 29),
);

void main() {
  final publicPem = fixturePem('portal_rsa_test_public.pem');
  final privateKey = privateKeyFromPkcs1Pem(
    fixturePem('portal_rsa_test_private.pem'),
  );

  group('the RSA login contract', () {
    test(
      'a secure login encrypts both credentials and keeps the captcha',
      () async {
        final portal = _Portal(
          pages: [_loginPage(publicKey: publicPem, viewState: 'VSTATE-SECURE')],
        );
        final auth = _auth(portal);

        final challenge = await auth.beginLogin('student1');
        expect(challenge, isNotNull);
        expect(challenge!.imageBytes, isNotEmpty);
        expect(portal.captchaGets, 1);

        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '1234',
            sessionId: challenge.sessionId,
          ),
        );

        expect(portal.posts, 1);
        final body = portal.lastPostBody;
        expect(decryptPkcs1(body['txtUsername']!, privateKey), 'student1');
        expect(decryptPkcs1(body['txtPassword']!, privateKey), 'secret-pass');
        expect(body['txtUsername'], isNot('student1'));
        expect(body['txtPassword'], isNot('secret-pass'));
        expect(body['btnLogin'], 'ورود سمت سرور ');
        expect(body['txtCaptcha'], '1234');
        expect(body['__VIEWSTATE'], 'VSTATE-SECURE');
        expect(body.containsKey('txtUsernamePlain'), isFalse);
        expect(body.containsKey('txtPasswordPlain'), isFalse);
      },
    );

    test('loginSecurtxt=False keeps the legacy plaintext body', () async {
      final portal = _Portal(
        pages: [
          // The key is deliberately unusable: with the flag false it must not
          // be parsed, because the old portal never sent one.
          _loginPage(secure: 'False', publicKey: 'not a key'),
        ],
      );
      final auth = _auth(portal);

      final challenge = await auth.beginLogin('student1');
      await auth.completeLogin(
        username: 'student1',
        password: 'secret-pass',
        challenge: LoginChallengeResponse(
          '1234',
          sessionId: challenge!.sessionId,
        ),
      );

      final body = portal.lastPostBody;
      expect(body['txtUsername'], 'student1');
      expect(body['txtPassword'], 'secret-pass');
      expect(body['btnLogin'], 'ورود سمت سرور ');
      expect(body['txtCaptcha'], '1234');
    });

    test(
      'a secure page with an empty key fails before the captcha or POST',
      () async {
        final portal = _Portal(pages: [_loginPage(publicKey: '')]);
        final auth = _auth(portal);

        await expectLater(
          auth.beginLogin('student1'),
          throwsA(
            isA<PortalUnreachableException>().having(
              (e) => e.message,
              'message',
              'کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.',
            ),
          ),
        );

        expect(portal.loginGets, 1);
        expect(portal.captchaGets, 0);
        expect(portal.posts, 0);
      },
    );

    test('a secure page with an invalid key fails clearly and never falls back', () async {
      final portal = _Portal(
        pages: [
          _loginPage(
            publicKey:
                '-----BEGIN PUBLIC KEY-----\n'
                'AAAA\n'
                '-----END PUBLIC KEY-----',
          ),
        ],
      );
      final auth = _auth(portal);

      await expectLater(
        auth.beginLogin('student1'),
        throwsA(
          isA<PortalUnreachableException>().having(
            (e) => e.message,
            'message',
            'کلید امنیتی ورود از سامانه معتبر نبود. دوباره تلاش کنید.',
          ),
        ),
      );

      expect(portal.captchaGets, 0);
      expect(portal.posts, 0);

      // With no pending login there is no way to know whether the portal wants
      // ciphertext or plaintext, so completeLogin must refuse rather than
      // guess. It must not send a plaintext body.
      await expectLater(
        auth.completeLogin(username: 'student1', password: 'secret-pass'),
        throwsA(
          isA<PortalUnreachableException>().having(
            (e) => e.message,
            'message',
            'نشست ورود پیدا نشد. دوباره تلاش کنید.',
          ),
        ),
      );

      expect(portal.posts, 0);
    });

    test('a portal rejection is surfaced as LoginRejectedException', () async {
      final portal = _Portal(
        pages: [_loginPage(publicKey: publicPem)],
        postResponse: _rejectionPage,
      );
      final auth = _auth(portal);

      final challenge = await auth.beginLogin('student1');

      await expectLater(
        auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '1234',
            sessionId: challenge!.sessionId,
          ),
        ),
        throwsA(
          isA<LoginRejectedException>().having(
            (e) => e.message,
            'message',
            'نام کاربری یا گذرواژه اشتباه است',
          ),
        ),
      );

      expect(portal.posts, 1);
    });

    test(
      'the captcha answer travels unchanged beside the encrypted fields',
      () async {
        final portal = _Portal(pages: [_loginPage(publicKey: publicPem)]);
        final auth = _auth(portal);

        final challenge = await auth.beginLogin('student1');
        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '0042',
            sessionId: challenge!.sessionId,
          ),
        );

        final body = portal.lastPostBody;
        expect(body['txtCaptcha'], '0042');
        expect(body['txtUsername'], isNot('student1'));
        expect(body['txtPassword'], isNot('secret-pass'));
      },
    );
  });

  group('key rotation', () {
    test(
      'each login page encrypts with the key and viewstate of that page',
      () async {
        final publicPemA = fixturePem('portal_rsa_test_public.pem');
        final publicPemB = fixturePem('portal_rsa_test_public_2.pem');
        final privateA = privateKeyFromPkcs1Pem(
          fixturePem('portal_rsa_test_private.pem'),
        );
        final privateB = privateKeyFromPkcs1Pem(
          fixturePem('portal_rsa_test_private_2.pem'),
        );
        expect(
          privateA.modulus,
          isNot(privateB.modulus),
          reason: 'the rotation test needs two distinct keys',
        );

        final portal = _Portal(
          pages: [
            _loginPage(publicKey: publicPemA, viewState: 'VSTATE-A'),
            _loginPage(publicKey: publicPemB, viewState: 'VSTATE-B'),
          ],
        );
        final auth = _auth(portal);

        final challengeA = await auth.beginLogin('student1');
        expect(
          portal.loginGets,
          1,
          reason: 'exactly one GET to / for the first attempt',
        );
        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '1111',
            sessionId: challengeA!.sessionId,
          ),
        );

        final challengeB = await auth.beginLogin('student1');
        expect(
          portal.loginGets,
          2,
          reason: 'exactly one GET to / for the second attempt',
        );
        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '2222',
            sessionId: challengeB!.sessionId,
          ),
        );

        final posts = portal.requests.where((r) => r.method == 'POST').toList();
        expect(posts, hasLength(2));
        final bodyA = Uri.splitQueryString(posts[0].body);
        final bodyB = Uri.splitQueryString(posts[1].body);

        expect(bodyA['__VIEWSTATE'], 'VSTATE-A');
        expect(bodyB['__VIEWSTATE'], 'VSTATE-B');
        expect(decryptPkcs1(bodyA['txtUsername']!, privateA), 'student1');
        expect(decryptPkcs1(bodyB['txtUsername']!, privateB), 'student1');
        expect(decryptPkcs1(bodyA['txtPassword']!, privateA), 'secret-pass');
        expect(decryptPkcs1(bodyB['txtPassword']!, privateB), 'secret-pass');
        expect(bodyA['txtCaptcha'], '1111');
        expect(bodyB['txtCaptcha'], '2222');
      },
    );

    test(
      'one login attempt makes one login GET and one captcha fetch',
      () async {
        final portal = _Portal(pages: [_loginPage(publicKey: publicPem)]);
        final auth = _auth(portal);

        final challenge = await auth.beginLogin('student1');
        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '1234',
            sessionId: challenge!.sessionId,
          ),
        );

        expect(portal.loginGets, 1);
        expect(portal.captchaGets, 1);
        expect(portal.posts, 1);
        expect(
          portal.requests.map((r) => '${r.method} ${r.url.path}').toList(),
          ['GET /', 'GET $_captchaPath', 'POST /'],
          reason:
              'the key, viewstate and captcha must all come from one page load',
        );
      },
    );
  });

  group('Phase 1.5 boundaries', () {
    final publicPemB = fixturePem('portal_rsa_test_public_2.pem');
    final privateB = privateKeyFromPkcs1Pem(
      fixturePem('portal_rsa_test_private_2.pem'),
    );

    test(
      'a credential too long for the RSA block fails clearly before the POST',
      () async {
        final portal = _Portal(pages: [_loginPage(publicKey: publicPem)]);
        final auth = _auth(portal);
        final challenge = await auth.beginLogin('student1');
        final tooLong = List.filled(246, 'a').join();

        await expectLater(
          auth.completeLogin(
            username: 'student1',
            password: tooLong,
            challenge: LoginChallengeResponse(
              '1234',
              sessionId: challenge!.sessionId,
            ),
          ),
          throwsA(
            isA<LoginRejectedException>().having(
              (e) => e.message,
              'message',
              'طول نام کاربری یا گذرواژه برای ورود امن بیش از حد مجاز است.',
            ),
          ),
        );

        expect(portal.posts, 0);
      },
    );

    test(
      'a username too long for the RSA block fails clearly before the POST',
      () async {
        final portal = _Portal(pages: [_loginPage(publicKey: publicPem)]);
        final auth = _auth(portal);
        final tooLong = List.filled(246, 'u').join();
        final challenge = await auth.beginLogin(tooLong);

        await expectLater(
          auth.completeLogin(
            username: tooLong,
            password: 'secret-pass',
            challenge: LoginChallengeResponse(
              '1234',
              sessionId: challenge!.sessionId,
            ),
          ),
          throwsA(
            isA<LoginRejectedException>().having(
              (e) => e.message,
              'message',
              'طول نام کاربری یا گذرواژه برای ورود امن بیش از حد مجاز است.',
            ),
          ),
        );

        expect(portal.posts, 0);
      },
    );

    test(
      'a second beginLogin uses the new page and supersedes the old one',
      () async {
        final portal = _Portal(
          pages: [
            _loginPage(publicKey: publicPem, viewState: 'VSTATE-OLD'),
            _loginPage(publicKey: publicPemB, viewState: 'VSTATE-NEW'),
          ],
        );
        final auth = _auth(portal);

        await auth.beginLogin('student1');
        final second = await auth.beginLogin('student1');
        await auth.completeLogin(
          username: 'student1',
          password: 'secret-pass',
          challenge: LoginChallengeResponse(
            '2222',
            sessionId: second!.sessionId,
          ),
        );

        final body = portal.lastPostBody;
        expect(body['__VIEWSTATE'], 'VSTATE-NEW');
        expect(decryptPkcs1(body['txtUsername']!, privateB), 'student1');
        expect(body['txtCaptcha'], '2222');
        expect(portal.posts, 1);
      },
    );

    test('a failed second beginLogin clears the old pending page', () async {
      final portal = _Portal(
        pages: [
          _loginPage(publicKey: publicPem, viewState: 'VSTATE-OLD'),
          _loginPage(publicKey: '', viewState: 'VSTATE-NEW'),
        ],
      );
      final auth = _auth(portal);

      await auth.beginLogin('student1');
      await expectLater(
        auth.beginLogin('student1'),
        throwsA(isA<PortalUnreachableException>()),
      );

      await expectLater(
        auth.completeLogin(username: 'student1', password: 'secret-pass'),
        throwsA(
          isA<PortalUnreachableException>().having(
            (e) => e.message,
            'message',
            'نشست ورود پیدا نشد. دوباره تلاش کنید.',
          ),
        ),
      );
      expect(portal.posts, 0);
    });
  });
}
