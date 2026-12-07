/// Login, CAPTCHA and session handling for the Cullinan portal.
///
/// The portal binds a CAPTCHA answer to the **session** the image was fetched
/// in, so the viewstate and the session id captured with the challenge must be
/// the ones submitted with the answer. Keeping them together per account is
/// what makes the login sequence atomic.
library;

import '../../core/auth/session_manager.dart'
    show LoginRejectedException, PortalUnreachableException;
import '../../core/meal/models.dart';
import '../../core/portal/portal.dart';
import '../../transport/html_parsing.dart';
import 'cullinan_forms.dart';
import 'portal_rsa.dart';

/// The auth area of the portal: login, refresh, logout, and server time.
class CullinanAuth extends CullinanArea {
  CullinanAuth({required super.transport, required super.clock});

  /// The pending login state, keyed by account.
  final Map<AccountId, _PendingLogin> _pendingLogins = {};

  Future<LoginChallenge?> beginLogin(String username) async {
    final accountId = username;

    // A new attempt supersedes the page state and any stale cookies from an
    // earlier session. Clearing both first means a failed or restarted
    // beginLogin starts clean when fetching the login page and CAPTCHA.
    _pendingLogins.remove(accountId);
    transport.jars.remove(accountId);

    final response = await transport.get(accountId, CullinanPaths.login);

    // The portal rotates its public key on every render of the login page, so
    // the flag and the key are read from the same response as the viewstate.
    // The key is parsed here, before the CAPTCHA is fetched, so a page without
    // a usable key fails before the student is asked to read an image.
    final secureLogin =
        textareaValue(response.body, 'loginSecurtxt').toLowerCase() == 'true';

    PortalRsaKey? publicKey;
    if (secureLogin) {
      final pem = textareaValue(response.body, 'publicKeytxt');
      if (pem.isEmpty) {
        throw const PortalUnreachableException(
          'کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.',
        );
      }
      try {
        publicKey = PortalRsaKey.fromPem(pem);
      } catch (_) {
        throw const PortalUnreachableException(
          'کلید امنیتی ورود از سامانه معتبر نبود. دوباره تلاش کنید.',
        );
      }
    }

    // The challenge must be fetched in the same session, immediately before the
    // POST: the session holds one challenge, so a second fetch would replace
    // the one the student is about to read.
    final captchaBytes = await transport.getBytes(
      accountId,
      CullinanPaths.captcha,
    );

    // The session id the challenge is bound to.
    //
    // The portal mints a new `ASP.NET_SessionId` every time it renders the
    // login page, and the CAPTCHA endpoint sets no cookie of its own — so the
    // challenge lives in the session that was current when the image was
    // fetched. Any other request in between replaces that session, and the
    // portal then refuses a correct answer. Verified live 2026-10-21.
    final sessionId = transport.jars
        .jarFor(accountId)
        .cookies['ASP.NET_SessionId'];

    _pendingLogins[accountId] = _PendingLogin(
      viewState: hiddenFieldValue(response.body, '__VIEWSTATE'),
      viewStateGenerator: hiddenFieldValue(
        response.body,
        '__VIEWSTATEGENERATOR',
      ),
      sessionId: sessionId,
      secureLogin: secureLogin,
      publicKey: publicKey,
    );

    return LoginChallenge(
      imageBytes: captchaBytes,
      kind: ChallengeKind.digits4,
      sessionId: sessionId,
    );
  }

  Future<Session> completeLogin({
    required String username,
    required String password,
    LoginChallengeResponse? challenge,
  }) async {
    final result = await completeLoginWithGate(
      username: username,
      password: password,
      challenge: challenge,
    );
    return result.session;
  }

  /// Completes login and reports whether the portal immediately redirected the
  /// fresh session to `MyMessage.aspx` for unread announcements.
  Future<({Session session, String? messageGateHtml})> completeLoginWithGate({
    required String username,
    required String password,
    LoginChallengeResponse? challenge,
  }) async {
    final accountId = username;
    final pendingLogin = _pendingLogins.remove(accountId);
    if (pendingLogin == null) {
      // Without the page's state there is no way to tell whether the portal
      // wants ciphertext or plaintext, and sending either is a guess.
      throw const PortalUnreachableException(
        'نشست ورود پیدا نشد. دوباره تلاش کنید.',
      );
    }

    // The answer must be posted in the session that holds the challenge.
    //
    // The student may have taken minutes to read four digits, and the app may
    // have read the portal in the meantime — and a read of the login page
    // replaces the session the challenge lives in. So the session the answer
    // names is restored before the POST, and the answer is judged against the
    // challenge the student actually read.
    final sessionId = challenge?.sessionId ?? pendingLogin.sessionId;
    if (sessionId != null) {
      transport.jars
          .jarFor(accountId)
          .setCookie('ASP.NET_SessionId=$sessionId');
    }

    final body = <String, String>{
      // The viewstate must accompany the answer: it is what ties the POST to
      // the page and session the challenge was issued against.
      '__VIEWSTATE': pendingLogin.viewState,
      '__VIEWSTATEGENERATOR': pendingLogin.viewStateGenerator,
      '__VIEWSTATEENCRYPTED': '',
      '__EVENTTARGET': '',
      '__EVENTARGUMENT': '',
      'btnLogin': 'ورود سمت سرور ',
    };
    if (pendingLogin.secureLogin) {
      final key = pendingLogin.publicKey;
      if (key == null) {
        throw const PortalUnreachableException(
          'کلید امنیتی ورود از سامانه دریافت نشد. دوباره تلاش کنید.',
        );
      }
      if (!key.canEncrypt(username) || !key.canEncrypt(password)) {
        // The portal's credentials are far below this limit in practice, but a
        // pasted password can exceed the RSA block. Report it as a credential
        // problem with a clear message instead of a generic network error, and
        // never fall back to plaintext.
        throw const LoginRejectedException(
          'طول نام کاربری یا گذرواژه برای ورود امن بیش از حد مجاز است.',
        );
      }
      body['txtUsername'] = key.encrypt(username);
      body['txtPassword'] = key.encrypt(password);
    } else {
      body['txtUsername'] = username;
      body['txtPassword'] = password;
    }
    if (challenge != null) body['txtCaptcha'] = challenge.answer;

    final response = await transport.post(
      accountId,
      CullinanPaths.login,
      body: body,
    );

    // A failed login re-renders the login page with an error label. A
    // successful login ends up on the reservation hub, because the transport
    // follows the portal's 302.
    final error = labelText(response.body, 'lblLoginError');
    if (response.looksLikeLoginPage || error != null) {
      throw LoginRejectedException(error ?? 'ورود ناموفق بود.');
    }

    final jar = transport.jars.jarFor(accountId);
    final session = Session(
      account: accountId,
      cookies: jar.cookies,
      establishedAt: now,
    );
    final gateHtml = CullinanForms.isMessageGateResponse(response)
        ? response.body
        : null;
    return (session: session, messageGateHtml: gateHtml);
  }

  Future<Session> refresh(Session session) async {
    // A session refresh is a cheap authenticated GET: if the portal still
    // recognises the cookies it serves the page, and if not it bounces to the
    // login form.
    applySession(session);
    final response = await transport.get(
      session.account,
      CullinanPaths.reservation,
    );
    if (response.looksLikeLoginPage) {
      throw const LoginRejectedException('نشست منقضی شده است.');
    }
    CullinanForms.rejectIfMessageLocked(response);
    final jar = transport.jars.jarFor(session.account);
    return Session(
      account: session.account,
      cookies: jar.cookies,
      establishedAt: session.establishedAt,
    );
  }

  Future<void> logout(Session session) async {
    applySession(session);
    // The portal exposes logout as a postback to a `ctl00$logout` event target.
    final page = await transport.get(
      session.account,
      CullinanPaths.reservation,
    );
    await transport.post(
      session.account,
      CullinanPaths.reservation,
      body: {
        '__VIEWSTATE': hiddenFieldValue(page.body, '__VIEWSTATE'),
        '__VIEWSTATEGENERATOR': hiddenFieldValue(
          page.body,
          '__VIEWSTATEGENERATOR',
        ),
        '__EVENTTARGET': 'ctl00\$logout',
        '__EVENTARGUMENT': '',
      },
    );
    transport.jars.remove(session.account);
  }

  Future<DateTime> fetchServerTime(Session session) async {
    applySession(session);
    // The `Date` header is authoritative and needs no page of its own.
    final response = await transport.get(
      session.account,
      CullinanPaths.reservation,
    );
    final serverDate = response.serverDateUtc;
    if (serverDate == null) {
      throw const PortalUnreachableException('سرور زمان را برنگرداند.');
    }
    return serverDate;
  }
}

/// The state captured between fetching a challenge and answering it.
class _PendingLogin {
  const _PendingLogin({
    required this.viewState,
    required this.viewStateGenerator,
    this.sessionId,
    this.secureLogin = false,
    this.publicKey,
  });

  final String viewState;
  final String viewStateGenerator;

  /// Whether the login page asked for RSA-encrypted credentials.
  final bool secureLogin;

  /// The key parsed from the same page, when [secureLogin] is true.
  final PortalRsaKey? publicKey;

  /// The session the challenge was fetched in.
  ///
  /// The challenge lives in this session, so the answer has to be posted in
  /// it — even if something else has read the login page since.
  final String? sessionId;
}
