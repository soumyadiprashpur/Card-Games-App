// App-logic robustness: errors, races, guards, pausing, stats and bots
// (audit app-logic F1-F16, tests T2/T3).
import 'dart:async';
import 'dart:io';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';

import 'test_helpers.dart';

/// A memory store whose match saves can be held back (to create races) or
/// made to fail. Held saves land only when released, like a slow disk.
class GatedStore extends MemoryLocalStore {
  bool gate = false;
  final gates = <Completer<void>>[];
  Object? failNextMatchSave;
  int statsFailures = 0;
  final saved = <SavedMatch>[];

  @override
  Future<void> saveMatch(SavedMatch match) async {
    final failure = failNextMatchSave;
    if (failure != null) {
      failNextMatchSave = null;
      throw failure;
    }
    if (gate) {
      final c = Completer<void>();
      gates.add(c);
      await c.future;
    }
    saved.add(match);
    await super.saveMatch(match);
  }

  @override
  Future<void> saveStats(LocalStats stats) async {
    if (statsFailures > 0) {
      statsFailures--;
      throw const FileSystemException('stats file temporarily unavailable');
    }
    await super.saveStats(stats);
  }
}

ProviderContainer containerFor(
  MemoryLocalStore store, {
  SavedMatch? initial,
  BotThinker thinker = fastThinker,
  LocalStats? stats,
}) => ProviderContainer(
  overrides: [
    ...testOverrides(store, initial: initial, thinker: thinker),
    if (stats != null) initialStatsProvider.overrideWithValue(stats),
  ],
);

/// Start of a match where a bot is on turn.
MatchState botStart() {
  for (var seed = 1; ; seed++) {
    final s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.south);
    if (s.turn != Seats.south) return s;
  }
}

/// A position where South (the human) is on turn and may Skip.
MatchState skipStart() {
  var s = Engine.newMatch(matchSeed: 8, firstDealer: Seats.west);
  for (
    var i = 0;
    i < 1000 && !(s.turn == Seats.south && Engine.canSkip(s));
    i++
  ) {
    s = step(s, const MediumBot());
  }
  expect(s.turn, Seats.south);
  expect(Engine.canSkip(s), isTrue);
  return s;
}

/// Hand 1 thrown in (everyone passed): its result is waiting to be seen.
MatchState thrownIn() {
  var s = Engine.newMatch(matchSeed: 1, firstDealer: Seats.south);
  while (s.lastHandResult == null) {
    s = apply(s, s.turn!, const PassMove());
  }
  return s;
}

/// A whole match played by Medium bots, stopped right before its last card,
/// with the human sitting at whoever plays that card.
(MatchState, Move) lastCardOfMatch() {
  var s = Engine.newMatch(matchSeed: 3, firstDealer: Seats.west);
  while (true) {
    final move = botAction(s, const MediumBot()).move;
    final next = apply(s, s.turn!, move);
    if (next.phase == Phase.matchEnd) return (s, move);
    s = next;
  }
}

GameAction withVersion(GameAction a, int version) => GameAction(
  seat: a.seat,
  move: a.move,
  actionId: a.actionId,
  expectedVersion: version,
);

void main() {
  group('errors (F1, F10)', () {
    test('a thinker error stops play with an error; retry resumes', () async {
      final store = MemoryLocalStore();
      var failing = true;
      final start = botStart();
      final c = containerFor(
        store,
        initial: saved(start),
        thinker: (s, b) =>
            failing ? Future.error(StateError('boom')) : fastThinker(s, b),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      var session = c.read(gameProvider);
      expect(session.error, contains('A bot could not choose a move'));
      expect(session.error, isNot(contains('boom')), reason: 'no raw text');
      expect(session.busy, isFalse);
      expect(store.matchWrites, 0);

      failing = false;
      await ctrl.retry();
      await settle(c);
      session = c.read(gameProvider);
      expect(session.error, isNull);
      expect(session.match!.state.stateVersion, greaterThan(0));
      final m = session.match!;
      expect(m.state.turn == Seats.south || m.awaitingHandAck, isTrue);
    });

    test('an error survives copyWith and is cleared explicitly', () {
      const s = GameSession(error: 'x');
      expect(s.copyWith(busy: true).error, 'x');
      expect(s.copyWith(error: null).error, isNull);
    });

    test('a failed save of a human move keeps the match and unlocks', () async {
      final store = GatedStore();
      var start = botStart();
      while (start.turn != Seats.south) {
        start = step(start, const MediumBot());
      }
      final c = containerFor(store, initial: saved(start));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      final move = botAction(start, const MediumBot()).move;

      store.failNextMatchSave = const FileSystemException('disk full');
      final err = await ctrl.play(move);
      expect(err, contains('Could not save your move'));
      expect(err, contains('free storage'));
      expect(err, isNot(contains('disk full')), reason: 'no raw text');
      var session = c.read(gameProvider);
      expect(session.error, contains('free storage'));
      expect(session.busy, isFalse);
      expect(session.match!.state.stateVersion, start.stateVersion);

      expect(await ctrl.play(move), isNull);
      session = c.read(gameProvider);
      expect(session.error, isNull, reason: 'a successful move clears it');
      expect(session.match!.state.stateVersion, start.stateVersion + 1);
    });

    test('a failed save during Skip unlocks the table', () async {
      final store = GatedStore()
        ..failNextMatchSave = const FileSystemException('disk full');
      final c = containerFor(
        store,
        initial: saved(skipStart(), acknowledgedHand: 0),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      await ctrl.skipToHandEnd();
      final session = c.read(gameProvider);
      expect(session.busy, isFalse);
      expect(session.error, contains('free storage'));
      await ctrl.retry();
      expect(c.read(gameProvider).error, isNull);
      expect(ctrl.canSkip, isTrue);
    });

    test('a failed hand-result save unlocks and can be retried', () async {
      final store = GatedStore()
        ..failNextMatchSave = const FileSystemException('disk full');
      final c = containerFor(store, initial: saved(thrownIn()));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      await ctrl.acknowledgeHand();
      expect(c.read(gameProvider).busy, isFalse);
      expect(c.read(gameProvider).error, isNotNull);
      expect(c.read(gameProvider).match!.awaitingHandAck, isTrue);
      // Retry alone saves the acknowledgement again (N1).
      await ctrl.retry();
      expect(c.read(gameProvider).error, isNull);
      expect(c.read(gameProvider).match!.awaitingHandAck, isFalse);
      expect((await store.loadMatch())!.awaitingHandAck, isFalse);
    });

    test('Retry after a failed stats write records and acknowledges', () async {
      final (before, move) = lastCardOfMatch();
      final store = GatedStore()..statsFailures = 2;
      final c = containerFor(
        store,
        initial: SavedMatch(
          state: before,
          log: const [],
          acknowledgedHand: before.handNumber - 1,
          difficulty: Difficulty.easy,
          humanSeat: before.turn!,
          statsRecorded: false,
        ),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      expect(await ctrl.play(move), isNull); // first stats write fails
      await ctrl.acknowledgeHand(); // second fails
      final error = c.read(gameProvider).error!;
      expect(error, startsWith('Could not save game statistics.'));
      expect(error, contains('free storage'));
      expect(error, isNot(contains('Tap Continue')));
      expect(error, isNot(contains('unavailable')), reason: 'no raw text');

      await ctrl.retry();
      expect(c.read(gameProvider).error, isNull);
      expect((await store.loadStats()).matchesPlayed, 1);
      expect((await store.loadMatch())!.awaitingHandAck, isFalse);
    });

    test('friendlyError hides exception text and fits storage errors', () {
      expect(
        friendlyError('Could not save', const FileSystemException('ENOSPC')),
        'Could not save. Check that your phone has free storage, then try '
        'again.',
      );
      expect(
        friendlyError('A bot could not choose a move', StateError('x')),
        'A bot could not choose a move. Please try again.',
      );
    });

    test('a failed new match keeps the old match; clearError dismisses the '
        'error and play resumes when the table is shown (N3)', () async {
      final store = GatedStore();
      final start = botStart();
      final c = containerFor(store, initial: saved(start));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      ctrl.setPaused(true); // Home is showing
      await settle(c);
      expect(store.matchWrites, 0);

      store.failNextMatchSave = const FileSystemException('disk full');
      await ctrl.newMatch(Difficulty.hard, seed: 9);
      var session = c.read(gameProvider);
      expect(session.error, startsWith('Could not start a new match.'));
      expect(session.busy, isFalse);
      expect(identical(session.match!.state, start), isTrue);

      ctrl.clearError();
      session = c.read(gameProvider);
      expect(session.error, isNull);
      expect(identical(session.match!.state, start), isTrue);
      ctrl.clearError(); // no-op without an error
      expect(c.read(gameProvider).error, isNull);

      ctrl.setPaused(false); // back on the table
      await settle(c);
      session = c.read(gameProvider);
      expect(session.error, isNull);
      expect(session.match!.state.stateVersion, greaterThan(0));
    });

    test('a rejected bot move stops the loop instead of spinning', () async {
      var calls = 0;
      final c = containerFor(
        MemoryLocalStore(),
        initial: saved(botStart()),
        thinker: (s, b) async {
          calls++;
          return withVersion(botAction(s, b), s.stateVersion + 7);
        },
      );
      addTearDown(c.dispose);
      c.read(gameProvider.notifier);
      await settle(c);
      expect(calls, 1);
      expect(c.read(gameProvider).error, contains('refused'));
      expect(c.read(gameProvider).busy, isFalse);
    });

    test('a failed HardBot isolate falls back to MediumBot', () async {
      final s = botStart();
      const light = HardBot(
        playWorlds: 8,
        exactCards: 8,
        rolloutExactCards: 4,
        bidWorlds: 8,
        trumpWorlds: 8,
        doubleWorlds: 8,
      );
      final action = await thinkInBackground(
        s,
        light,
        run: (_) => Future.error(StateError('no isolate')),
      );
      expect(action.toJson(), botAction(s, const MediumBot()).toJson());
    });
  });

  group('races and guards (F2, F3, F7, F8)', () {
    test('a double-tapped Continue saves once', () async {
      final store = GatedStore();
      final c = containerFor(store, initial: saved(thrownIn()));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      store.gate = true;
      final first = ctrl.acknowledgeHand();
      expect(c.read(gameProvider).busy, isTrue);
      await ctrl.acknowledgeHand(); // ignored while busy
      await until(() => store.gates.isNotEmpty, ctrl: ctrl);
      await Future<void>.delayed(Duration.zero);
      expect(store.gates, hasLength(1));
      store.gate = false;
      store.gates.single.complete();
      await first;
      expect(c.read(gameProvider).match!.awaitingHandAck, isFalse);
    });

    test('a double-tapped Play again starts one match', () async {
      final store = GatedStore()..gate = true;
      final c = containerFor(store);
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      final first = ctrl.newMatch(Difficulty.easy, seed: 1);
      expect(c.read(gameProvider).busy, isTrue);
      await ctrl.newMatch(Difficulty.hard, seed: 2); // ignored
      await until(() => store.gates.isNotEmpty, ctrl: ctrl);
      await Future<void>.delayed(Duration.zero);
      expect(store.gates, hasLength(1));
      store.gate = false;
      store.gates.single.complete();
      await first;
      expect(c.read(gameProvider).match!.difficulty, Difficulty.easy);
      expect(c.read(gameProvider).match!.state.matchSeed, 1);
    });

    test('a new match started while a bot move saves wins, on screen and '
        'on disk', () async {
      final store = GatedStore()..gate = true;
      final c = containerFor(store, initial: saved(botStart()));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await until(
        () => store.gates.isNotEmpty,
        ctrl: ctrl,
      ); // a bot move is saving
      final starting = ctrl.newMatch(Difficulty.hard, seed: 77);
      expect(c.read(gameProvider).busy, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(store.gates, hasLength(1), reason: 'waits for the old save');
      expect(await ctrl.play(const PassMove()), 'Please wait.');
      store.gate = false;
      store.gates.single.complete();
      await starting;
      await settle(c);
      final m = c.read(gameProvider).match!;
      expect(m.state.matchSeed, 77);
      final disk = (await store.loadMatch())!;
      expect(disk.matchId, m.matchId);
      expect(disk.state.toJson(), m.state.toJson());
      expect(disk.log.length, disk.state.stateVersion);
    });

    test('a new match started during Skip takes over cleanly', () async {
      final store = GatedStore();
      final firstMove = Completer<GameAction>();
      var calls = 0;
      final start = skipStart();
      final c = containerFor(
        store,
        initial: saved(start, acknowledgedHand: 0),
        thinker: (s, b) => ++calls == 1 ? firstMove.future : fastThinker(s, b),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await settle(c);
      final skipping = ctrl.skipToHandEnd();
      await ctrl.newMatch(Difficulty.easy, seed: 5);
      firstMove.complete(botAction(start, const MediumBot()));
      await skipping;
      await settle(c);
      final session = c.read(gameProvider);
      expect(session.busy, isFalse);
      expect(session.match!.state.matchSeed, 5);
      final disk = (await store.loadMatch())!;
      expect(disk.state.matchSeed, 5);
      expect(disk.log.length, disk.state.stateVersion);
      expect(
        store.saved.where((m) => m.state.matchSeed == start.matchSeed),
        isEmpty,
        reason: 'the abandoned Skip saved nothing',
      );
    });
  });

  group('resume and pausing (F5, F9)', () {
    test('a finished match with its result unseen is resumable', () async {
      final (before, move) = lastCardOfMatch();
      final end = apply(before, before.turn!, move);
      final unseen = saved(
        end,
        acknowledgedHand: end.lastHandResult!.handNumber - 1,
      );
      expect(GameSession(match: unseen).inProgress, isFalse);
      expect(GameSession(match: unseen).resumable, isTrue);
      final seen = unseen.copyWith(
        acknowledgedHand: end.lastHandResult!.handNumber,
      );
      expect(GameSession(match: seen).resumable, isFalse);
      expect(const GameSession().resumable, isFalse);
      expect(GameSession(match: saved(before)).resumable, isTrue);
    });

    test('paused bots make no move until resumed', () async {
      final store = MemoryLocalStore();
      final c = containerFor(store, initial: saved(botStart()));
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier)..setPaused(true);
      await settle(c);
      expect(store.matchWrites, 0);
      expect(c.read(gameProvider).match!.state.stateVersion, 0);
      ctrl.setPaused(false);
      await settle(c);
      final m = c.read(gameProvider).match!;
      expect(store.matchWrites, greaterThan(0));
      expect(m.state.turn == Seats.south || m.awaitingHandAck, isTrue);
    });

    test('pausing mid-think drops that move; resuming replays it', () async {
      final store = MemoryLocalStore();
      final gate = Completer<void>();
      var calls = 0;
      final c = containerFor(
        store,
        initial: saved(botStart()),
        thinker: (s, b) async {
          if (++calls == 1) await gate.future;
          return fastThinker(s, b);
        },
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await until(() => calls == 1, ctrl: ctrl);
      ctrl.setPaused(true);
      gate.complete();
      await settle(c);
      expect(store.matchWrites, 0);
      ctrl.setPaused(false);
      await settle(c);
      expect(store.matchWrites, greaterThan(0));
    });
  });

  group('bot speed (F12, F15)', () {
    test('speed sets the bot delay and the reveal pause', () async {
      final store = MemoryLocalStore();
      final c = ProviderContainer(
        overrides: [localStoreProvider.overrideWithValue(store)],
      );
      addTearDown(c.dispose);
      expect(c.read(botDelayProvider), const Duration(milliseconds: 800));
      expect(c.read(revealPauseProvider), const Duration(milliseconds: 1200));
      for (final speed in BotSpeed.values) {
        await c.read(settingsProvider.notifier).setBotSpeed(speed);
        expect(c.read(botDelayProvider), speed.delay);
        expect(c.read(revealPauseProvider), speed.revealPause);
      }
      expect(
        BotSpeed.slow.delay > BotSpeed.normal.delay &&
            BotSpeed.normal.delay > BotSpeed.fast.delay,
        isTrue,
      );
      expect(
        BotSpeed.slow.revealPause > BotSpeed.normal.revealPause &&
            BotSpeed.normal.revealPause > BotSpeed.fast.revealPause,
        isTrue,
      );
      expect(store.settings.botSpeed, BotSpeed.values.last);
    });

    test(
      'quick speed taps save in order; a failing save never throws',
      () async {
        final store = _FailingSettingsStore();
        final c = ProviderContainer(
          overrides: [localStoreProvider.overrideWithValue(store)],
        );
        addTearDown(c.dispose);
        final n = c.read(settingsProvider.notifier);
        store.fail = true;
        await n.setBotSpeed(BotSpeed.slow); // logged, not thrown
        expect(c.read(settingsProvider).botSpeed, BotSpeed.slow);
        store.fail = false;
        await Future.wait([
          n.setBotSpeed(BotSpeed.fast),
          n.setBotSpeed(BotSpeed.normal),
          n.setBotSpeed(BotSpeed.slow),
        ]);
        expect(store.order, [BotSpeed.fast, BotSpeed.normal, BotSpeed.slow]);
        expect(store.settings.botSpeed, BotSpeed.slow);
      },
    );

    test('the bots wait the reveal pause after a reveal', () async {
      // A bot calls for a reveal and then plays on.
      MatchState? revealed;
      SavedMatch? m;
      for (var seed = 1; seed < 400 && m == null; seed++) {
        var s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
        final hand = s.handNumber;
        while (s.handNumber == hand && s.phase != Phase.matchEnd) {
          final turn = s.turn!;
          if (s.phase == Phase.play &&
              turn != Seats.south &&
              Engine.legalActions(s, turn).contains(const CallRevealMove())) {
            final call = GameAction(
              seat: turn,
              move: const CallRevealMove(),
              actionId: 'r',
              expectedVersion: s.stateVersion,
            );
            revealed = apply(s, turn, const CallRevealMove());
            m = SavedMatch(
              state: revealed,
              log: [call],
              acknowledgedHand: 0,
              difficulty: Difficulty.easy,
              humanSeat: Seats.south,
              statsRecorded: false,
            );
            break;
          }
          s = step(s, const MediumBot());
        }
      }
      expect(m, isNotNull);
      expect(justRevealed(m!), isTrue);

      Future<Duration> firstMoveAfter(SavedMatch initial) async {
        final store = GatedStore();
        final c = ProviderContainer(
          overrides: testOverrides(
            store,
            initial: initial,
            revealPause: const Duration(milliseconds: 300),
          ),
        );
        addTearDown(c.dispose);
        final watch = Stopwatch()..start();
        c.read(gameProvider.notifier);
        await until2(() => store.saved.isNotEmpty);
        return watch.elapsed;
      }

      expect(
        await firstMoveAfter(m),
        greaterThanOrEqualTo(const Duration(milliseconds: 280)),
      );
      expect(
        await firstMoveAfter(saved(botStart())),
        lessThan(const Duration(milliseconds: 250)),
      );
    });
  });

  group('stats (F6, T3)', () {
    test(
      'a failed stats write preserves the pending result until retry',
      () async {
        final (before, move) = lastCardOfMatch();
        final store = GatedStore()..statsFailures = 3;
        final c = containerFor(
          store,
          initial: SavedMatch(
            state: before,
            log: const [],
            acknowledgedHand: before.handNumber - 1,
            difficulty: Difficulty.easy,
            humanSeat: before.turn!,
            statsRecorded: false,
          ),
        );
        addTearDown(c.dispose);
        final ctrl = c.read(gameProvider.notifier);
        await settle(c);

        expect(await ctrl.play(move), isNull);
        expect(c.read(statsProvider).matchesPlayed, 1);
        expect((await store.loadStats()).matchesPlayed, 0);
        await ctrl.acknowledgeHand();
        expect(c.read(gameProvider).error, contains('statistics'));
        expect((await store.loadMatch())!.awaitingHandAck, isTrue);

        await ctrl.newMatch(Difficulty.easy, seed: 77);
        expect((await store.loadMatch())!.state.phase, Phase.matchEnd);
        expect(c.read(gameProvider).busy, isFalse);

        await ctrl.acknowledgeHand();
        expect((await store.loadMatch())!.awaitingHandAck, isFalse);
        expect((await store.loadStats()).matchesPlayed, 1);
        expect((await store.loadStats()).lastRecordedKey, isNotNull);
        expect(store.statsWrites, 1);
        expect(c.read(gameProvider).error, isNull);
      },
    );

    test('a whole match counts every contract and the match exactly', () async {
      final store = GatedStore();
      final c = containerFor(store);
      addTearDown(c.dispose);
      await c.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 5);
      await playWholeMatch(c);
      var bid = 0, made = 0, lastHand = 0;
      for (final m in store.saved) {
        final r = m.state.lastHandResult;
        if (r == null || r.handNumber == lastHand) continue;
        lastHand = r.handNumber;
        if (!r.thrownIn && Seats.team(r.bidder!) == Seats.team(Seats.south)) {
          bid++;
          if (r.scoreChange! > 0) made++;
        }
      }
      final end = c.read(gameProvider).match!.state;
      final won = end.winnerTeam == Seats.team(Seats.south);
      final stats = c.read(statsProvider);
      expect(stats.contractsBid, bid);
      expect(stats.contractsMade, made);
      expect(stats.matchesPlayed, 1);
      expect(stats.matchesWon, won ? 1 : 0);
      expect(stats.currentStreak, won ? 1 : 0);
      expect(store.stats.toJson(), stats.toJson());
    });

    test(
      'an event cut short by an app kill is counted once on relaunch',
      () async {
        final store = GatedStore();
        final c = containerFor(store);
        addTearDown(c.dispose);
        await c.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 5);
        await playWholeMatch(c);
        // The first saved move that carries a stats event.
        final first = store.saved.firstWhere((m) => m.statsKey != null);
        expect(first.awaitingHandAck, isTrue);

        // Killed after the move was saved, before the stats file was written.
        final relaunch = containerFor(
          MemoryLocalStore(),
          initial: first,
          stats: const LocalStats(),
        );
        addTearDown(relaunch.dispose);
        relaunch.read(gameProvider.notifier);
        await settle(relaunch);
        final once = relaunch.read(statsProvider);
        expect(once.lastRecordedKey, first.statsKey);
        expect(once.contractsBid + once.matchesPlayed, 1);

        // Relaunch again: already counted, nothing changes.
        final again = containerFor(
          MemoryLocalStore(),
          initial: first,
          stats: once,
        );
        addTearDown(again.dispose);
        again.read(gameProvider.notifier);
        await settle(again);
        expect(again.read(statsProvider).toJson(), once.toJson());

        await again.read(statsProvider.notifier).reset();
        final reset = again.read(statsProvider);
        expect(reset.contractsBid + reset.matchesPlayed, 0);
        final afterReset = containerFor(
          MemoryLocalStore(),
          initial: first,
          stats: reset,
        );
        addTearDown(afterReset.dispose);
        afterReset.read(gameProvider.notifier);
        await settle(afterReset);
        expect(afterReset.read(statsProvider).toJson(), reset.toJson());
      },
    );

    test(
      'a kill at match end shows the result again; stats unchanged',
      () async {
        final store = MemoryLocalStore();
        final c = containerFor(store);
        addTearDown(c.dispose);
        await c.read(gameProvider.notifier).newMatch(Difficulty.hard, seed: 5);
        await playWholeMatch(c);
        // playWholeMatch stops at match end with the result still showing.
        final end = (await store.loadMatch())!;
        expect(end.state.phase, Phase.matchEnd);
        final stats = c.read(statsProvider);

        final relaunch = containerFor(store, initial: end, stats: store.stats);
        addTearDown(relaunch.dispose);
        relaunch.read(gameProvider.notifier);
        await settle(relaunch);
        final session = relaunch.read(gameProvider);
        expect(session.resumable, end.awaitingHandAck);
        expect(relaunch.read(statsProvider).toJson(), stats.toJson());
      },
    );
  });

  group('bots used (T2)', () {
    for (final difficulty in Difficulty.values) {
      test('Skip uses HardBot for South and ${difficulty.name} bots for the '
          'others', () async {
        final seen = <int, Set<Type>>{};
        final c = containerFor(
          MemoryLocalStore(),
          initial: SavedMatch(
            state: skipStart(),
            log: const [],
            acknowledgedHand: 0,
            difficulty: difficulty,
            humanSeat: Seats.south,
            statsRecorded: false,
          ),
          thinker: (s, b) {
            (seen[s.turn!] ??= {}).add(b.runtimeType);
            return fastThinker(s, b);
          },
        );
        addTearDown(c.dispose);
        final ctrl = c.read(gameProvider.notifier);
        await settle(c);
        await ctrl.skipToHandEnd();
        expect(c.read(gameProvider).match!.awaitingHandAck, isTrue);
        expect(seen[Seats.south], {HardBot});
        expect(seen[Seats.north], {HardBot});
        final opponent = difficulty == Difficulty.hard ? HardBot : MediumBot;
        expect(seen[Seats.east], {opponent});
        expect(seen[Seats.west], {opponent});
      });
    }

    test('the normal bot loop asks for each seat\'s bot', () async {
      final seen = <int, Set<Type>>{};
      final c = containerFor(
        MemoryLocalStore(),
        thinker: (s, b) {
          (seen[s.turn!] ??= {}).add(b.runtimeType);
          return fastThinker(s, b);
        },
      );
      addTearDown(c.dispose);
      await c.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 5);
      await playWholeMatch(c);
      expect(seen.containsKey(Seats.south), isFalse);
      expect(seen[Seats.north], {HardBot});
      expect(seen[Seats.east], {MediumBot});
      expect(seen[Seats.west], {MediumBot});
    });

    test(
      'thinkInBackground runs HardBot on an isolate, same as inline',
      () async {
        const light = HardBot(
          playWorlds: 8,
          exactCards: 8,
          rolloutExactCards: 4,
          bidWorlds: 8,
          trumpWorlds: 8,
          doubleWorlds: 8,
        );
        var s = botStart();
        final bidding = await thinkInBackground(s, light);
        expect(bidding.toJson(), botAction(s, light).toJson());
        while (s.phase != Phase.play) {
          s = step(s, const MediumBot());
        }
        final playing = await thinkInBackground(s, light);
        expect(playing.toJson(), botAction(s, light).toJson());
        expect(Engine.apply(s, playing), isA<Accepted>());
        // The app's own configuration can be sent to an isolate too.
        final real = await thinkInBackground(s, const HardBot());
        expect(Engine.apply(s, real), isA<Accepted>());
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });

  group('trick collection (T3)', () {
    test(
      'the match-ending trick is collected before the final result',
      () async {
        final (before, move) = lastCardOfMatch();
        final store = MemoryLocalStore();
        final c = ProviderContainer(
          overrides: testOverrides(
            store,
            initial: SavedMatch(
              state: before,
              log: const [],
              acknowledgedHand: before.handNumber - 1,
              difficulty: Difficulty.easy,
              humanSeat: before.turn!,
              statsRecorded: false,
            ),
            trickPause: const Duration(milliseconds: 200),
          ),
        );
        addTearDown(c.dispose);
        final ctrl = c.read(gameProvider.notifier);
        final played = ctrl.play(move);
        await until(
          () => c.read(gameProvider).collectingState != null,
          ctrl: ctrl,
        );
        final session = c.read(gameProvider);
        expect(session.match!.state.phase, Phase.matchEnd, reason: 'saved');
        final shown = session.collectingState!;
        expect(shown.completedTricks.last.cards, hasLength(4));
        expect(shown.phase, Phase.play);
        expect(await played, isNull);
        expect(c.read(gameProvider).collectingState, isNull);
        expect(c.read(gameProvider).match!.awaitingHandAck, isTrue);
        expect(c.read(statsProvider).matchesPlayed, 1);
      },
    );

    test('a forced 7th-card reveal closing trick 8 is shown in the '
        'collection', () async {
      // South bid, chose the 7th card, kept it hidden, and plays it last.
      (MatchState, Move)? found;
      for (var seed = 1; seed < 2000 && found == null; seed++) {
        var s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
        s = apply(s, Seats.south, const BidMove(16));
        s = apply(s, Seats.east, const PassMove());
        s = apply(s, Seats.north, const PassMove());
        s = apply(s, Seats.west, const PassMove());
        s = apply(
          s,
          Seats.south,
          const ChooseTrumpMove(TrumpChoice.seventhCard),
        );
        s = apply(s, Seats.east, const NoDoubleMove());
        s = apply(s, Seats.west, const NoDoubleMove());
        final hand = s.handNumber;
        while (s.handNumber == hand && s.phase == Phase.play) {
          final turn = s.turn!;
          if (s.trickNumber == 8 &&
              s.currentTrick.length == 3 &&
              turn == Seats.south &&
              !s.trumpRevealed &&
              s.faceDown != null) {
            found = (s, PlayCardMove(s.faceDown!));
            break;
          }
          // Never call for a reveal, so trump can stay hidden to the end.
          var move = botAction(s, const EasyBot()).move;
          if (move is CallRevealMove) {
            move = Engine.legalActions(
              s,
              turn,
            ).firstWhere((m) => m is PlayCardMove);
          }
          s = apply(s, turn, move);
        }
      }
      expect(found, isNotNull, reason: 'no seed gives this position');
      final (before, move) = found!;
      final c = ProviderContainer(
        overrides: testOverrides(
          MemoryLocalStore(),
          initial: SavedMatch(
            state: before,
            log: const [],
            acknowledgedHand: before.handNumber - 1,
            difficulty: Difficulty.easy,
            humanSeat: before.turn!,
            statsRecorded: false,
          ),
          trickPause: const Duration(milliseconds: 200),
        ),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      final played = ctrl.play(move);
      await until(
        () => c.read(gameProvider).collectingState != null,
        ctrl: ctrl,
      );
      final shown = c.read(gameProvider).collectingState!;
      expect(shown.trumpRevealed, isTrue);
      expect(shown.revealForced, isTrue);
      expect(shown.revealTrick, 8);
      expect(shown.revealedBy, before.bidder);
      expect(shown.revealedTrumpCard, before.faceDown);
      expect(shown.completedTricks.last.cards, hasLength(4));
      expect(await played, isNull);
      expect(c.read(gameProvider).match!.awaitingHandAck, isTrue);
    });
  });
}

/// Like [until] but waits real time (for tests with real delays).
Future<void> until2(bool Function() done) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _FailingSettingsStore extends MemoryLocalStore {
  bool fail = false;
  final order = <BotSpeed>[];

  @override
  Future<void> saveSettings(AppSettings s) async {
    if (fail) throw const FileSystemException('read-only');
    // Finish in reverse call order if the writes weren't serialised.
    await Future<void>.delayed(
      Duration(milliseconds: 30 - 10 * order.length.clamp(0, 2)),
    );
    order.add(s.botSpeed);
    await super.saveSettings(s);
  }
}
