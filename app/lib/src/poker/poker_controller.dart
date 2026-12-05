import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:poker_engine/poker_engine.dart';

import '../game/game_controller.dart' show friendlyError;
import 'poker_routes.dart';
import 'poker_saved_match.dart';
import 'poker_store.dart';

const Object _keep = Object();

/// The offline poker match as the UI sees it.
class PokerSession {
  const PokerSession({
    this.match,
    this.loaded = false,
    this.busy = false,
    this.error,
  });

  /// The current match, or `null` if none was saved or started.
  final PokerSavedMatch? match;

  /// The save has been read (until then nothing is known about a match).
  final bool loaded;

  /// A human action, a new match or a result dismissal is being saved;
  /// input is refused meanwhile.
  final bool busy;

  /// Why play stopped (a failed save or bot), or `null`. Cleared by
  /// [PokerController.retry] or the next successful action.
  final String? error;

  /// There is a saved match worth going back to.
  bool get resumable => match?.resumable ?? false;

  PokerSession copyWith({
    Object? match = _keep,
    bool? loaded,
    bool? busy,
    Object? error = _keep,
  }) => PokerSession(
    match: identical(match, _keep) ? this.match : match as PokerSavedMatch?,
    loaded: loaded ?? this.loaded,
    busy: busy ?? this.busy,
    error: identical(error, _keep) ? this.error : error as String?,
  );
}

/// Chooses the action of the bot on turn.
typedef PokerBotThinker = Future<PokerAction> Function(
  PokerState state,
  PokerBot bot,
);

/// [HardPokerBot] thinks on another isolate so the table stays smooth; the
/// cheap Easy bot thinks inline. `pokerBotAction` is deterministic, so both
/// give the same move. If the isolate fails, the Easy bot plays this move.
Future<PokerAction> pokerThinkInBackground(PokerState s, PokerBot bot) async {
  if (bot is! HardPokerBot) return pokerBotAction(s, bot);
  try {
    return await Isolate.run(() => pokerBotAction(s, bot));
  } catch (e, st) {
    debugPrint('HardPokerBot failed, Easy bot plays this move: $e\n$st');
    return pokerBotAction(s, const EasyPokerBot());
  }
}

/// How bot actions are computed (tests run them inline).
final pokerBotThinkerProvider = Provider<PokerBotThinker>(
  (_) => pokerThinkInBackground,
);

/// A bot's "think" pause: 600–900 ms, varied per action (seeded, so a
/// replay waits the same).
Duration pokerThinkDelay(PokerState s) => Duration(
  milliseconds:
      600 + PokerRng.derive([s.stateVersion, s.handNumber, 0x71]).nextInt(301),
);

/// The pause before each bot action (tests use zero).
final pokerBotDelayProvider = Provider<Duration Function(PokerState)>(
  (_) => pokerThinkDelay,
);

/// How long each hand result stays up while watching the bots finish
/// (then it is dismissed automatically).
final pokerWatchResultHoldProvider = Provider<Duration>(
  (_) => const Duration(milliseconds: 2200),
);

/// Seed for new matches when none is passed (tests make runs repeatable).
final pokerMatchSeedProvider = Provider<int?>((_) => null);

/// Runs the offline poker match: applies actions, saves each new state
/// before showing it, and drives the bots.
///
/// Bots act only while [setPaused] has been given `false` (the table is on
/// screen and the app is in the foreground). The table screen does that.
class PokerController extends Notifier<PokerSession> {
  int _pumpToken = 0;
  bool _paused = true;
  bool _starting = false;
  Future<void> _inFlight = Future<void>.value();

  Timer? _sleepTimer;
  Completer<bool>? _sleepDone;

  int _active = 0;
  Completer<void>? _idle;

  @override
  PokerSession build() {
    ref.onDispose(() {
      _pumpToken++;
      _cancelSleep();
      _idle?.complete();
      _idle = null;
    });
    unawaited(_track(_load));
    return const PokerSession();
  }

  Future<void> _load() async {
    await Future<void>.value(); // let build() return first
    PokerSavedMatch? m;
    try {
      m = await ref.read(pokerStoreProvider).load();
    } catch (e, st) {
      debugPrint('Could not load the poker match: $e\n$st');
    }
    if (!ref.mounted || state.loaded) return;
    state = state.copyWith(match: m, loaded: true);
    _pump();
  }

  /// Completes when the save has been read (immediately if it has).
  Future<void> get ready async {
    for (var i = 0; i < 1000 && ref.mounted && !state.loaded; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Completes when no action, bot loop or save is running (for tests).
  @visibleForTesting
  Future<void> get idle => _active == 0
      ? Future<void>.value()
      : (_idle ??= Completer<void>()).future;

  @visibleForTesting
  bool get isIdle => _active == 0;

  bool get _locked => state.busy || _starting;

  /// Starts a new match of [seats] (you at seat 0 plus bots), replacing any
  /// saved one. The caller asks the player first.
  Future<void> newMatch(
    PokerDifficulty difficulty, {
    int seats = PokerTableArgs.defaultSeats,
    int? seed,
  }) => _track(() async {
    if (_starting) return;
    _starting = true;
    _pumpToken++;
    _cancelSleep();
    state = state.copyWith(busy: true, loaded: true);
    try {
      await _inFlight;
      if (!ref.mounted) return;
      final matchSeed =
          seed ??
          ref.read(pokerMatchSeedProvider) ??
          DateTime.now().microsecondsSinceEpoch & 0x3FFFFFFFFFFF;
      const humanSeat = 0;
      final m = PokerSavedMatch(
        state: PokerEngine.newMatch(
          matchSeed: matchSeed,
          config: PokerConfig(seats: seats),
        ),
        difficulty: difficulty,
        humanSeat: humanSeat,
        names: pokerSeatNames(seats, humanSeat, matchSeed),
        matchId: DateTime.now().microsecondsSinceEpoch,
      );
      await _save(m);
      if (!ref.mounted) return;
      state = PokerSession(match: m, loaded: true);
    } catch (e, st) {
      if (ref.mounted) {
        state = state.copyWith(
          busy: false,
          error: _describe('Could not start a new match', e, st),
        );
      }
      return;
    } finally {
      _starting = false;
    }
    _pump();
  });

  /// Plays [move] for the human. Returns `null` if accepted, otherwise why
  /// not (shown to the player).
  Future<String?> act(PokerMove move) => _track(() async {
    final m = state.match;
    if (m == null) return 'No match in progress.';
    if (_locked) return 'Please wait.';
    if (m.awaitingResult) return 'Continue past the hand result first.';
    final s = m.state;
    if (s.turn != m.humanSeat || s.phase == PokerPhase.matchEnd) {
      return 'It is not your turn.';
    }
    try {
      final rejected = await _commit(
        m,
        PokerAction(
          seat: m.humanSeat,
          move: move,
          actionId: 'h-${s.stateVersion}',
          expectedVersion: s.stateVersion,
        ),
        human: true,
      );
      if (rejected != null) return rejected;
    } catch (e, st) {
      return _fail(m, 'Could not save your move', e, st);
    }
    _pump();
    return null;
  });

  /// Dismisses the oldest pending hand result. Bots resume once every
  /// pending result has been dismissed (and the dismissal saved).
  Future<void> continueAfterResult() => _track(_acknowledge);

  Future<void> _acknowledge() async {
    final m = state.match;
    if (m == null || !m.awaitingResult || _locked) return;
    final next = m.copyWith(
      acknowledgedHand: m.pendingResults.first.handNumber,
    );
    state = state.copyWith(busy: true);
    try {
      await _save(next);
    } catch (e, st) {
      _fail(m, 'Could not save', e, st);
      return;
    }
    if (!ref.mounted || !identical(state.match, m)) return;
    state = PokerSession(match: next, loaded: true, busy: _starting);
    _pump();
  }

  /// After going out: let the bots play the match to its end.
  Future<void> watchBots() => _track(() async {
    final m = state.match;
    if (m == null || !m.humanBusted || m.watching || _locked) return;
    final next = m.copyWith(watching: true);
    state = state.copyWith(busy: true);
    try {
      await _save(next);
    } catch (e, st) {
      _fail(m, 'Could not save', e, st);
      return;
    }
    if (!ref.mounted || !identical(state.match, m)) return;
    state = PokerSession(match: next, loaded: true);
    _pump();
  });

  /// Clears the error and resumes play.
  Future<void> retry() async {
    if (!ref.mounted || state.error == null) return;
    state = state.copyWith(error: null);
    _pump();
  }

  void clearError() {
    if (!ref.mounted || state.error == null) return;
    state = state.copyWith(error: null);
  }

  /// Stops bot actions while [paused] (the table is not on screen or the
  /// app is in the background). A move already being saved still lands.
  void setPaused(bool paused) {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
      _pumpToken++;
      _cancelSleep();
    } else if (ref.mounted) {
      _pump();
    }
  }

  @visibleForTesting
  bool get paused => _paused;

  // ---------------------------------------------------------------------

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

  Future<void> _save(PokerSavedMatch next) {
    final saving = ref.read(pokerStoreProvider).save(next);
    _inFlight = saving.then<void>((_) {}, onError: (Object _) {});
    return saving;
  }

  static String _describe(String what, Object e, [StackTrace? st]) {
    debugPrint('$what: $e${st == null ? '' : '\n$st'}');
    return friendlyError(what, e);
  }

  String _fail(PokerSavedMatch m, String what, Object e, [StackTrace? st]) {
    final message = _describe(what, e, st);
    if (ref.mounted && !_starting && identical(state.match, m)) {
      state = PokerSession(match: m, loaded: true, error: message);
    }
    return message;
  }

  /// Applies [action] to [m] and saves the result before showing it.
  /// Returns the engine's reason if rejected; throws if the save fails (the
  /// match then stays at [m]).
  Future<String?> _commit(
    PokerSavedMatch m,
    PokerAction action, {
    bool human = false,
  }) async {
    final r = PokerEngine.apply(m.state, action);
    if (r is PokerRejected) return r.reason;
    final next = m.copyWith(
      state: (r as PokerAccepted).state,
      lastHoleCards: m.state.holeCards[m.humanSeat],
      lastHoleHand: m.state.handNumber,
    );
    if (human) state = state.copyWith(busy: true);
    await _save(next);
    if (!ref.mounted || !identical(state.match, m)) return null;
    state = PokerSession(match: next, loaded: true, busy: _starting);
    return null;
  }

  Future<bool> _sleep(Duration d) {
    if (d <= Duration.zero) return Future.value(true);
    _cancelSleep();
    final done = Completer<bool>();
    _sleepDone = done;
    _sleepTimer = Timer(d, () {
      if (identical(_sleepDone, done)) _sleepDone = null;
      done.complete(true);
    });
    return done.future;
  }

  void _cancelSleep() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    final done = _sleepDone;
    _sleepDone = null;
    if (done != null && !done.isCompleted) done.complete(false);
  }

  void _pump() {
    if (!ref.mounted ||
        _paused ||
        _starting ||
        state.busy ||
        state.error != null ||
        !state.loaded) {
      return;
    }
    final token = ++_pumpToken;
    unawaited(_track(() => _runBots(token)));
  }

  bool _live(int token) => ref.mounted && token == _pumpToken && !_paused;

  /// Plays bot turns until the human must act, a result waits for the
  /// player, the match ends, an error stops play, or the loop is cancelled.
  Future<void> _runBots(int token) async {
    while (_live(token)) {
      final m = state.match;
      if (m == null || state.error != null || state.busy) return;
      if (m.awaitingResult) {
        // Watching the bots: each result stays up for a moment, then goes.
        if (!m.watching) return;
        if (!await _sleep(ref.read(pokerWatchResultHoldProvider))) return;
        if (!_live(token) || !identical(state.match, m)) return;
        await _acknowledge();
        return; // _acknowledge starts a new loop
      }
      final s = m.state;
      if (s.phase == PokerPhase.matchEnd || s.turn == null) return;
      if (s.turn == m.humanSeat) return;
      // Out of the match and not watching: the bots wait for the player.
      if (m.humanBusted && !m.watching) return;
      final delay = ref.read(pokerBotDelayProvider)(s);
      final PokerAction action;
      try {
        final thinking = ref.read(pokerBotThinkerProvider)(s, m.difficulty.bot);
        final results = await Future.wait<Object?>([
          thinking,
          _sleep(m.watching ? delay ~/ 2 : delay),
        ]);
        if (results[1] == false) return; // paused or replaced meanwhile
        action = results[0]! as PokerAction;
      } catch (e, st) {
        if (_live(token)) _fail(m, 'A bot could not choose a move', e, st);
        return;
      }
      if (!_live(token)) return;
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

final pokerProvider = NotifierProvider<PokerController, PokerSession>(
  PokerController.new,
);
