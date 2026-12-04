import 'dart:math';

/// Random identifiers for rooms and matches. Production passes
/// `Random.secure()`; tests pass a seeded `Random` for determinism.
///
/// Uniqueness of codes among open rooms is enforced by the registry
/// (in-memory index + store check + [CodeTakenException] retry).
class IdGenerator {
  IdGenerator(this.rng);

  final Random rng;

  static const String _base32 = 'abcdefghijklmnopqrstuvwxyz234567';

  /// 6 digits, `000000`–`999999`.
  String roomCode() => rng.nextInt(1000000).toString().padLeft(6, '0');

  /// `r_` + 20 base32 chars (100 bits): unguessable, used for resume.
  String roomId() {
    final b = StringBuffer('r_');
    for (var i = 0; i < 20; i++) {
      b.write(_base32[rng.nextInt(32)]);
    }
    return b.toString();
  }

  /// A 32-bit match seed (never sent to clients).
  int matchSeed() => rng.nextInt(1 << 32);

  /// The first dealer of a room's first match.
  int firstDealer() => rng.nextInt(4);

  /// Bot pacing jitter in `[0, maxMs]`.
  int jitterMs(int maxMs) => maxMs <= 0 ? 0 : rng.nextInt(maxMs + 1);
}

/// Picks a code not rejected by [isTaken], trying at most [attempts] times.
/// Returns null if every attempt collided (caller answers `server_full`).
Future<String?> pickFreeCode(
  IdGenerator ids,
  Future<bool> Function(String code) isTaken, {
  int attempts = 50,
}) async {
  for (var i = 0; i < attempts; i++) {
    final code = ids.roomCode();
    if (!await isTaken(code)) return code;
  }
  return null;
}
