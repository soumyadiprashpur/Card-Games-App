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
import '../protocol/client_messages.dart' show BotDifficulty;
import '../protocol/errors.dart';
import '../protocol/events.dart';
import 'room_model.dart';

enum ActionSource { human, bot, timeout }

/// The game-independent facts a policy needs about the match in play
/// (29 or poker). See [RoomControl.progress].
class GameProgress {
  const GameProgress({
    required this.version,
    required this.turn,
    required this.handNumber,
    required this.phase,
    required this.over,
    required this.canSkip,
  });

  /// `stateVersion` of the match.
  final int version;

  /// Seat on turn, or null.
  final int? turn;
  final int handNumber;

  /// Phase name (29: `Phase.name`; poker: `PokerPhase.name`), for
  /// `ServerConfig.turnTimeoutFor`.
  final String phase;

  /// The match has ended.
  final bool over;

  /// Skip (29 only) is offered now.
  final bool canSkip;
}

/// What one commit changed.
class CommitInfo {
  const CommitInfo({
    required this.prev,
    required this.next,
    this.action,
    this.source,
    this.events = const [],
    int? actionSeat,
  }) : _actionSeat = actionSeat;
  final Room prev;
  final Room next;

  /// Set for 29 game actions; null for lobby / control commits and poker.
  final GameAction? action;

  final int? _actionSeat;

  /// The seat that made the game action (29 or poker), else null.
  int? get actionSeat => _actionSeat ?? action?.seat;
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

  /// The match in play, or null unless the room is `playing`.
  GameProgress? get progress;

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

  /// The server plays [seat]'s move with the bot of [difficulty] (default:
  /// the room's), whoever controls the seat. Dropped unless the room is
  /// playing, the version is still [expectedVersion] and [seat] is on turn.
  ///
  /// - A human-controlled seat's move is a `timeout` action `to-<v>`; it
  ///   increments `Seat.timeouts` only if [countsAsTimeout]. A
  ///   bot-controlled seat's move is a `bot` action `bot-<v>`.
  /// - [unpaced] (Skip play-out, server.md §5.6): the fan-out is batched,
  ///   so clients get one `state` per completed trick (with every event of
  ///   the trick) instead of one per move. Held events are flushed before
  ///   any other mailbox command runs and whenever the mailbox runs empty,
  ///   so a run that stops mid-trick never leaves clients stale.
  Future<void> autoMove(
    int seat,
    int expectedVersion, {
    BotDifficulty? difficulty,
    bool countsAsTimeout = true,
    bool unpaced = false,
  });

  /// Re-sends the current `state` to every connected seat without a commit
  /// (e.g. after [RoomPolicy.skipStatus] changed). No-op without a match.
  Future<void> broadcastState();

  /// Hands bot-controlled human [seat] back to its human at the next trick
  /// boundary (poker: the next hand boundary, i.e. at once during the
  /// pause after a hand, else when the current hand ends): at once if the
  /// current trick is empty, else `pendingReclaim`
  /// is set and the hand-back happens inside the commit that completes the
  /// trick. No-op unless playing and the seat is a bot-controlled member
  /// that has not left the match.
  Future<void> reclaimAtBoundary(int seat);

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

  /// A timeout move could not be saved (`storage_unavailable`); the turn
  /// is unchanged and its timer should run again. (Poker rooms.)
  void onAutoMoveFailed() {}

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
