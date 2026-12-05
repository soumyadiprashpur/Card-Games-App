/// The single writer of one room (server.md §3.3).
///
/// Every input — client commands, bot results, timer fires, connects and
/// disconnects — becomes a command in a FIFO mailbox, processed one at a
/// time and awaited to completion (including the store commit). A change is
/// built as a new immutable [Room], committed to the [RoomStore] together
/// with its revision, dedupe entry and action-log entry, and only then
/// swapped in and fanned out. Nobody sees a change that is not persisted.
library;

import 'dart:async';
import 'dart:collection';

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart';

import '../bots/bot_runner.dart';
import '../clock/clock.dart';
import '../config.dart';
import '../net/outbox.dart';
import '../protocol/client_messages.dart';
import '../protocol/errors.dart';
import '../protocol/events.dart';
import '../protocol/server_messages.dart';
import '../store/room_store.dart';
import 'codes.dart';
import 'events.dart';
import 'room_model.dart';
import 'room_policy.dart';

part 'poker_room_actor.dart';

typedef LogFn = void Function(String message);

/// Told about room changes (the registry keeps its code / membership
/// indexes with it).
abstract interface class RoomListener {
  /// After every successful commit (membership, status or host may differ).
  void onRoomChanged(RoomActor actor);

  /// The room is closed or evicted; drop it from memory.
  void onRoomGone(RoomActor actor);
}

enum _CommitOutcome { ok, unavailable, conflict }

class _HandGate {
  _HandGate(this.handNumber, this.untilMs);
  final int handNumber;
  final int untilMs;
  final Set<int> acked = {};
  ClockTimer? timer;
}

class RoomActor implements RoomControl {
  RoomActor({
    required Room room,
    required int revision,
    required this.store,
    required this.bots,
    required this.clock,
    required this.config,
    required this.ids,
    RoomPolicy? policy,
    this.listener,
    LogFn? log,
  })  : _room = room,
        _revision = revision,
        policy = policy ?? RoomPolicy(),
        _log = log ?? _noLog {
    this.policy.bind(this);
  }

  static void _noLog(String _) {}

  final RoomStore store;
  final BotRunner bots;
  @override
  final Clock clock;
  @override
  final ServerConfig config;
  final IdGenerator ids;
  final RoomPolicy policy;
  final RoomListener? listener;
  final LogFn _log;

  Room _room;
  int _revision;
  bool _gone = false;

  /// uid → newest connection of that seated human.
  final Map<String, Outbox> _outboxes = {};

  Future<void> _tail = Future<void>.value();
  int _queued = 0;

  ClockTimer? _botTimer;
  Future<void>? _botInFlight;
  _HandGate? _gate;
  List<PublicEvent> _lastEvents = const [];

  /// In-memory cache of rejected results: `seat:actionId` → result.
  final LinkedHashMap<String, ActionResult> _rejected = LinkedHashMap();

  /// uid → action ids that belong to an earlier match of this room
  /// (accepted, rejected, or arrived after the match ended), newest last.
  /// A resend of one of them in a later match is answered `match_over` and
  /// never applied, even if its `expectedVersion` happens to match (versions
  /// restart at 0 with every match). Memory only, bounded per uid.
  final Map<String, LinkedHashSet<String>> _oldMatchIds = {};

  /// uid → accepted action ids of the current match (all of them, not only
  /// the last `dedupePerSeat` kept for retries); retired at the next start.
  final Map<String, LinkedHashSet<String>> _matchIds = {};

  static const int _matchIdsPerUid = 1024;

  static void _remember(
      Map<String, LinkedHashSet<String>> into, String? uid, String actionId) {
    if (uid == null) return;
    final ids = into.putIfAbsent(uid, LinkedHashSet<String>.new);
    ids.remove(actionId);
    ids.add(actionId);
    while (ids.length > _matchIdsPerUid) {
      ids.remove(ids.first);
    }
  }

  void _rememberOldMatchId(String? uid, String actionId) =>
      _remember(_oldMatchIds, uid, actionId);

  /// An accepted human action of the current match.
  void _rememberMatchId(int seat, String actionId) =>
      _remember(_matchIds, _room.seats[seat].uid, actionId);

  bool _isOldMatchId(int seat, String actionId) =>
      _oldMatchIds[_room.seats[seat].uid]?.contains(actionId) ?? false;

  /// A new match was committed after [before]: every action id of the
  /// previous match (persisted dedupe and cached rejections) becomes old.
  void _retireMatchIds(Room before) {
    _matchIds.forEach((uid, ids) {
      for (final id in ids) {
        _rememberOldMatchId(uid, id);
      }
    });
    _matchIds.clear();
    for (var i = 0; i < before.seats.length && i < before.dedupe.length; i++) {
      for (final e in before.dedupe[i]) {
        _rememberOldMatchId(before.seats[i].uid, e.actionId);
      }
    }
    for (final key in _rejected.keys) {
      final colon = key.indexOf(':');
      final seat = int.tryParse(key.substring(0, colon));
      if (seat == null || seat >= before.seats.length) continue;
      _rememberOldMatchId(before.seats[seat].uid, key.substring(colon + 1));
    }
  }

  /// The `match_over` answer for an action id of an earlier match.
  ActionResult _oldMatchResult(String? re, String actionId, int version) =>
      ActionResult(
          re: re,
          actionId: actionId,
          accepted: false,
          code: ErrorCode.matchOver,
          stateVersion: version);

  /// The state before / the action of the last accepted game action (used
  /// by the privacy auditor and diagnostics).
  MatchState? lastPrevState;
  GameAction? lastAction;

  /// The game actions whose events are in the `state` being fanned out
  /// (more than one only for a batched Skip trick; for the auditor).
  List<GameAction> lastBroadcastActions = const [];

  /// Events / actions of unpaced moves not sent yet (Skip batching).
  final List<PublicEvent> _heldEvents = [];
  final List<GameAction> _heldActions = [];

  @override
  Room get room => _room;
  int get revision => _revision;
  String get roomId => _room.roomId;
  bool get isGone => _gone;

  // ------------------------------------------------------------ mailbox

  /// Queues [work]. Held (batched) events are flushed before any command
  /// that is not itself [batched], and when the mailbox runs empty.
  Future<T> _run<T>(Future<T> Function() work, {bool batched = false}) {
    final c = Completer<T>();
    _queued++;
    _tail = _tail.then((_) async {
      try {
        if (!batched) _flushHeld();
        c.complete(await work());
      } catch (e, st) {
        c.completeError(e, st);
      } finally {
        _queued--;
        if (_queued == 0) _flushHeld();
      }
    });
    return c.future;
  }

  @override
  Future<T> enqueue<T>(Future<T> Function() work) => _run(work);

  /// Completes when the mailbox is empty and no bot decision is in flight.
  Future<void> whenIdle() async {
    while (true) {
      await _tail;
      final b = _botInFlight;
      if (b != null) {
        await b;
        continue;
      }
      if (_queued == 0) return;
    }
  }

  /// Runs a client command, turning a [ProtocolException] into an `error`
  /// reply and anything else into `internal`.
  Future<void> _client(Outbox out, String? re, Future<void> Function() work) =>
      _run(() async {
        if (_gone) {
          out.send(ErrorMsg(
              re: re,
              code: ErrorCode.roomNotFound,
              message: 'Room is closed.'));
          return;
        }
        try {
          await work();
        } on ProtocolException catch (e) {
          out.send(ErrorMsg.from(e, re: re));
        } catch (e, st) {
          _log('internal error in room $roomId: $e\n$st');
          out.send(ErrorMsg(
              re: re, code: ErrorCode.internal, message: 'Internal error.'));
        }
      });

  // ------------------------------------------------------- public inputs

  /// A seated member (re)connects: newest connection wins. Sends `room`,
  /// plus `state` if a match exists. Unknown uid → `room_not_found`.
  Future<void> attach(String uid, Outbox out, {String? re}) =>
      _client(out, re, () async => _attach(uid, out, re));

  /// Stops the actor for a server shutdown (not a room close: the stored
  /// room stays open and is resumed by the next server). Cancels the bot,
  /// hand-pause and policy timers, drops the connections and refuses every
  /// later command and commit, so a late timer or bot result of a stopped
  /// server can never write to a store a new server is using.
  void stop() {
    if (_gone) return;
    _heldEvents.clear();
    _heldActions.clear();
    _shutdown();
  }

  /// The connection [out] of [uid] went away (ignored if it is not the
  /// newest one).
  Future<void> detach(String uid, Outbox out) => _run(() async {
        if (_gone) return;
        final cur = _outboxes[uid];
        if (cur == null || cur.id != out.id) return;
        _outboxes.remove(uid);
        final seat = _room.seatOf(uid);
        _broadcastRoom();
        if (seat != null) policy.onConnectionChanged(seat, false);
        _checkGate();
        if (_gate != null) _broadcastHandAck();
        _scheduleBot();
      });

  /// `joinRoom` for this room (the registry found it by code).
  Future<void> join(String uid, String name, JoinRoom msg, Outbox out) =>
      _client(out, msg.rid, () => _join(uid, name, msg, out));

  /// Any in-room client message (everything except hello / createRoom /
  /// joinRoom / ping). [uid] comes from the authenticated connection.
  Future<void> handle(String uid, ClientMsg msg, Outbox out) =>
      _client(out, msg.rid, () async {
        final seat = _room.seatOf(uid);
        if (seat == null) {
          throw const ProtocolException(
              ErrorCode.notInRoom, 'You are not in this room.');
        }
        // A connection that was replaced (closed) cannot act any more; any
        // other connection of this uid becomes the current one.
        if (out.isClosed) return;
        if (_outboxes[uid]?.id != out.id) _attach(uid, out, null, quiet: true);
        switch (msg) {
          case ActionMsg():
            await _onAction(seat, msg, out);
          case PokerActionMsg():
            await _onPokerAction(seat, msg, out);
          case SetSeats():
            await _setSeats(uid, msg, out);
          case Sit():
            await _sit(seat, msg, out);
          case Swap():
            await _swap(uid, msg, out);
          case Kick():
            await _kick(uid, msg, out);
          case SetBots():
            await _setBots(uid, msg, out);
          case Ready():
            await _ready(seat, msg, out);
          case Start():
            await _start(uid, msg, out);
          case HandAck():
            _handAck(seat, msg.handNumber);
          case ReclaimSeat():
            await _reclaim(seat, msg, out);
          case SkipVote():
            await policy.onSkipVote(seat, msg.accept);
          case Leave():
            await _leave(uid, seat, msg, out);
          case Hello() || CreateRoom() || JoinRoom() || Ping():
            throw const ProtocolException(
                ErrorCode.badRequest, 'Not a room command.');
        }
      });

  // ----------------------------------------------------- RoomControl (S3)

  @override
  bool isConnected(int seat) {
    final s = _room.seats[seat];
    return s.isMember && _outboxes.containsKey(s.uid);
  }

  @override
  bool get handPauseActive => _gate != null;

  @override
  GameProgress? get progress {
    final s = _room.status == RoomStatus.playing ? _room.match?.state : null;
    if (s == null) return null;
    return GameProgress(
      version: s.stateVersion,
      turn: s.turn,
      handNumber: s.handNumber,
      phase: s.phase.name,
      over: s.phase == Phase.matchEnd,
      canSkip: Engine.canSkip(s),
    );
  }

  /// A match (current, or finished in the post-match lobby) exists.
  bool get _hasMatch => _room.match != null;

  @override
  bool get anyHumanConnected {
    for (var i = 0; i < _room.seats.length; i++) {
      if (isConnected(i)) return true;
    }
    return false;
  }

  @override
  Future<void> timeoutMove(int seat, int expectedVersion) => _run(() async {
        if (_room.seats[seat].control != SeatControl.human) return;
        await _autoMove(seat, expectedVersion,
            difficulty: _room.botDifficulty,
            countsAsTimeout: true,
            batch: false);
      });

  @override
  Future<void> autoMove(
    int seat,
    int expectedVersion, {
    BotDifficulty? difficulty,
    bool countsAsTimeout = true,
    bool unpaced = false,
  }) =>
      _run(
          () => _autoMove(seat, expectedVersion,
              difficulty: difficulty ?? _room.botDifficulty,
              countsAsTimeout: countsAsTimeout,
              batch: unpaced),
          batched: unpaced);

  Future<void> _autoMove(int seat, int expectedVersion,
      {required BotDifficulty difficulty,
      required bool countsAsTimeout,
      required bool batch}) async {
    final m = _room.match;
    if (_gone || _room.status != RoomStatus.playing || m == null) return;
    final s = m.state;
    if (s.stateVersion != expectedVersion || s.turn != seat) return;
    final human = _room.seats[seat].control == SeatControl.human;
    final move = await bots.decide(
        BotJob(roomId: roomId, state: s, seat: seat, difficulty: difficulty));
    if (_gone) return;
    await _action(
      seat: seat,
      actionId: human ? 'to-$expectedVersion' : 'bot-$expectedVersion',
      expectedVersion: expectedVersion,
      move: move,
      source: human ? ActionSource.timeout : ActionSource.bot,
      countsAsTimeout: countsAsTimeout,
      batch: batch,
    );
  }

  @override
  Future<void> broadcastState() => _run(() async {
        if (!_gone) _broadcastState(const []);
      });

  @override
  Future<void> reclaimAtBoundary(int seat) => _run(() async {
        if (_gone || _room.status != RoomStatus.playing) return;
        final s = _room.seats[seat];
        if (!s.isMember || s.leftMatch || s.control != SeatControl.bot) return;
        if (s.pendingReclaim) return;
        try {
          await _reclaimCommit(seat);
        } on ProtocolException catch (e) {
          _log('room $roomId: reclaim not saved: ${e.message}');
        }
      });

  @override
  Future<void> setSeatControl(int seat, SeatControl control, {bool? away}) =>
      _run(() async {
        if (_gone) return;
        final cur = _room.seats[seat];
        if (!cur.isHuman || (cur.leftMatch && control == SeatControl.human)) {
          return;
        }
        final next = _room.withSeat(
            seat,
            cur.copyWith(
                control: control,
                away: away ?? (control == SeatControl.human ? false : cur.away),
                pendingReclaim: false,
                timeouts: control == SeatControl.human ? 0 : cur.timeouts));
        if (await _commitAndNotify(next) != _CommitOutcome.ok) return;
        _broadcastRoom();
        if (_hasMatch) _broadcastState(const []);
        _scheduleBot();
      });

  @override
  Future<void> migrateHost() => _run(() async {
        if (_gone) return;
        final next = _withMigratedHost(_room);
        if (next == null) {
          await _close('empty');
          return;
        }
        if (next.hostUid == _room.hostUid) return;
        final before = _room;
        if (await _commitAndNotify(next) != _CommitOutcome.ok) return;
        _sendHostChanged(before, 'disconnected');
        _broadcastRoom();
      });

  /// `hostChanged` to everyone connected, if the host differs from [before].
  void _sendHostChanged(Room before, String reason) {
    if (before.hostUid == _room.hostUid) return;
    Seat? seatOf(Room r, String? uid) {
      final i = uid == null ? null : r.seatOf(uid);
      return i == null ? null : r.seats[i];
    }

    final from = seatOf(before, before.hostUid);
    final to = seatOf(_room, _room.hostUid);
    final msg = HostChanged(
      playerId: to?.playerId,
      name: to?.name,
      previousPlayerId: from?.playerId,
      previousName: from?.name,
      reason: reason,
    );
    for (final o in _outboxes.values) {
      o.send(msg);
    }
  }

  @override
  Future<void> closeRoom(String reason) => _run(() async {
        if (!_gone) await _close(reason);
      });

  // ------------------------------------------------------------- commits

  int get _now => clock.nowMs();

  StoredRoom _stored(Room r, int revision) => StoredRoom(
        roomId: r.roomId,
        code: r.code,
        status: r.status.name,
        revision: revision,
        memberUids:
            r.status == RoomStatus.closed ? const [] : r.memberUids.toList(),
        snapshot: r.toJson(),
        updatedAtMs: r.updatedAtMs,
        expireAtMs: r.updatedAtMs + config.closedRetention.inMilliseconds,
      );

  /// Commits [next] (atomic with [action]); on success swaps it in.
  Future<_CommitOutcome> _commit(Room next, {CommittedAction? action}) async {
    // A stopped / closed / evicted actor never writes again.
    if (_gone) return _CommitOutcome.conflict;
    next = next.copyWith(updatedAtMs: _now);
    final rev = _revision + 1;
    final row = _stored(next, rev);
    for (var attempt = 1;; attempt++) {
      try {
        await store.commit(RoomCommit(
          room: row,
          expectedRevision: _revision,
          action: action == null
              ? null
              : CommittedAction(
                  roomId: action.roomId,
                  revision: rev,
                  matchNo: action.matchNo,
                  stateVersion: action.stateVersion,
                  seat: action.seat,
                  actionId: action.actionId,
                  source: action.source,
                  move: action.move,
                  atMs: next.updatedAtMs,
                ),
        ));
        _room = next;
        _revision = rev;
        return _CommitOutcome.ok;
      } on StoreConflictException catch (e) {
        _log('room $roomId commit conflict: $e');
        _evict();
        return _CommitOutcome.conflict;
      } on StoreUnavailableException catch (e) {
        _log('room $roomId commit failed (attempt $attempt): $e');
        if (attempt >= config.commitAttempts) return _CommitOutcome.unavailable;
      }
    }
  }

  /// Commit plus listener/policy notification for non-action changes.
  Future<_CommitOutcome> _commitAndNotify(Room next) async {
    final prev = _room;
    final r = await _commit(next);
    if (r == _CommitOutcome.ok) {
      listener?.onRoomChanged(this);
      policy.onCommitted(CommitInfo(prev: prev, next: _room));
    }
    return r;
  }

  /// Lobby commands: commit or answer `storage_unavailable`.
  Future<bool> _commitLobby(Room next) async {
    final r = await _commitAndNotify(next);
    if (r == _CommitOutcome.unavailable) {
      throw const ProtocolException(
          ErrorCode.storageUnavailable, 'Could not save; try again.');
    }
    return r == _CommitOutcome.ok;
  }

  void _evict() {
    for (final o in _outboxes.values) {
      o.send(ErrorMsg(
          code: ErrorCode.roomMoved, message: 'Room moved; reconnect.'));
      o.close(4001, 'room_moved');
    }
    _shutdown();
  }

  void _shutdown() {
    _gone = true;
    _outboxes.clear();
    _botTimer?.cancel();
    _botTimer = null;
    _gate?.timer?.cancel();
    _gate = null;
    policy.dispose();
    listener?.onRoomGone(this);
  }

  Future<void> _close(String reason) async {
    final next = _room.copyWith(status: RoomStatus.closed, closeReason: reason);
    final r = await _commit(next);
    if (r == _CommitOutcome.conflict) return; // already evicted
    if (r == _CommitOutcome.unavailable) {
      // Keep going: the room is closed in memory; the store row expires.
      _log('room $roomId: close not persisted');
      _room = next;
    }
    for (final o in _outboxes.values) {
      o.send(RoomClosed(reason: reason));
    }
    _shutdown();
  }

  // --------------------------------------------------------------- fan-out

  SeatInfoView _seatView(int i) {
    final s = _room.seats[i];
    return SeatInfoView(
      seat: i,
      kind: s.kind.name,
      playerId: s.playerId,
      name: s.name,
      // Before the first match the host counts as ready (it starts the
      // match). After a match, `ready` is everyone's rematch vote, the
      // host's included, so a client can keep showing the result until its
      // player votes (the host can still start without voting).
      ready: s.isBot ||
          (s.isHuman &&
              (s.ready || (s.uid == _room.hostUid && _room.matchNo == 0))),
      connected: s.isBot || isConnected(i),
      control: s.isEmpty ? 'human' : s.control.name,
      away: s.away,
      leftMatch: s.leftMatch,
      wins: _room.isPoker && !s.isEmpty ? s.wins : null,
    );
  }

  RoomInfo roomInfoFor(String? uid) {
    final seat = uid == null ? null : _room.seatOf(uid);
    final hostSeat = _room.hostSeat;
    return RoomInfo(
      roomId: _room.roomId,
      code: _room.code,
      status: _room.status.name,
      hostPlayerId: hostSeat == null ? null : _room.seats[hostSeat].playerId,
      botDifficulty: _room.botDifficulty.name,
      youPlayerId: seat == null ? null : _room.seats[seat].playerId,
      youSeat: seat,
      seats: [for (var i = 0; i < _room.seats.length; i++) _seatView(i)],
      game: _room.game.wire,
      seatCount: _room.seatCount,
      teamWins: _room.teamWins,
      matchNo: _room.matchNo,
      expiresAt: _room.createdAtMs + config.roomMaxAge.inMilliseconds,
      idleClosesAt: _room.status == RoomStatus.lobby && _room.matchNo > 0
          ? _room.updatedAtMs + config.postMatchIdleClose.inMilliseconds
          : null,
    );
  }

  void _broadcastRoom({String? reUid, String? re}) {
    _outboxes.forEach((uid, out) {
      out.send(RoomMsg(re: uid == reUid ? re : null, info: roomInfoFor(uid)));
    });
  }

  /// The `state` message for [seat] (its own view only).
  StateMsg stateFor(int seat, List<PublicEvent> events, {String? re}) {
    final s = _room.match!.state;
    final mySeat = _room.seats[seat];
    final legal = _room.status == RoomStatus.playing &&
            mySeat.control == SeatControl.human &&
            s.turn == seat
        ? Engine.legalActions(s, seat)
        : const <Move>[];
    final deadline = policy.turnDeadlineMs();
    final gate = _gate;
    return StateMsg(
      re: re,
      roomId: _room.roomId,
      stateVersion: s.stateVersion,
      view: Engine.viewFor(s, seat),
      legal: legal,
      turnSeat: s.turn,
      turnDeadline: deadline,
      pauseUntil: gate?.untilMs,
      serverNow: _now,
      canSkip: _room.status == RoomStatus.playing && Engine.canSkip(s),
      skip: policy.skipStatus(),
      turnLimitMs: deadline == null
          ? null
          : config.turnTimeoutFor(s.phase.name).inMilliseconds,
      handAck: gate == null ? null : _handAckStatus(gate),
      seats: [
        for (var i = 0; i < 4; i++)
          SeatStatus(
            seat: i,
            control: _room.seats[i].control.name,
            connected: _room.seats[i].isBot || isConnected(i),
            away: _room.seats[i].away,
          )
      ],
      events: events.length > config.maxEventsPerState
          ? events.sublist(events.length - config.maxEventsPerState)
          : events,
    );
  }

  void _broadcastState(List<PublicEvent> events,
      {List<GameAction> actions = const []}) {
    if (_room.match == null) return;
    if (_heldEvents.isNotEmpty) {
      // Never send a newer state without the held events before it.
      events = [..._heldEvents, ...events];
      actions = [..._heldActions, ...actions];
      _heldEvents.clear();
      _heldActions.clear();
    }
    lastBroadcastActions = actions;
    _outboxes.forEach((uid, out) {
      final seat = _room.seatOf(uid);
      if (seat != null) out.send(stateFor(seat, events));
    });
  }

  /// Sends the held (batched) events, if any.
  void _flushHeld() {
    if (_heldEvents.isEmpty && _heldActions.isEmpty) return;
    if (_gone) {
      _heldEvents.clear();
      _heldActions.clear();
      return;
    }
    _broadcastState(const []);
  }

  HandAckStatus _handAckStatus(_HandGate g) {
    final needed = [
      for (var i = 0; i < _room.seats.length; i++)
        if (isConnected(i)) i
    ];
    return HandAckStatus(
      hand: g.handNumber,
      acked: [
        for (final i in needed)
          if (g.acked.contains(i)) i
      ],
      needed: needed,
    );
  }

  void _sendState(int seat, Outbox out, {String? re}) {
    if (_hasMatch) out.send(stateFor(seat, const [], re: re));
  }

  // --------------------------------------------------------------- attach

  void _attach(String uid, Outbox out, String? re, {bool quiet = false}) {
    final seat = _room.seatOf(uid);
    if (seat == null) {
      throw const ProtocolException(ErrorCode.roomNotFound, 'Room not found.');
    }
    final old = _outboxes[uid];
    if (old != null && old.id != out.id) old.close(4002, 'replaced');
    _outboxes[uid] = out;
    if (!quiet) {
      out.send(RoomMsg(re: re, info: roomInfoFor(uid)));
      _sendState(seat, out);
    }
    if (old == null) {
      // Connection dot changed for everyone else.
      _outboxes.forEach((u, o) {
        if (u != uid) o.send(RoomMsg(info: roomInfoFor(u)));
      });
      policy.onConnectionChanged(seat, true);
      _scheduleBot();
      if (_gate != null) _broadcastHandAck(except: uid);
    }
  }

  // ----------------------------------------------------------------- lobby

  void _requireLobby() {
    if (_room.status != RoomStatus.lobby) {
      throw const ProtocolException(
          ErrorCode.roomInProgress, 'Only possible in the lobby.');
    }
  }

  void _requireHost(String uid) {
    if (uid != _room.hostUid) {
      throw const ProtocolException(
          ErrorCode.notHost, 'Only the host can do that.');
    }
  }

  String _uniqueName(String name, {int? ignoreSeat}) {
    final taken = {
      for (var i = 0; i < _room.seats.length; i++)
        if (i != ignoreSeat && _room.seats[i].isHuman) _room.seats[i].name
    };
    if (!taken.contains(name)) return name;
    for (var n = 2;; n++) {
      final c = '$name ($n)';
      if (!taken.contains(c)) return c;
    }
  }

  Future<void> _join(String uid, String name, JoinRoom msg, Outbox out) async {
    if (_room.bannedUids.contains(uid)) {
      throw const ProtocolException(ErrorCode.roomNotFound, 'Room not found.');
    }
    if (_room.seatOf(uid) != null) {
      _attach(uid, out, msg.rid); // already seated: a resume
      return;
    }
    if (_room.status == RoomStatus.playing) {
      throw const ProtocolException(
          ErrorCode.roomInProgress, 'This room is already playing.');
    }
    int? seat;
    if (msg.seat != null) {
      _requireSeatIndex(msg.seat!);
      if (!_room.seats[msg.seat!].isEmpty) {
        throw const ProtocolException(
            ErrorCode.seatTaken, 'That seat is taken.');
      }
      seat = msg.seat;
    } else {
      for (final i in _joinOrder()) {
        if (_room.seats[i].isEmpty) {
          seat = i;
          break;
        }
      }
    }
    if (seat == null) {
      throw const ProtocolException(ErrorCode.roomFull, 'The room is full.');
    }
    final next = _room
        .withSeat(
            seat,
            Seat(
              kind: SeatKind.human,
              uid: uid,
              name: _uniqueName(name),
              playerId: 'p${_room.nextPlayerNo}',
              joinedAtMs: _now,
            ))
        .copyWith(nextPlayerNo: _room.nextPlayerNo + 1);
    if (!await _commitLobby(next)) return;
    _outboxes[uid] = out;
    _broadcastRoom(reUid: uid, re: msg.rid);
    policy.onConnectionChanged(seat, true);
  }

  /// Seats tried, in order, for a `joinRoom` without a seat. 29: the host's
  /// partner first.
  List<int> _joinOrder() {
    final host = _room.hostSeat;
    return [
      if (host != null) Seats.partner(host),
      for (var i = 0; i < 4; i++) i,
    ];
  }

  /// `bad_request` for a seat index this room does not have (the session
  /// parses seats up to `maxSeatIndex` for every room).
  void _requireSeatIndex(int seat) {
    if (seat >= _room.seatCount) {
      throw const ProtocolException(
          ErrorCode.badRequest, 'This room has no such seat.');
    }
  }

  Future<void> _sit(int seat, Sit msg, Outbox out) async {
    _requireLobby();
    _requireSeatIndex(msg.seat);
    if (msg.seat == seat) {
      out.send(RoomMsg(re: msg.rid, info: roomInfoFor(_room.seats[seat].uid)));
      return;
    }
    if (!_room.seats[msg.seat].isEmpty) {
      throw const ProtocolException(ErrorCode.seatTaken, 'That seat is taken.');
    }
    final me = _room.seats[seat];
    final next = _room.withSeat(msg.seat, me).withSeat(seat, Seat.empty);
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: me.uid, re: msg.rid);
  }

  Future<void> _swap(String uid, Swap msg, Outbox out) async {
    _requireLobby();
    _requireHost(uid);
    _requireSeatIndex(msg.a);
    _requireSeatIndex(msg.b);
    if (msg.a == msg.b) {
      throw const ProtocolException(
          ErrorCode.badRequest, 'Pick two different seats.');
    }
    final a = _room.seats[msg.a], b = _room.seats[msg.b];
    final next = _room.withSeat(msg.a, b).withSeat(msg.b, a);
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: uid, re: msg.rid);
  }

  Future<void> _kick(String uid, Kick msg, Outbox out) async {
    _requireLobby();
    _requireHost(uid);
    final seat = _room.seatOfPlayer(msg.playerId);
    if (seat == null) {
      throw const ProtocolException(ErrorCode.badRequest, 'No such player.');
    }
    final target = _room.seats[seat];
    if (target.uid == uid) {
      throw const ProtocolException(
          ErrorCode.badRequest, 'You cannot remove yourself.');
    }
    var next = _room.withSeat(seat, Seat.empty);
    if (target.isHuman) {
      next = next.copyWith(bannedUids: [..._room.bannedUids, target.uid!]);
    }
    if (!await _commitLobby(next)) return;
    if (target.isHuman) {
      final o = _outboxes.remove(target.uid);
      o?.send(const Kicked());
    }
    _broadcastRoom(reUid: uid, re: msg.rid);
  }

  Future<void> _setBots(String uid, SetBots msg, Outbox out) async {
    _requireLobby();
    _requireHost(uid);
    final next = _room.copyWith(botDifficulty: msg.botDifficulty);
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: uid, re: msg.rid);
  }

  /// `setSeats` (poker rooms only; see [PokerRoomActor]).
  Future<void> _setSeats(String uid, SetSeats msg, Outbox out) async =>
      throw const ProtocolException(
          ErrorCode.badRequest, 'Only a poker room can change its seats.');

  Future<void> _ready(int seat, Ready msg, Outbox out) async {
    _requireLobby();
    final next =
        _room.withSeat(seat, _room.seats[seat].copyWith(ready: msg.ready));
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: _room.seats[seat].uid, re: msg.rid);
  }

  Future<void> _start(String uid, Start msg, Outbox out) async {
    _requireLobby();
    _requireHost(uid);
    // Offline humans block the start unless the host asked for a bot in
    // their seats (`botForAbsent`); connected humans must be ready.
    final absent = <int>{};
    for (var i = 0; i < _room.seats.length; i++) {
      final s = _room.seats[i];
      if (!s.isHuman || s.uid == uid) continue;
      if (!isConnected(i) && msg.botForAbsent) {
        absent.add(i);
      } else if (!s.ready || !isConnected(i)) {
        throw const ProtocolException(
            ErrorCode.notReady, 'Every player must be ready and connected.');
      }
    }
    var playerNo = _room.nextPlayerNo;
    final seats = <Seat>[
      for (final (i, s) in _room.seats.indexed)
        if (s.isEmpty)
          Seat(
            kind: SeatKind.bot,
            name: 'Bot',
            playerId: 'p${playerNo++}',
            control: SeatControl.bot,
            ready: true,
          )
        else if (s.isBot)
          s
        else
          // An absent player's seat starts with the bot; it is handed back
          // automatically when they reconnect (timer policy reclaim).
          s.copyWith(
              control: absent.contains(i) ? SeatControl.bot : SeatControl.human,
              away: false,
              timeouts: 0,
              pendingReclaim: false),
    ];
    final matchNo = _room.matchNo + 1;
    final next = _withNewMatch(
        _room.copyWith(
          status: RoomStatus.playing,
          seats: seats,
          nextPlayerNo: playerNo,
          matchNo: matchNo,
          dedupe: [for (final _ in seats) <DedupeEntry>[]],
        ),
        matchNo);
    final before = _room;
    if (!await _commitLobby(next)) return;
    _retireMatchIds(before);
    _rejected.clear();
    lastPrevState = null;
    lastAction = null;
    _lastEvents = const [];
    _cancelGate();
    _broadcastRoom(reUid: uid, re: msg.rid);
    _broadcastState(const []);
    _scheduleBot();
  }

  /// [r] (already `playing`, seats filled) with a fresh match.
  Room _withNewMatch(Room r, int matchNo) {
    final firstDealer = _room.match == null
        ? ids.firstDealer()
        : (_room.match!.firstDealer + 1) % 4;
    final state =
        Engine.newMatch(matchSeed: ids.matchSeed(), firstDealer: firstDealer);
    return r.copyWith(
      match: ActiveMatch(
          state: state,
          matchNo: matchNo,
          startedAtMs: _now,
          firstDealer: firstDealer),
    );
  }

  Room? _withMigratedHost(Room r) {
    int? best;
    bool bestConnected = false;
    for (var i = 0; i < r.seats.length; i++) {
      final s = r.seats[i];
      if (!s.isMember || s.uid == r.hostUid) continue;
      final c = _outboxes.containsKey(s.uid);
      final better = best == null ||
          (c && !bestConnected) ||
          (c == bestConnected &&
              (s.joinedAtMs ?? 0) < (r.seats[best].joinedAtMs ?? 0));
      if (better) {
        best = i;
        bestConnected = c;
      }
    }
    if (best == null) {
      // Nobody else: keep the host if still seated, else no host possible.
      return r.seatOf(r.hostUid) != null ? r : null;
    }
    return r.copyWith(hostUid: r.seats[best].uid);
  }

  Future<void> _leave(String uid, int seat, Leave msg, Outbox out) async {
    var next = _room.status == RoomStatus.playing
        ? _room.withSeat(
            seat,
            _room.seats[seat].copyWith(
                control: SeatControl.bot,
                leftMatch: true,
                ready: false,
                pendingReclaim: false))
        : _room.withSeat(seat, Seat.empty);
    if (next.memberUids.isEmpty) {
      _outboxes.remove(uid);
      out.send(Left(re: msg.rid));
      await _close('empty');
      return;
    }
    if (uid == _room.hostUid) {
      final migrated = _withMigratedHostExcluding(next, uid);
      next = migrated;
    }
    final before = _room;
    if (!await _commitLobby(next)) return;
    _outboxes.remove(uid);
    out.send(Left(re: msg.rid));
    _sendHostChanged(before, 'left');
    _broadcastRoom();
    if (_room.status == RoomStatus.playing) {
      _broadcastState(const []);
      _checkGate();
      _scheduleBot();
    }
  }

  Room _withMigratedHostExcluding(Room r, String leaver) {
    // The leaver is no longer a member, so pick among the rest.
    final m = _withMigratedHost(r.copyWith(hostUid: leaver));
    return m ?? r;
  }

  // ------------------------------------------------------------- the match

  Future<void> _reclaim(int seat, ReclaimSeat msg, Outbox out) async {
    if (_room.status != RoomStatus.playing) {
      throw const ProtocolException(
          ErrorCode.matchOver, 'No match in progress.');
    }
    final s = _room.seats[seat];
    if (s.control == SeatControl.human || s.pendingReclaim) {
      // Already human, or the hand-back is already pending: nothing to
      // save; just answer.
      out.send(RoomMsg(re: msg.rid, info: roomInfoFor(s.uid)));
      return;
    }
    await _reclaimCommit(seat, reUid: s.uid, re: msg.rid);
  }

  /// Hands [seat] back now if at a trick boundary, else sets
  /// `pendingReclaim` (applied in `_action` when the trick completes).
  /// Whether a reclaim can hand the seat back now (29: between tricks).
  bool get _atReclaimBoundary => _room.match!.state.currentTrick.isEmpty;

  Future<void> _reclaimCommit(int seat, {String? reUid, String? re}) async {
    final s = _room.seats[seat];
    final atBoundary = _atReclaimBoundary;
    final next = _room.withSeat(
        seat,
        atBoundary
            ? s.copyWith(
                control: SeatControl.human,
                pendingReclaim: false,
                away: false,
                timeouts: 0)
            : s.copyWith(pendingReclaim: true));
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: reUid, re: re);
    if (atBoundary) _broadcastState(const []);
    _scheduleBot();
  }

  void _handAck(int seat, int handNumber) {
    final g = _gate;
    if (g == null || g.handNumber != handNumber) return;
    if (!g.acked.add(seat)) return;
    _checkGate();
    if (identical(_gate, g)) _broadcastHandAck();
  }

  /// The hand-pause ack count changed ("Ready 2/4"): re-send the current
  /// `state` (same version, no commit) to every seat but [except].
  void _broadcastHandAck({String? except}) {
    if (!_hasMatch) return;
    _outboxes.forEach((uid, out) {
      final seat = _room.seatOf(uid);
      if (uid != except && seat != null) _sendState(seat, out);
    });
  }

  void _checkGate() {
    final g = _gate;
    if (g == null) return;
    for (var i = 0; i < _room.seats.length; i++) {
      if (isConnected(i) && !g.acked.contains(i)) return;
    }
    _endGate();
  }

  /// The longest pause after a hand.
  Duration get _handPauseLength => config.handPause;

  /// Starts the pause after [handNumber], until [untilMs] (default: now
  /// plus the pause length).
  void _startGate(int handNumber, {int? untilMs}) {
    _cancelGate();
    final end = untilMs ?? _now + _handPauseLength.inMilliseconds;
    final pause = Duration(milliseconds: end - _now);
    final g = _HandGate(handNumber, end);
    g.timer = clock.timer(pause, () {
      _run(() async {
        if (identical(_gate, g)) _endGate();
      });
    });
    _gate = g;
  }

  void _cancelGate() {
    _gate?.timer?.cancel();
    _gate = null;
  }

  void _endGate() {
    if (_gate == null) return;
    _cancelGate();
    _broadcastState(const []); // pauseUntil cleared
    policy.onHandPauseEnded();
    _scheduleBot();
  }

  /// `action` (a 29 move).
  Future<void> _onAction(int seat, ActionMsg msg, Outbox out) => _action(
        seat: seat,
        actionId: msg.actionId,
        expectedVersion: msg.expectedVersion,
        move: msg.move,
        source: ActionSource.human,
        replyTo: out,
        re: msg.rid,
      );

  /// `pokerAction` (poker rooms only; see [PokerRoomActor]).
  Future<void> _onPokerAction(int seat, PokerActionMsg msg, Outbox out) async =>
      throw const ProtocolException(
          ErrorCode.badRequest, 'This room does not play poker.');

  ErrorCode _rejectCode(RejectCode c) => switch (c) {
        RejectCode.wrongVersion => ErrorCode.staleVersion,
        RejectCode.notYourTurn => ErrorCode.notYourTurn,
        RejectCode.illegalMove => ErrorCode.illegalMove,
        RejectCode.matchOver => ErrorCode.matchOver,
      };

  void _cacheRejected(String key, ActionResult r) {
    _rejected.remove(key);
    _rejected[key] = r;
    while (_rejected.length > config.rejectedCacheSize) {
      _rejected.remove(_rejected.keys.first);
    }
  }

  /// The one path for every game action (human, bot, timeout).
  Future<void> _action({
    required int seat,
    required String actionId,
    required int expectedVersion,
    required Move move,
    required ActionSource source,
    Outbox? replyTo,
    String? re,
    bool countsAsTimeout = true,
    bool batch = false,
  }) async {
    if (_gone) return;
    final human = source == ActionSource.human;
    final m = _room.match;
    int curVersion() => _room.match?.state.stateVersion ?? 0;
    void reply(ActionResult r) {
      replyTo?.send(r);
      _sendStateTo(seat, replyTo, re: null);
    }

    if (_room.status != RoomStatus.playing || m == null) {
      if (human) {
        _rememberOldMatchId(_room.seats[seat].uid, actionId);
        reply(ActionResult(
            re: re,
            actionId: actionId,
            accepted: false,
            code: ErrorCode.matchOver,
            stateVersion: curVersion()));
      }
      return;
    }
    final seatInfo = _room.seats[seat];
    final key = '$seat:$actionId';
    if (human) {
      // 1. Dedupe first: an identical retry gets the original outcome.
      for (final e in _room.dedupe[seat]) {
        if (e.actionId == actionId) {
          reply(ActionResult(
              re: re,
              actionId: actionId,
              accepted: true,
              duplicate: true,
              stateVersion: curVersion()));
          return;
        }
      }
      final cached = _rejected[key];
      if (cached != null) {
        reply(cached.asDuplicate(re: re, stateVersion: curVersion()));
        return;
      }
      if (_isOldMatchId(seat, actionId)) {
        reply(_oldMatchResult(re, actionId, curVersion()));
        return;
      }
      if (seatInfo.control != SeatControl.human) {
        reply(ActionResult(
            re: re,
            actionId: actionId,
            accepted: false,
            code: ErrorCode.seatBotControlled,
            stateVersion: curVersion()));
        return;
      }
    } else if (source == ActionSource.bot) {
      if (seatInfo.control != SeatControl.bot) return;
    } else {
      if (seatInfo.control != SeatControl.human) return;
    }

    final action = GameAction(
        seat: seat,
        move: move,
        actionId: actionId,
        expectedVersion: expectedVersion);
    final prevState = m.state;
    final result = Engine.apply(prevState, action);
    if (result is Rejected) {
      if (human) {
        final r = ActionResult(
            actionId: actionId,
            accepted: false,
            code: _rejectCode(result.code),
            stateVersion: curVersion());
        _cacheRejected(key, r);
        reply(ActionResult(
            re: re,
            actionId: r.actionId,
            accepted: false,
            code: r.code,
            stateVersion: r.stateVersion));
      } else {
        _log('room $roomId: dropped ${source.name} action: $result');
      }
      return;
    }
    final nextState = (result as Accepted).state;

    // Build the next room: state + dedupe + seat bookkeeping, atomically.
    final seats = List<Seat>.of(_room.seats);
    final dedupe = [for (final d in _room.dedupe) List<DedupeEntry>.of(d)];
    if (human) {
      dedupe[seat].add(DedupeEntry(actionId, nextState.stateVersion));
      while (dedupe[seat].length > config.dedupePerSeat) {
        dedupe[seat].removeAt(0);
      }
      seats[seat] = seats[seat].copyWith(away: false, timeouts: 0);
    } else if (source == ActionSource.timeout && countsAsTimeout) {
      seats[seat] = seats[seat].copyWith(timeouts: seats[seat].timeouts + 1);
    }
    // Pending reclaims take effect at a trick boundary.
    if (nextState.currentTrick.isEmpty) {
      for (var i = 0; i < 4; i++) {
        if (seats[i].pendingReclaim) {
          seats[i] = seats[i].copyWith(
              control: SeatControl.human,
              pendingReclaim: false,
              away: false,
              timeouts: 0);
        }
      }
    }
    var next = _room.copyWith(
      match: m.withState(nextState),
      seats: seats,
      dedupe: dedupe,
    );
    final matchOver = nextState.phase == Phase.matchEnd;
    if (matchOver) {
      next = _postMatch(next, nextState.winnerTeam!);
    }

    final prevRoom = _room;
    final outcome = await _commit(next,
        action: CommittedAction(
          roomId: roomId,
          revision: 0, // filled in by _commit
          matchNo: m.matchNo,
          stateVersion: nextState.stateVersion,
          seat: seat,
          actionId: actionId,
          source: source.name,
          move: move.toJson(),
          atMs: 0,
        ));
    if (outcome == _CommitOutcome.conflict) return;
    if (outcome == _CommitOutcome.unavailable) {
      if (human) {
        replyTo?.send(ActionResult(
            re: re,
            actionId: actionId,
            accepted: false,
            code: ErrorCode.storageUnavailable,
            stateVersion: curVersion(),
            retryable: true));
      } else if (source == ActionSource.timeout) {
        // The turn timer has fired; arm it again (and announce the new
        // deadline) so the turn cannot hang until something else happens.
        policy.onAutoMoveFailed();
        _broadcastState(const []);
      } else {
        _scheduleBot();
      }
      return;
    }

    final events = publicEvents(prevState, action, nextState);
    lastPrevState = prevState;
    lastAction = action;
    _lastEvents = events;
    if (human) {
      _rememberMatchId(seat, actionId);
      replyTo?.send(ActionResult(
          re: re,
          actionId: actionId,
          accepted: true,
          stateVersion: nextState.stateVersion));
      _gate?.acked.add(seat);
    }
    if (matchOver) {
      _cancelGate();
    } else if (events.any((e) => e.kind == EventKind.handEnded)) {
      _startGate(prevState.handNumber);
    }
    if (batch && !matchOver && nextState.currentTrick.isNotEmpty) {
      // Skip play-out: hold until the trick completes (or a flush).
      _heldEvents.addAll(events);
      _heldActions.add(action);
    } else {
      _broadcastState(events, actions: [action]);
    }
    final seatsChanged = !_sameControl(prevRoom.seats, _room.seats);
    if (matchOver || seatsChanged) _broadcastRoom();
    listener?.onRoomChanged(this);
    policy.onCommitted(CommitInfo(
        prev: prevRoom,
        next: _room,
        action: action,
        source: source,
        events: events));
    _scheduleBot();
  }

  void _sendStateTo(int seat, Outbox? out, {String? re}) {
    if (out != null) _sendState(seat, out, re: re);
  }

  bool _sameControl(List<Seat> a, List<Seat> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].control != b[i].control || a[i].away != b[i].away) return false;
    }
    return true;
  }

  /// Match over: back to the (post-match) lobby with the same seats.
  Room _postMatch(Room r, int winnerTeam) {
    final wins = List<int>.of(r.teamWins);
    wins[winnerTeam]++;
    return r.copyWith(
      status: RoomStatus.lobby,
      teamWins: wins,
      seats: [
        for (final s in r.seats)
          if (s.isHuman && s.leftMatch)
            Seat.empty
          else if (s.isHuman)
            s.copyWith(
                ready: false,
                control: SeatControl.human,
                away: false,
                timeouts: 0,
                pendingReclaim: false)
          else
            s
      ],
    );
  }

  // ------------------------------------------------------------------ bots

  bool get _botMayMove {
    if (_gone || _gate != null) return false;
    if (_room.status != RoomStatus.playing) return false;
    final s = _room.match?.state;
    if (s == null || s.phase == Phase.matchEnd || s.turn == null) return false;
    if (_room.seats[s.turn!].control != SeatControl.bot) return false;
    return anyHumanConnected;
  }

  void _scheduleBot() {
    _botTimer?.cancel();
    _botTimer = null;
    if (!_botMayMove) return;
    final s = _room.match!.state;
    final seat = s.turn!;
    final version = s.stateVersion;
    var ms = config.botDelay.inMilliseconds +
        ids.jitterMs(config.botJitter.inMilliseconds);
    if (_lastEvents
        .any((e) => e.v == version && e.kind == EventKind.trickWon)) {
      ms += config.trickHold.inMilliseconds;
    }
    if (_lastEvents
        .any((e) => e.v == version && e.kind == EventKind.trumpRevealed)) {
      ms += config.revealPause.inMilliseconds;
    }
    _botTimer = clock.timer(Duration(milliseconds: ms), () {
      _botTimer = null;
      _runBot(seat, version);
    });
  }

  void _runBot(int seat, int version) {
    if (!_botMayMove) return;
    final s = _room.match!.state;
    if (s.stateVersion != version || s.turn != seat) return;
    final job = BotJob(
        roomId: roomId, state: s, seat: seat, difficulty: _room.botDifficulty);
    late final Future<void> f;
    f = () async {
      try {
        final move = await bots.decide(job);
        await _run(() => _action(
              seat: seat,
              actionId: 'bot-$version',
              expectedVersion: version,
              move: move,
              source: ActionSource.bot,
            ));
      } catch (e, st) {
        _log('room $roomId: bot failed: $e\n$st');
      } finally {
        if (identical(_botInFlight, f)) _botInFlight = null;
      }
    }();
    _botInFlight = f;
  }
}
