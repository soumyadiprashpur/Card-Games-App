import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../persistence/saved_match.dart';
import 'providers.dart';

class GameSession {
  const GameSession({this.match, this.busy = false});

  /// The current offline match, or `null` if none has been started.
  final SavedMatch? match;

  /// True while a move is being saved; input is ignored meanwhile.
  final bool busy;

  bool get inProgress => match != null && match!.state.phase != Phase.matchEnd;
}

/// Runs an offline match: applies moves, saves each move together with the
/// resulting state *before* showing it, and drives the bots.
class GameController extends Notifier<GameSession> {
  int _pumpToken = 0;

  @override
  GameSession build() {
    ref.onDispose(() => _pumpToken++);
    final initial = ref.read(initialMatchProvider);
    if (initial != null) Future.microtask(_pump);
    return GameSession(match: initial);
  }

  Future<void> newMatch(Difficulty difficulty, {int? seed}) async {
    _pumpToken++; // stop bots of any previous match
    final matchSeed =
        seed ?? DateTime.now().microsecondsSinceEpoch & 0x3FFFFFFFFFFF;
    final firstDealer = Rng.derive([matchSeed, 0xD]).nextInt(4);
    final m = SavedMatch(
      state: Engine.newMatch(matchSeed: matchSeed, firstDealer: firstDealer),
      log: const [],
      acknowledgedHand: 0,
      difficulty: difficulty,
      humanSeat: Seats.south,
      statsRecorded: false,
    );
    await ref.read(localStoreProvider).saveMatch(m);
    state = GameSession(match: m);
    _pump();
  }

  /// Plays a move for the human. Returns `null` if accepted, otherwise why not.
  Future<String?> play(Move move) async {
    final m = state.match;
    if (m == null) return 'No match in progress.';
    if (state.busy) return 'Please wait.';
    if (m.awaitingHandAck) return 'Continue past the hand result first.';
    final s = m.state;
    if (s.turn != m.humanSeat) return 'It is not your turn.';
    final error = await _commit(
      m,
      GameAction(
        seat: m.humanSeat,
        move: move,
        actionId: 'h-${s.stateVersion}',
        expectedVersion: s.stateVersion,
      ),
    );
    if (error == null) _pump();
    return error;
  }

  /// Dismisses the Hand Result screen; bots resume only after this is saved.
  Future<void> acknowledgeHand() async {
    final m = state.match;
    if (m == null || !m.awaitingHandAck) return;
    final next = m.copyWith(
      acknowledgedHand: m.state.lastHandResult!.handNumber,
    );
    await ref.read(localStoreProvider).saveMatch(next);
    state = GameSession(match: next);
    _pump();
  }

  /// Whether the Skip button may be shown now (RULES.md §10).
  bool get canSkip {
    final m = state.match;
    return m != null && !m.awaitingHandAck && Engine.canSkip(m.state);
  }

  /// Fast-forwards the current hand: every remaining move (including the
  /// human's, chosen by the Hard bot) is played and saved with no delay.
  Future<void> skipToHandEnd() async {
    final start = state.match;
    if (start == null || !canSkip || state.busy) return;
    _pumpToken++; // pause the normal bot loop
    final hand = start.state.handNumber;
    while (true) {
      final m = state.match;
      if (m == null || !ref.mounted) return;
      final s = m.state;
      if (s.handNumber != hand || s.phase != Phase.play) break;
      final bot = s.turn == m.humanSeat
          ? const HardBot()
          : m.difficulty.botFor(s.turn!, m.humanSeat);
      final action = await ref.read(botThinkerProvider)(s, bot);
      if (!ref.mounted || !identical(state.match, m)) return;
      final error = await _commit(m, action);
      if (error != null) break;
    }
    _pump();
  }

  Future<void> abandonMatch() async {
    _pumpToken++;
    await ref.read(localStoreProvider).clearMatch();
    state = const GameSession();
  }

  Future<String?> _commit(SavedMatch m, GameAction action) async {
    final r = Engine.apply(m.state, action);
    if (r is Rejected) return r.reason;
    final newState = (r as Accepted).state;
    final matchJustEnded = newState.phase == Phase.matchEnd && !m.statsRecorded;
    final next = m.copyWith(
      state: newState,
      log: [...m.log, action],
      statsRecorded: m.statsRecorded || matchJustEnded,
    );
    state = GameSession(match: m, busy: true);
    // Move and snapshot are written together before the move is shown.
    await ref.read(localStoreProvider).saveMatch(next);
    if (!ref.mounted) return null;
    state = GameSession(match: next);
    await _recordStats(m, next, matchJustEnded);
    return null;
  }

  Future<void> _recordStats(
    SavedMatch prev,
    SavedMatch next,
    bool matchEnded,
  ) async {
    final result = next.state.lastHandResult;
    final handFinished =
        result != null &&
        result != prev.state.lastHandResult &&
        !result.thrownIn;
    if (!handFinished && !matchEnded) return;
    final myTeam = Seats.team(next.humanSeat);
    var stats = ref.read(statsProvider);
    if (handFinished && Seats.team(result.bidder!) == myTeam) {
      stats = stats.recordContract(made: result.scoreChange! > 0);
    }
    if (matchEnded) {
      stats = stats.recordMatch(won: next.state.winnerTeam == myTeam);
    }
    await ref.read(statsProvider.notifier).replace(stats);
  }

  /// Plays bot turns until it is the human's turn, a hand result is waiting,
  /// or the match ends. Starting a new pump cancels any older one.
  Future<void> _pump() async {
    final token = ++_pumpToken;
    while (true) {
      final m = state.match;
      if (m == null || token != _pumpToken) return;
      final s = m.state;
      if (s.phase == Phase.matchEnd ||
          m.awaitingHandAck ||
          s.turn == m.humanSeat) {
        return;
      }
      // Leave time for the finished trick to fly to its winner, and for the
      // reveal banner to be read after trump was shown.
      final afterTrick =
          s.phase == Phase.play &&
          s.currentTrick.isEmpty &&
          s.completedTricks.isNotEmpty;
      await Future<void>.delayed(
        ref.read(botDelayProvider) +
            (afterTrick ? ref.read(trickPauseProvider) : Duration.zero) +
            (justRevealed(m) ? ref.read(revealPauseProvider) : Duration.zero),
      );
      if (!ref.mounted || token != _pumpToken) return;
      final current = state.match;
      if (current == null || !identical(current, m)) continue;
      final cs = current.state;
      final action = await ref.read(botThinkerProvider)(
        cs,
        current.difficulty.botFor(cs.turn!, current.humanSeat),
      );
      if (!ref.mounted || token != _pumpToken) return;
      if (!identical(state.match, current)) continue;
      await _commit(current, action);
    }
  }
}

/// True if the last move in [m] revealed trump (a call, or the bidder's
/// forced 7th-card play).
bool justRevealed(SavedMatch m) {
  final s = m.state;
  if (!s.trumpRevealed || m.log.isEmpty || s.phase != Phase.play) return false;
  final last = m.log.last;
  if (last.move is CallRevealMove) return true;
  final move = last.move;
  return s.revealForced &&
      move is PlayCardMove &&
      last.seat == s.bidder &&
      move.card == s.revealedTrumpCard;
}

final gameProvider = NotifierProvider<GameController, GameSession>(
  GameController.new,
);
