/// Simulated clients and a fake-time driver for room tests (S1) and, later,
/// transport tests (S2) and timer tests (S3).
library;

import 'dart:math';

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart';

import '../auth/dev_authenticator.dart';
import '../clock/fake_clock.dart';
import '../protocol/client_messages.dart';
import '../protocol/events.dart';
import '../protocol/server_messages.dart';
import '../room/room_actor.dart';
import '../room/registry.dart';
import '../session/client_session.dart';
import 'recording_outbox.dart';

/// A headless player on a [ClientSession]. On its turn it plays a random
/// legal move from `state.legal` (seeded), sometimes re-sends the same
/// action (to exercise dedupe), and acks hand ends.
class SimClient {
  SimClient({
    required this.uid,
    required this.name,
    required RoomRegistry registry,
    required FakeClock clock,
    required this.rng,
    this.resendProbability = 0.0,
    this.autoAck = true,
    this.playMoves = true,
  })  : outbox = RecordingOutbox(),
        _tag = rng.nextInt(1 << 30).toRadixString(36) {
    session = ClientSession(
      outbox: outbox,
      auth: DevAuthenticator(),
      registry: registry,
      config: registry.config,
      clock: clock,
    );
  }

  final String uid;
  final String name;
  final Random rng;
  final double resendProbability;
  bool autoAck;
  bool playMoves;
  final RecordingOutbox outbox;
  late final ClientSession session;

  /// Distinguishes action ids of two clients of the same uid (like the
  /// UUIDs real clients use), deterministically from [rng].
  final String _tag;
  int _read = 0;
  int _actionNo = 0;
  int _lastActedVersion = -1;
  StateMsg? lastState;
  PokerStateMsg? lastPokerState;
  RoomMsg? lastRoom;

  /// Poker hands already acknowledged (`matchNo:hand` keys).
  final Set<String> _pokerAcked = {};
  int accepted = 0;
  int duplicates = 0;
  int rejected = 0;
  final List<int> _acks = [];

  Future<void> send(ClientMsg m) => session.handle(m);

  Future<void> hello(
          {String? roomId, List<String>? games = const ['29', 'poker']}) =>
      send(Hello(
          rid: 'h',
          protocol: 1,
          token: 'dev:$uid',
          appVersion: '1.0.0',
          name: name,
          roomId: roomId,
          games: games));

  /// Unique per client: `<uid>-a000001`, matching `^[A-Za-z0-9-]{8,64}$`.
  String nextActionId() =>
      '${uid.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '-')}-$_tag-${(_actionNo++).toString().padLeft(6, '0')}';

  /// Reads new messages; returns true if it sent something.
  Future<bool> step() async {
    while (_read < outbox.messages.length) {
      final m = outbox.messages[_read++];
      switch (m) {
        case StateMsg():
          // A new match restarts versions at 0.
          if (lastState != null && m.stateVersion < lastState!.stateVersion) {
            _lastActedVersion = -1;
          }
          lastState = m; // messages arrive in commit order
          for (final e in m.events) {
            if (e.kind == EventKind.handEnded && autoAck) {
              _acks.add(e.fields['handNumber'] as int);
            }
          }
        case PokerStateMsg():
          if (lastPokerState != null &&
              m.stateVersion < lastPokerState!.stateVersion) {
            _lastActedVersion = -1;
          }
          lastPokerState = m;
          final results = m.view.recentHandResults;
          if (autoAck && m.pauseUntil != null && results.isNotEmpty) {
            final hand = results.last.handNumber;
            if (_pokerAcked.add('${lastRoom?.info.matchNo}:$hand')) {
              _acks.add(hand);
            }
          }
        case RoomMsg():
          lastRoom = m;
        case ActionResult():
          if (m.duplicate) {
            duplicates++;
          } else if (m.accepted) {
            accepted++;
          } else {
            rejected++;
          }
        default:
          break;
      }
    }
    if (_acks.isNotEmpty) {
      final n = _acks.removeAt(0);
      await send(HandAck(handNumber: n));
      return true;
    }
    final ps = lastPokerState;
    if (ps != null && lastRoom?.info.game == 'poker') {
      return _stepPoker(ps);
    }
    final s = lastState;
    if (!playMoves || s == null || s.legal.isEmpty) return false;
    if (s.stateVersion <= _lastActedVersion) return false;
    _lastActedVersion = s.stateVersion;
    final move = s.legal[rng.nextInt(s.legal.length)];
    final msg = ActionMsg(
        rid: 'r$_actionNo',
        actionId: nextActionId(),
        expectedVersion: s.stateVersion,
        move: move);
    await send(msg);
    if (rng.nextDouble() < resendProbability) await send(msg);
    return true;
  }

  /// A random legal poker move: mostly check/call, sometimes a random
  /// amount inside the raise range, rarely all-in, else fold.
  Future<bool> _stepPoker(PokerStateMsg s) async {
    if (!playMoves || s.legal.isEmpty) return false;
    if (s.stateVersion <= _lastActedVersion) return false;
    _lastActedVersion = s.stateVersion;
    final l = s.legal;
    final roll = rng.nextInt(100);
    final PokerMove move;
    final r = l.raise;
    if (r != null && roll < 15) {
      move = r.moveTo(r.min + rng.nextInt(r.max - r.min + 1));
    } else if (l.canAllIn && roll < 18) {
      move = const AllInMove();
    } else if (l.canCheck) {
      move = const CheckMove();
    } else if (l.canCall && roll < 75) {
      move = const CallMove();
    } else {
      move = l.canFold ? const FoldMove() : l.moves.first;
    }
    final msg = PokerActionMsg(
        rid: 'r$_actionNo',
        actionId: nextActionId(),
        expectedVersion: s.stateVersion,
        move: move);
    await send(msg);
    if (rng.nextDouble() < resendProbability) await send(msg);
    return true;
  }
}

/// Runs the simulation until [done]: lets clients act, waits for every
/// actor to go idle, otherwise jumps the fake clock to the next timer.
Future<int> drive({
  required FakeClock clock,
  required Iterable<RoomActor> Function() actors,
  required List<SimClient> clients,
  required bool Function() done,
  int maxSteps = 500000,
}) async {
  Future<void> idle() async {
    for (final a in actors().toList()) {
      await a.whenIdle();
    }
  }

  for (var i = 0; i < maxSteps; i++) {
    await idle();
    if (done()) return i;
    var acted = false;
    for (final c in clients) {
      if (await c.step()) acted = true;
    }
    if (acted) continue;
    if (!clock.advanceToNextTimer()) {
      await idle();
      for (final c in clients) {
        if (await c.step()) acted = true;
      }
      if (acted || done()) continue;
      throw StateError('Simulation stuck: no timers and nobody can act.');
    }
  }
  throw StateError('Simulation did not finish in $maxSteps steps.');
}

/// A fast, deterministic bot set for tests (HardBot is slow for hundreds of
/// matches): Easy = MediumBot, Hard = EasyBot-like MediumBot variant.
Bot fastTestBot(BotDifficulty d) =>
    d == BotDifficulty.easy ? const MediumBot() : const MediumBot(bidAdjust: 0);

/// A fast, deterministic poker bot set for tests: Easy = EasyPokerBot,
/// Hard = HardPokerBot with few Monte Carlo samples.
PokerBot fastTestPokerBot(BotDifficulty d) => d == BotDifficulty.easy
    ? const EasyPokerBot()
    : const HardPokerBot(iterations: 40);
