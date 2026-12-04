import '../protocol/errors.dart';
import 'authenticator.dart';

/// Accepts `dev:<uid>` tokens (uid: 1–128 of `[A-Za-z0-9_-]`). For tests
/// and local development only: construction fails when [env] looks like a
/// production deployment (`K_SERVICE` set, or `PRODUCTION=1`).
class DevAuthenticator implements Authenticator {
  DevAuthenticator({Map<String, String> env = const {}}) {
    if (env.containsKey('K_SERVICE') || env['PRODUCTION'] == '1') {
      throw StateError('Dev auth is not allowed in production.');
    }
  }

  static final RegExp _uid = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  @override
  Future<AuthedUser> verify(String token) async {
    if (!token.startsWith('dev:')) {
      throw const AuthException(ErrorCode.unauthenticated, 'Bad token.');
    }
    final uid = token.substring(4);
    if (!_uid.hasMatch(uid)) {
      throw const AuthException(ErrorCode.unauthenticated, 'Bad token.');
    }
    return AuthedUser(uid: uid, provider: 'dev');
  }
}
