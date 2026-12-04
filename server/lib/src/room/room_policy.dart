/// Extension point for S3 (turn timers, disconnect grace / bot takeover,
/// away marking, host migration on disconnect, idle close, Skip online).
///
/// The actor calls the [RoomPolicy] hooks from inside its mailbox, after
/// the relevant change is committed and fanned out. Hooks must be
/// synchronous and must not throw. To change the room, a policy calls the
/// [RoomControl] methods — each of them enqueues a new mailbox command, so
/// never `await` one inside a hook (it would only resolve after the hook's
/// own command finishes; awaiting is fine from a timer callback).
library;

import 'package:engine_29/engine_29.dart';

import '../clock/clock.dart';
import '../config.dart';
import '../protocol/errors.dart';
import '../protocol/events.dart';
import 'room_model.dart';

enum ActionSource { human, bot, timeout }

/// What one commit changed.
class CommitInfo {
  const CommitInfo({
    required this.prev,
    required this.next,
    this.action,
    this.source,
    this.events = const [],
  });
  final Room prev;
  final Room next;

  /// Set for game actions; null for lobby / control commits.
  final GameAction? action;
  final ActionSource? source;
  final List<PublicEvent> events;
}

/// The room operations a policy may use. All mutating methods run as
/// mailbox commands (serialized with everything else) and are no-ops if
/// their preconditions no longer hold (e.g. the version moved on).
abstract interface class RoomControl {
  Room get room;
  Clock get clock;
  ServerConfig get config;

  /// Whether the human on [seat] has a live connection.
  bool isConnected(int seat);

  /// True while the hand-end pause holds bots and timers.
  bool get handPauseActive;

  /// True if at least one seated human is connected (bots and timers
  /// should not run otherwise).
  bool get anyHumanConnected;

  /// The bot of the room's difficulty plays [seat]'s move, as a `timeout`
  /// action with id `to-<expectedVersion>`. Dropped unless the version is
  /// still [expectedVersion], [seat] is on turn and human-controlled.
  Future<void> timeoutMove(int seat, int expectedVersion);

  /// Gives [seat] (a human seat) to the bot or back to the human at once.
  Future<void> setSeatControl(int seat, SeatControl control, {bool? away});

  /// Moves the host to the earliest-joined connected human (else the
  /// earliest-joined seated human; else closes the room as `empty`).
  Future<void> migrateHost();

  /// Closes the room: `roomClosed{reason}` to everyone, code freed.
  /// Reasons: `idle`, `expired`, `hostClosed`, `empty`.
  Future<void> closeRoom(String reason);

  /// Runs [work] as a mailbox command.
  Future<T> enqueue<T>(Future<T> Function() work);
}

/// Default hooks: no timers, no Skip. S3 subclasses this (e.g.
/// `room/timer_policy.dart`) and the registry is given a factory for it.
class RoomPolicy {
  RoomPolicy();

  /// Called once when the actor is created (or reloaded from the store).
  void bind(RoomControl room) {}

  /// After every successful commit and its fan-out.
  void onCommitted(CommitInfo info) {}

  /// A seated human's connection came up or went down.
  void onConnectionChanged(int seat, bool connected) {}

  /// The hand-end pause ended (all acks or max time).
  void onHandPauseEnded() {}

  /// Epoch ms when the current human turn times out (sent as
  /// `state.turnDeadline`), or null.
  int? turnDeadlineMs() => null;

  /// `state.skip` payload, or null.
  Map<String, Object?>? skipStatus() => null;

  /// Handles `skipVote` (runs inside the mailbox).
  Future<void> onSkipVote(int seat, bool accept) async =>
      throw const ProtocolException(
          ErrorCode.badRequest, 'Skip is not available yet.');

  /// The actor is closing or being evicted; cancel timers.
  void dispose() {}
}
