import '../protocol/errors.dart';

/// A verified identity. [uid] is server-side only: it is never sent to
/// other players (they see room-scoped `playerId`s).
class AuthedUser {
  const AuthedUser({required this.uid, this.provider = 'unknown'});
  final String uid;
  final String provider;
  @override
  String toString() => 'AuthedUser(${uid.hashCode})';
}

/// Thrown by [Authenticator.verify]. [code] is `unauthenticated` or
/// `token_expired`.
class AuthException implements Exception {
  const AuthException(this.code, this.message);
  final ErrorCode code;
  final String message;
  @override
  String toString() => 'AuthException(${code.wire}: $message)';
}

/// Verifies the token sent in `hello` (server.md §7). Implementations:
/// [DevAuthenticator] (local/tests) and, later, a Firebase ID-token
/// verifier or server-issued guest tokens (PLAN-friends §0, decided at D1).
abstract interface class Authenticator {
  /// Returns the user or throws [AuthException]. Must never log the token.
  Future<AuthedUser> verify(String token);
}
