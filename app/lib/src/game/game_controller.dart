import 'dart:async';
import 'dart:io' show IOException;

import 'package:engine_29/engine_29.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../persistence/saved_match.dart';
import 'providers.dart';

const Object _keep = Object();

class GameSession {
  const GameSession({
    this.match,
    this.busy = false,
    this.collectingState,
    this.error,
  });

  /// The current offline match, or `null` if none has been started.
  final SavedMatch? match;

  /// True while the controller is saving a human action, starting a match,
  /// or skipping to the end of a hand. Human input is refused meanwhile
  /// (bot moves in the normal loop don't set it for long: only while saved).
  final bool busy;

  /// State to display during a trick collection, before the next turn or
  /// hand result is shown. The saved match has already advanced.
  final MatchState? collectingState;

  /// Why play stopped (a failed save or bot), or `null`. Cleared by the next
  /// successful move or by [GameController.retry].
  final String? error;

  bool get inProgress => match != null && match!.state.phase != Phase.matchEnd;

  /// Whether there is something to go back to on the table: a match in
  /// progress, or a finished match whose final result hasn't been seen.
  bool get resumable => match != null && (inProgress || match!.awaitingHandAck);

  /// Copies this session. Pass `null` explicitly to clear [match],
  /// [collectingState] or [error]; omitted fields are kept.
  GameSession copyWith({
    Object? match = _keep,
    bool? busy,
    Object? collectingState = _keep,
    Object? error = _keep,
  }) => GameSession(
    match: identical(match, _keep) ? this.match : match as SavedMatch?,
    busy: busy ?? this.busy,
    collectingState: identical(collectingState, _keep)
        ? this.collectingState
        : collectingState as MatchState?,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

/// Runs an offline match: applies moves, saves each move together with the
/// resulting state *before* showing it, and drives the bots.
class GameController extends Notifier<GameSession> {
  /// Bumped to stop the running bot loop (or Skip): a new loop, a new match,
  /// or disposal.
  int _pumpToken = 0;

  /// The next bot's move delay, started together with a trick collection so
  /// the two overlap (the wait is the longer of them, not their sum). Only
  /// used by the bot loop if the match is still [_earlyDelayFor].
  Future<void>? _earlyDelay;
  SavedMatch? _earlyDelayFor;

  /// Bots wait while the app is in the background or the table isn't shown.
  bool _paused = false;

  /// True while [newMatch] runs; every other action is refused meanwhile.
  bool _starting = false;

  /// The match save in progress (never throws), so a new match is written
  /// only after it.
  Future<void> _inFlight = Future<void>.value();

  int _active = 0;
  Completer<void>? _idle;

  @override
  GameSession build() {
    ref.onDispose(() {
      _pumpToken++;
      _idle?.complete();
      _idle = null;
    });
    final initial = ref.read(initialMatchProvider);
    if (initial != null) {
      Future.microtask(() async {
        if (!ref.mounted) return;
        // Finish a stats update cut short by an app kill.
        unawaited(_recordStats(initial));
        _pump();
      });
    }
    return GameSession(match: initial);
  }

  /// Completes when no action, bot loop or save is running (for tests).
  @visibleForTesting
  Future<void> get idle => _active == 0
      ? Future<void>.value()
      : (_idle ??= Completer<void>()).future;

  /// Whether no action, bot loop or save is running (for tests).
  @visibleForTesting
  bool get isIdle => _active == 0;

  bool get _locked => state.busy || _starting || state.collectingState != null;

  Future<void> newMatch(Difficulty difficulty, {int? seed}) => _track(() async {
    if (_starting) return; // a double tap on Play again / New match
    _starting = true;
    _pumpToken++; // stop bots of any previous match
    state = GameSession(match: state.match, busy: true);
    try {
      // A move of the old match may still be saving; let it land first so it
      // can't overwrite the new match on disk.
      await _inFlight;
      if (!ref.mounted) return;
      state = GameSession(match: state.match, busy: true);
      final previous = state.match;
      if (previous != null && !await _recordStats(previous)) {
        throw const _WriteFailed('the previous match statistics');
      }
      if (!ref.mounted) return;
      final matchSeed =
          seed ??
          ref.read(matchSeedProvider) ??
          DateTime.now().microsecondsSinceEpoch & 0x3FFFFFFFFFFF;
      final firstDealer = Rng.derive([matchSeed, 0xD]).nextInt(4);
      final m = SavedMatch(
        state: Engine.newMatch(matchSeed: matchSeed, firstDealer: firstDealer),
        log: const [],
        acknowledgedHand: 0,
        difficulty: difficulty,
        humanSeat: Seats.south,
        statsRecorded: false,
        matchId: DateTime.now().microsecondsSinceEpoch,
      );
      await _save(m);
      if (!ref.mounted) return;
      state = GameSession(match: m);
    } catch (e, st) {
      if (ref.mounted) {
        state = GameSession(
          match: state.match,
          error: _describe('Could not start a new match', e, st),
        );
      }
      return;
    } finally {
      _starting = false;
    }
    _pump();
  });

  /// Plays a move for the human. Returns `null` if accepted, otherwise why not.
  Future<String?> play(Move move) => _track(() async {
    final m = state.match;
    if (m == null) return 'No match in progress.';
    if (_locked) return 'Please wait.';
    if (m.awaitingHandAck) return 'Continue past the hand result first.';
    final s = m.state;
    if (s.turn != m.humanSeat) return 'It is not your turn.';
    try {
      final rejected = await _commit(
        m,
        GameAction(
          seat: m.humanSeat,
          move: move,
          actionId: 'h-${s.stateVersion}',
          expectedVersion: s.stateVersion,
        ),
      );
      if (rejected != null) return rejected;
    } catch (e, st) {
      return _fail(m, 'Could not save your move', e, st);
    }
    _pump();
    return null;
  });

  /// Dismisses the Hand Result screen; bots resume only after this is saved.
  Future<void> acknowledgeHand() => _track(() async {
    final m = state.match;
    if (m == null || !m.awaitingHandAck || _locked) return;
    final next = m.copyWith(
      acknowledgedHand: m.state.lastHandResult!.handNumber,
    );
    state = GameSession(match: m, busy: true, error: state.error);
    try {
      if (!await _recordStats(m)) {
        _fail(
          m,
          'Could not save game statistics',
          const _WriteFailed('the statistics file'),
        );
        return;
      }
      if (!ref.mounted || _starting || !identical(state.match, m)) return;
      await _save(next);
    } catch (e, st) {
      _fail(m, 'Could not save', e, st);
      return;
    }
    if (!ref.mounted || !identical(state.match, m)) return;
    state = GameSession(match: next, busy: _starting);
    _pump();
  });

  /// Clears [GameSession.error] and resumes: if the hand result is waiting to
  /// be acknowledged (its save failed), tries that again; otherwise starts the
  /// bots again.
  Future<void> retry() async {
    if (!ref.mounted || state.error == null) return;
    state = state.copyWith(error: null);
    if (state.match?.awaitingHandAck ?? false) {
      await acknowledgeHand();
    } else {
      _pump();
    }
  }

  /// Dismisses [GameSession.error] without resuming play (e.g. after the
  /// error was shown elsewhere, such as Home's SnackBar for a failed new
  /// match). Bots resume the next time the table is shown
  /// ([setPaused] with `false`) or the player acts.
  void clearError() {
    if (!ref.mounted || state.error == null) return;
    state = state.copyWith(error: null);
  }

  /// Stops bot moves while [paused] (app in the background, or the table not
  /// shown). A move already being saved still finishes; Skip, which the
  /// player asked for, keeps going.
  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (!paused && ref.mounted) _pump();
  }

  /// Whether the Skip button may be shown now (RULES.md §10).
  bool get canSkip {
    final m = state.match;
    return m != null &&
        !_locked &&
        !m.awaitingHandAck &&
        Engine.canSkip(m.state);
  }

  /// Fast-forwards the current hand: every remaining move (including the
  /// human's, chosen by the Hard bot) is played and saved with no delay.
  Future<void> skipToHandEnd() => _track(() async {
    final start = state.match;
    if (start == null || !canSkip) return;
    final token = ++_pumpToken; // pause the normal bot loop
    final hand = start.state.handNumber;
    state = GameSession(match: start, busy: true);
    try {
      while (ref.mounted && token == _pumpToken) {
        final m = state.match;
        if (m == null ||
            m.state.handNumber != hand ||
            m.state.phase != Phase.play) {
          break;
        }
        final s = m.state;
        final bot = s.turn == m.humanSeat
            ? const HardBot()
            : m.difficulty.botFor(s.turn!, m.humanSeat);
        final GameAction action;
        try {
          action = await _think(s, bot);
        } catch (e, st) {
          _fail(m, 'A bot could not choose a move', e, st);
          break;
        }
        if (!ref.mounted || token != _pumpToken || !identical(state.match, m)) {
          return;
        }
        try {
          final rejected = await _commit(m, action, fastForwarding: true);
          if (rejected != null) {
            _fail(m, 'A move was refused', rejected);
            break;
          }
        } catch (e, st) {
          _fail(m, 'Could not save', e, st);
          break;
        }
      }
    } finally {
      // Only the owner of the token may unlock: a new match takes over.
      if (ref.mounted && token == _pumpToken) {
        state = state.copyWith(busy: false);
        _pump();
      }
    }
  });

  Future<T> _track<T>(Future<T> Function() body) async {
    _active++;
    try {
      return await body();
    } finally {
      if (--_active == 0) {
        final idle = _idle;
        _idle = null;
        idle?.complete();
      }
    }
  }

  Future<GameAction> _think(MatchState s, Bot bot) =>
      ref.read(botThinkerProvider)(s, bot);

  Future<void> _save(SavedMatch next) {
    final saving = ref.read(localStoreProvider).saveMatch(next);
    _inFlight = saving.then<void>((_) {}, onError: (Object _) {});
    return saving;
  }

  /// Logs the details of [e] and returns a short message for the player
  /// (no raw exception text).
  static String _describe(String what, Object e, [StackTrace? st]) {
    debugPrint('$what: $e${st == null ? '' : '\n$st'}');
    return friendlyError(what, e);
  }

  /// Stops play with an error (if [m] is still the current match) and
  /// returns the message.
  String _fail(SavedMatch m, String what, Object e, [StackTrace? st]) {
    final message = _describe(what, e, st);
    if (ref.mounted && !_starting && identical(state.match, m)) {
      state = GameSession(match: m, error: message);
    }
    return message;
  }

  /// Applies [action] to [m] and saves the result before showing it.
  /// Returns the engine's reason if the move is rejected; throws if saving
  /// fails (the match then stays at [m]).
  Future<String?> _commit(
    SavedMatch m,
    GameAction action, {
    bool fastForwarding = false,
  }) async {
    final r = Engine.apply(m.state, action);
    if (r is Rejected) return r.reason;
    final newState = (r as Accepted).state;
    var next = m.copyWith(
      state: newState,
      log: [...m.log, action],
      statsRecorded: m.statsRecorded || newState.phase == Phase.matchEnd,
    );
    final result = newState.lastHandResult;
    final newResult =
        result != null &&
        result.handNumber != m.state.lastHandResult?.handNumber;
    if (newResult && _statsChange(next) != null) {
      next = next.copyWith(statsKey: _statsKey(next, result));
    }
    state = GameSession(match: m, busy: true, error: state.error);
    // Move and snapshot are written together before the move is shown.
    await _save(next);
    // A new match took over meanwhile: drop this result.
    if (!ref.mounted || !identical(state.match, m)) return null;
    final pause = ref.read(trickPauseProvider);
    final move = action.move;
    final collecting =
        !_starting &&
            !fastForwarding &&
            pause > Duration.zero &&
            move is PlayCardMove &&
            m.state.currentTrick.length == 3
        ? _collectionState(m.state, next.state, action.seat, move.card)
        : null;
    state = GameSession(
      match: next,
      busy: _starting || fastForwarding,
      collectingState: collecting,
    );
    final collectionDelay = collecting == null
        ? null
        : Future<void>.delayed(pause);
    if (collecting != null) {
      // The next bot's delay runs during the collection, not after it.
      _earlyDelay = Future<void>.delayed(ref.read(botDelayProvider));
      _earlyDelayFor = next;
    }
    if (newResult) await _recordStats(next);
    if (collectionDelay != null) {
      await collectionDelay;
      if (ref.mounted && identical(state.match, next)) {
        state = GameSession(match: next, busy: _starting);
      }
    }
    return null;
  }

  /// The engine deals the next hand as part of scoring. Recreate the final
  /// public trick for the animation when it is gone from that saved state.
  MatchState _collectionState(
    MatchState before,
    MatchState after,
    int seat,
    Card card,
  ) {
    if (before.handNumber == after.handNumber) {
      return after.phase == Phase.play
          ? after
          : (after.toDraft()..phase = Phase.play).build();
    }
    final result = after.lastHandResult!;
    final cards = [...before.currentTrick, PlayedCard(seat, card)];
    final winner =
        cards[trickWinnerIndex([
              for (final play in cards) play.card,
            ], activeTrump: result.trumpRevealed ? result.trumpSuit : null)]
            .seat;
    final forcedReveal = !before.trumpRevealed && result.trumpRevealed;
    final presentation = before.toDraft()
      ..stateVersion = after.stateVersion
      ..turn = null
      ..hands = [[], [], [], []]
      ..currentTrick = []
      ..completedTricks.add(
        CompletedTrick(
          cards: cards,
          winner: winner,
          points: cards.fold(0, (sum, play) => sum + play.card.points),
        ),
      )
      ..trumpRevealed = result.trumpRevealed
      ..cardPoints = result.cardPoints!;
    if (forcedReveal) {
      presentation
        ..faceDown = null
        ..revealedTrumpCard = card
        ..revealedBy = seat
        ..revealTrick = before.trickNumber
        ..revealForced = true;
    }
    return presentation.build();
  }

  static String _statsKey(SavedMatch m, HandResult r) =>
      '${m.matchId ?? m.state.matchSeed}:${r.handNumber}';

  /// The stats change caused by [m]'s latest hand result (and the match end,
  /// if it ended), or `null` if nothing is counted.
  LocalStatsChange? _statsChange(SavedMatch m) {
    final r = m.state.lastHandResult;
    if (r == null) return null;
    final myTeam = Seats.team(m.humanSeat);
    final contract = !r.thrownIn && Seats.team(r.bidder!) == myTeam
        ? r.scoreChange! > 0
        : null;
    final matchWon = m.state.phase == Phase.matchEnd
        ? m.state.winnerTeam == myTeam
        : null;
    if (contract == null && matchWon == null) return null;
    return (contractMade: contract, matchWon: matchWon);
  }

  /// Saves [m]'s pending stats event unless it is already on disk. Safe to
  /// call again on resume or after a failed write.
  Future<bool> _recordStats(SavedMatch m) async {
    final key = m.statsKey;
    final r = m.state.lastHandResult;
    if (key == null || r == null || key != _statsKey(m, r)) return true;
    final change = _statsChange(m);
    if (change == null) return true;
    return ref.read(statsProvider.notifier).recordOnce(key, (stats) {
      var next = stats;
      if (change.contractMade != null) {
        next = next.recordContract(made: change.contractMade!);
      }
      if (change.matchWon != null) {
        next = next.recordMatch(won: change.matchWon!);
      }
      return next;
    });
  }

  /// Starts the bot loop unless something else holds the table. Starting a
  /// new loop cancels any older one.
  void _pump() {
    if (!ref.mounted ||
        _paused ||
        _starting ||
        state.busy ||
        state.collectingState != null ||
        state.error != null) {
      return;
    }
    final token = ++_pumpToken;
    unawaited(_track(() => _runBots(token)));
  }

  /// Plays bot turns until it is the human's turn, a hand result is waiting,
  /// the match ends, an error stops play, or the loop is cancelled.
  Future<void> _runBots(int token) async {
    while (ref.mounted && token == _pumpToken && !_paused) {
      final m = state.match;
      if (m == null || state.error != null) return;
      final s = m.state;
      if (s.phase == Phase.matchEnd ||
          m.awaitingHandAck ||
          s.turn == m.humanSeat) {
        return;
      }
      // The bot thinks during the pause (they overlap rather than add up).
      // After a reveal the pause is longer so its banner can be read. After a
      // trick collection the bot delay has already been running since the
      // collection started, so the wait is the longer of the two.
      final reveal = justRevealed(m)
          ? ref.read(revealPauseProvider)
          : Duration.zero;
      final early = identical(_earlyDelayFor, m) ? _earlyDelay : null;
      _earlyDelay = null;
      _earlyDelayFor = null;
      final Future<void> pause = early == null
          ? Future<void>.delayed(ref.read(botDelayProvider) + reveal)
          : early.then((_) => Future<void>.delayed(reveal));
      final GameAction action;
      try {
        final thinking = _think(s, m.difficulty.botFor(s.turn!, m.humanSeat));
        await Future.wait<void>([thinking, pause]);
        action = await thinking;
      } catch (e, st) {
        if (ref.mounted && token == _pumpToken) {
          _fail(m, 'A bot could not choose a move', e, st);
        }
        return;
      }
      if (!ref.mounted || token != _pumpToken || _paused) return;
      if (!identical(state.match, m)) continue;
      try {
        final rejected = await _commit(m, action);
        if (rejected != null) {
          _fail(m, 'A bot move was refused', rejected);
          return;
        }
      } catch (e, st) {
        _fail(m, 'Could not save', e, st);
        return;
      }
    }
  }
}

/// A write that reported failure without an exception of its own.
class _WriteFailed implements IOException {
  const _WriteFailed(this.what);
  final String what;

  @override
  String toString() => 'Could not write $what';
}

/// The player-facing message for a failure while doing [what] (e.g.
/// "Could not save your move"): [what] plus advice, never the raw text of
/// [error]. Storage errors suggest checking free space.
String friendlyError(String what, Object error) => error is IOException
    ? '$what. Check that your phone has free storage, then try again.'
    : '$what. Please try again.';

/// What a finished hand adds to the stats: a contract by the human's team
/// (made or not) and/or the match result.
typedef LocalStatsChange = ({bool? contractMade, bool? matchWon});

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
