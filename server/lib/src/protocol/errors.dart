/// Error and reject codes of protocol v1 (server.md §4.7). The wire value is
/// [wire] (snake_case).
enum ErrorCode {
  badRequest('bad_request', false),
  unauthenticated('unauthenticated', false),
  tokenExpired('token_expired', true),
  upgradeRequired('upgrade_required', false),
  rateLimited('rate_limited', true),
  roomNotFound('room_not_found', false),
  roomFull('room_full', false),
  roomInProgress('room_in_progress', false),
  alreadyInRoom('already_in_room', false),
  notHost('not_host', false),
  notInRoom('not_in_room', false),
  seatTaken('seat_taken', false),
  notReady('not_ready', false),
  staleVersion('stale_version', false),
  notYourTurn('not_your_turn', false),
  illegalMove('illegal_move', false),
  matchOver('match_over', false),
  seatBotControlled('seat_bot_controlled', false),
  roomMoved('room_moved', true),
  roomBusy('room_busy', true),
  storageUnavailable('storage_unavailable', true),
  serverFull('server_full', true),
  internal('internal', true);

  const ErrorCode(this.wire, this.retryable);

  final String wire;

  /// Default `retryable` flag sent with this code.
  final bool retryable;

  static ErrorCode fromWire(String wire) => values.firstWhere(
        (c) => c.wire == wire,
        orElse: () => throw FormatException('Unknown error code: $wire'),
      );
}

/// Thrown by message parsing and by command handlers; the caller turns it
/// into an `error` (or `actionResult`) message.
class ProtocolException implements Exception {
  const ProtocolException(this.code, this.message, {this.roomId});
  final ErrorCode code;
  final String message;

  /// Set for `already_in_room`.
  final String? roomId;

  @override
  String toString() => 'ProtocolException(${code.wire}: $message)';
}
