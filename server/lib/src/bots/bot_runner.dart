import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart';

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

/// One poker bot decision request ([state] is server-only, like
/// [BotJob.state]).
class PokerBotJob {
  const PokerBotJob({
    required this.roomId,
    required this.state,
    required this.seat,
    required this.difficulty,
  });
  final String roomId;
  final PokerState state;

  /// Always `state.turn`.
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

  /// The poker move for [job]'s seat. Deterministic like [decide]
  /// (`pokerBotAction`: randomness from the match seed, version and seat).
  Future<PokerMove> decidePoker(PokerBotJob job);

  Future<void> close();
}

/// The poker bot that plays [d]: Easy = EasyPokerBot, Hard = HardPokerBot.
PokerBot defaultPokerBotFor(BotDifficulty d) =>
    d == BotDifficulty.easy ? const EasyPokerBot() : const HardPokerBot();

/// The bot that plays [d]: Easy = MediumBot, Hard = HardBot (server.md §6).
Bot defaultBotFor(BotDifficulty d) =>
    d == BotDifficulty.easy ? const MediumBot() : const HardBot();

/// Runs the bot on the calling isolate.
class InlineBotRunner implements BotRunner {
  InlineBotRunner({
    Bot Function(BotDifficulty)? botFor,
    PokerBot Function(BotDifficulty)? pokerBotFor,
  })  : botFor = botFor ?? defaultBotFor,
        pokerBotFor = pokerBotFor ?? defaultPokerBotFor;

  final Bot Function(BotDifficulty) botFor;
  final PokerBot Function(BotDifficulty) pokerBotFor;
  int decisions = 0;

  @override
  Future<PokerMove> decidePoker(PokerBotJob job) async {
    if (job.state.turn != job.seat) {
      throw StateError('Bot asked to move for a seat not on turn.');
    }
    decisions++;
    return pokerBotAction(job.state, pokerBotFor(job.difficulty)).move;
  }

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
