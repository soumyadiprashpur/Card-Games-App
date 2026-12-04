import 'package:engine_29/engine_29.dart';

import '../protocol/client_messages.dart' show BotDifficulty;

/// One bot decision request. [state] is server-only data; a runner must
/// never send it anywhere but a bot.
class BotJob {
  const BotJob({
    required this.roomId,
    required this.state,
    required this.seat,
    required this.difficulty,
  });
  final String roomId;
  final MatchState state;

  /// The seat to move for; always `state.turn`.
  final int seat;
  final BotDifficulty difficulty;
}

/// Computes bot moves (server.md §6). The room actor calls [decide] outside
/// its mailbox and applies the result only if the room's version and the
/// seat's control are unchanged, so a runner may be slow or concurrent.
///
/// Implementations: [InlineBotRunner] (now). Later: an isolate pool with a
/// time budget and a MediumBot fallback (same interface).
abstract interface class BotRunner {
  /// Must be deterministic for a given job (it uses `botAction`, whose
  /// randomness comes from the match seed, version and seat).
  Future<Move> decide(BotJob job);

  Future<void> close();
}

/// The bot that plays [d]: Easy = MediumBot, Hard = HardBot (server.md §6).
Bot defaultBotFor(BotDifficulty d) =>
    d == BotDifficulty.easy ? const MediumBot() : const HardBot();

/// Runs the bot on the calling isolate.
class InlineBotRunner implements BotRunner {
  InlineBotRunner({Bot Function(BotDifficulty)? botFor})
      : botFor = botFor ?? defaultBotFor;

  final Bot Function(BotDifficulty) botFor;
  int decisions = 0;

  @override
  Future<Move> decide(BotJob job) async {
    if (job.state.turn != job.seat) {
      throw StateError('Bot asked to move for a seat not on turn.');
    }
    decisions++;
    return botAction(job.state, botFor(job.difficulty)).move;
  }

  @override
  Future<void> close() async {}
}
