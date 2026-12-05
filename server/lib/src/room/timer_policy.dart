/// S3: turn timers, timeouts and `away`, disconnect grace / bot takeover,
/// automatic reclaim on reconnect, host migration on a disconnected host,
/// idle close, and Skip online (server.md §3.2, §3.5, §5, §5.6).
///
/// Plugged into the room actor as its [RoomPolicy]
/// (`RoomRegistry(policyFactory: TimerPolicy.new)`). Every hook runs inside
/// the actor's mailbox; every change goes through a [RoomControl] method,
/// which is itself a mailbox command that re-checks its preconditions, so a
/// late or stale timer is harmless. All time comes from `room.clock`.
///
/// Rules implemented here:
/// - **Turn timer.** While a human-controlled seat is on turn, at least one
///   human is connected, and no hand pause or Skip run is active, a timer
///   runs for `config.turnTimeoutFor(phase)` (30 s; 45 s for trump choice).
///   Its deadline is `state.turnDeadline`. On expiry the bot plays the move
///   via [RoomControl.timeoutMove] (`to-<v>`; dropped if the version moved,
///   so a human move and a timeout at the same tick give exactly one
///   commit). The timer is keyed by (match, version, seat): any commit that
///   moves the version, or a control change, gives a fresh timer.
/// - **Away.** After `config.awayAfterTimeouts` consecutive timeouts the seat
///   becomes bot-controlled and `away` until the player sends `reclaimSeat`
///   (control returns at the next trick boundary, S1).
/// - **Disconnect grace.** A human-controlled seat that disconnects during
///   play goes to the bot after `config.disconnectGrace` (its turn timer
///   keeps running meanwhile). A room loaded from the store starts every
///   seat's grace at load time (§3.5). A reconnect within grace cancels it;
///   a reconnect after the takeover reclaims automatically at the next
///   trick boundary (app.md §3.5 step 5) via [RoomControl.reclaimAtBoundary]:
///   the hand-back happens inside the commit that completes the trick.
///   Seats marked `away` (timeouts, not disconnects) still need an explicit
///   `reclaimSeat`. A seat handed back while its player is offline again
///   gets a fresh grace check at once.
/// - **Host migration.** In the lobby, a host disconnected for
///   `config.hostDisconnectMigration` (counted from the disconnect, also if
///   it happened during play) is replaced via [RoomControl.migrateHost],
///   provided another human is connected. Leaving is handled by S1.
/// - **Idle close.** No seated human connected for `config.roomIdleClose`
///   → `roomClosed{idle}`; a post-match lobby with no commit for
///   `config.postMatchIdleClose` → `roomClosed{idle}`. (The [Sweeper] is a
///   backstop for both and also applies `roomMaxAge`.)
/// - **No human connected:** no timer runs and no Skip move is made (the
///   actor already holds bots).
/// - **Skip** (§5.6): see [onSkipVote]. 29 only (poker never offers it).
///
/// The policy is game-independent: it reads the match only through
/// [RoomControl.progress] and loops over `room.seats.length` seats, so the
/// same class drives 29 rooms and poker rooms (2–10 seats). In poker the
/// "trick boundary" for a reclaim is the hand boundary (the actor decides).
library;

import '../clock/clock.dart';
import '../protocol/client_messages.dart' show BotDifficulty;
import '../protocol/errors.dart';
import '../protocol/events.dart';
import 'room_model.dart';
import 'room_policy.dart';

class TimerPolicy extends RoomPolicy {
  TimerPolicy();

  late RoomControl _room;
  bool _disposed = false;

  // Turn timer.
  ClockTimer? _turnTimer;
  String? _turnKey;
  int? _turnDeadline;

  /// A deadline already announced in a `state` before the timer started
  /// (the actor fans out before calling [onCommitted]); the timer then uses
  /// exactly this deadline.
  String? _plannedKey;
  int? _plannedDeadline;

  // Disconnect grace, per seat; when each seat went offline.
  final Map<int, ClockTimer> _grace = {};
  final Map<int, int> _offlineSince = {};

  /// Seats whose grace ran out while no human was connected (the room was
  /// paused); they go to the bot as soon as a human is back.
  final Set<int> _graceDue = {};

  /// Seats whose hand-back has been requested from the actor (until the
  /// commit with `pendingReclaim` or human control shows up).
  final Set<int> _reclaiming = {};

  // Host migration and idle close.
  ClockTimer? _hostTimer;
  String? _hostTimerUid;
  ClockTimer? _idleTimer;
  ClockTimer? _postMatchTimer;
  int? _postMatchFor; // room.updatedAtMs the timer was armed for

  // Skip.
  final Set<int> _votes = {};
  String? _voteHand;
  bool _skipRunning = false;
  String? _skipHand;
  List<int> _skipNeeded = const [];

  // ------------------------------------------------------------- helpers

  Room get _r => _room.room;
  int get _now => _room.clock.nowMs();

  /// The match in play (29 or poker), or null unless playing.
  GameProgress? get _state => _room.progress;

  String? get _handKey {
    final s = _state;
    return s == null ? null : '${_r.matchNo}:${s.handNumber}';
  }

  /// The (match, version, seat) a turn timer should run for now, or null.
  String? _desiredTurnKey() {
    final s = _state;
    if (s == null || s.over) return null;
    final t = s.turn;
    if (t == null) return null;
    final seat = _r.seats[t];
    if (!seat.isHuman || seat.control != SeatControl.human) return null;
    if (_room.handPauseActive || !_room.anyHumanConnected) return null;
    if (_skipRunning && _skipHand == _handKey) return null;
    return '${_r.matchNo}:${s.version}:$t';
  }

  Duration get _turnTimeout => _room.config.turnTimeoutFor(_state!.phase);

  // ----------------------------------------------------------------- hooks

  @override
  void bind(RoomControl room) {
    _room = room;
    final now = _now;
    // A room (re)loaded from the store: every seat starts disconnected
    // (§3.5), so each human-controlled seat's grace starts now.
    for (var i = 0; i < _r.seats.length; i++) {
      final s = _r.seats[i];
      if (s.isMember && !room.isConnected(i)) {
        _offlineSince[i] = now;
        _startGrace(i);
      }
    }
    _syncAll();
  }

  @override
  void onCommitted(CommitInfo info) {
    if (_disposed) return;
    final next = _r;

    // Away after repeated timeouts (not for moves made by a Skip run).
    final a = info.actionSeat;
    if (info.source == ActionSource.timeout && a != null && !_skipRunning) {
      final seat = next.seats[a];
      if (seat.isHuman &&
          seat.control == SeatControl.human &&
          seat.timeouts >= _room.config.awayAfterTimeouts) {
        _room.setSeatControl(a, SeatControl.bot, away: true);
      }
    }

    // End of a Skip run.
    if (_skipRunning &&
        (_handKey != _skipHand ||
            info.events.any((e) => e.kind == EventKind.handEnded))) {
      _endSkip();
    }

    // Votes belong to one hand and only while Skip is offered.
    if (!_skipRunning) {
      final s = _state;
      if (_handKey != _voteHand || s == null || !s.canSkip) {
        _votes.clear();
      }
    }

    // Reclaims after a disconnect takeover, at a trick boundary.
    _requestReclaims();

    // A grace timer only matters for a human-controlled seat in play.
    final s = _state;
    for (final seat in _grace.keys.toList()) {
      final st = next.seats[seat];
      if (s == null || !st.isMember || st.control != SeatControl.human) {
        _grace.remove(seat)?.cancel();
      }
    }
    if (s == null) _graceDue.clear();
    // A seat handed back (pending reclaim) while its player was offline
    // again: run the grace from when they went offline.
    if (s != null) {
      for (var i = 0; i < next.seats.length; i++) {
        final st = next.seats[i];
        if (st.isMember &&
            st.control == SeatControl.human &&
            info.prev.seats[i].control != SeatControl.human &&
            !_room.isConnected(i) &&
            !_grace.containsKey(i) &&
            !_graceDue.contains(i)) {
          _offlineSince.putIfAbsent(i, () => _now);
          _startGrace(i);
        }
      }
    }

    _syncAll();
    _maybeStartSkip();
    _driveSkip();
  }

  @override
  void onConnectionChanged(int seat, bool connected) {
    if (_disposed) return;
    if (connected) {
      _offlineSince.remove(seat);
      _grace.remove(seat)?.cancel();
      _graceDue.remove(seat);
      // Graces that ran out while the room was paused apply now.
      for (final other in _graceDue.toList()) {
        _graceDue.remove(other);
        if (_graceStillApplies(other)) {
          _room.setSeatControl(other, SeatControl.bot);
        }
      }
      // A seat taken by the bot after a disconnect comes back at the next
      // trick boundary (now, if already at one).
      _requestReclaims();
    } else {
      _offlineSince[seat] = _now;
      _reclaiming.remove(seat);
      _startGrace(seat);
    }
    _syncAll();
    _maybeStartSkip();
    _driveSkip();
  }

  @override
  void onHandPauseEnded() {
    if (_disposed) return;
    _syncTurn();
  }

  @override
  void onAutoMoveFailed() {
    if (_disposed) return;
    _cancelTurn();
    _syncTurn();
  }

  @override
  int? turnDeadlineMs() {
    if (_disposed) return null;
    final key = _desiredTurnKey();
    if (key == null) return null;
    if (key == _turnKey && _turnTimer != null) return _turnDeadline;
    if (key == _plannedKey && _plannedDeadline! > _now) {
      return _plannedDeadline;
    }
    _plannedKey = key;
    _plannedDeadline = _now + _turnTimeout.inMilliseconds;
    return _plannedDeadline;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTurn();
    for (final t in _grace.values) {
      t.cancel();
    }
    _grace.clear();
    _hostTimer?.cancel();
    _hostTimer = null;
    _idleTimer?.cancel();
    _idleTimer = null;
    _postMatchTimer?.cancel();
    _postMatchTimer = null;
    _reclaiming.clear();
    _graceDue.clear();
  }

  // ------------------------------------------------------------ turn timer

  void _syncAll() {
    _syncTurn();
    _syncHost();
    _syncIdle();
    _syncPostMatch();
  }

  void _cancelTurn() {
    _turnTimer?.cancel();
    _turnTimer = null;
    _turnKey = null;
    _turnDeadline = null;
  }

  void _syncTurn() {
    if (_disposed) return;
    final key = _desiredTurnKey();
    if (key == null) {
      _cancelTurn();
      _plannedKey = null;
      _plannedDeadline = null;
      return;
    }
    if (key == _turnKey && _turnTimer != null) return;
    _cancelTurn();
    final now = _now;
    final deadline = key == _plannedKey && _plannedDeadline! > now
        ? _plannedDeadline!
        : now + _turnTimeout.inMilliseconds;
    _plannedKey = null;
    _plannedDeadline = null;
    final s = _state!;
    final seat = s.turn!;
    final version = s.version;
    _turnKey = key;
    _turnDeadline = deadline;
    _turnTimer = _room.clock.timer(Duration(milliseconds: deadline - now), () {
      if (_disposed || _turnKey != key) return;
      _turnTimer = null;
      // Dropped by the actor if the version moved or the seat changed.
      _room.timeoutMove(seat, version);
    });
  }

  // ------------------------------------------------- grace and reclaiming

  void _startGrace(int seat) {
    _grace.remove(seat)?.cancel();
    final st = _r.seats[seat];
    if (_state == null || !st.isMember || st.control != SeatControl.human) {
      return;
    }
    final since = _offlineSince[seat] ?? _now;
    final left = since + _room.config.disconnectGrace.inMilliseconds - _now;
    late final ClockTimer t;
    t = _room.clock.timer(Duration(milliseconds: left < 0 ? 0 : left), () {
      if (_disposed || !identical(_grace[seat], t)) return;
      _grace.remove(seat);
      if (!_graceStillApplies(seat)) return;
      if (!_room.anyHumanConnected) {
        _graceDue.add(seat); // paused room: apply when a human is back
        return;
      }
      // Enqueued straight from the timer, so it runs before a turn timeout
      // that falls due at the same instant (which is then dropped: the seat
      // is no longer human-controlled). A reconnect queued before it is
      // healed by the automatic reclaim.
      _room.setSeatControl(seat, SeatControl.bot);
    });
    _grace[seat] = t;
  }

  bool _graceStillApplies(int seat) {
    final cur = _r.seats[seat];
    return _state != null &&
        !_room.isConnected(seat) &&
        cur.isMember &&
        cur.control == SeatControl.human;
  }

  bool _reclaimable(int seat) {
    final st = _r.seats[seat];
    return _state != null &&
        st.isMember &&
        st.control == SeatControl.bot &&
        !st.away &&
        !st.pendingReclaim &&
        _room.isConnected(seat);
  }

  /// Asks the actor to hand every reclaimable seat back at the next trick
  /// boundary (the actor applies it in the boundary commit itself).
  void _requestReclaims() {
    for (var i = 0; i < _r.seats.length; i++) {
      if (!_reclaimable(i)) {
        _reclaiming.remove(i);
      } else if (_reclaiming.add(i)) {
        _room.reclaimAtBoundary(i);
      }
    }
  }

  // ------------------------------------------------------- host and idle

  void _syncHost() {
    final r = _r;
    final hostSeat = r.hostSeat;
    final want = r.status == RoomStatus.lobby &&
        hostSeat != null &&
        !_room.isConnected(hostSeat) &&
        _room.anyHumanConnected;
    if (!want) {
      _hostTimer?.cancel();
      _hostTimer = null;
      _hostTimerUid = null;
      return;
    }
    if (_hostTimer != null && _hostTimerUid == r.hostUid) return;
    _hostTimer?.cancel();
    final uid = r.hostUid;
    final since = _offlineSince[hostSeat] ?? _now;
    final left =
        since + _room.config.hostDisconnectMigration.inMilliseconds - _now;
    _hostTimerUid = uid;
    late final ClockTimer t;
    t = _room.clock.timer(Duration(milliseconds: left < 0 ? 0 : left), () {
      if (_disposed || !identical(_hostTimer, t)) return;
      _hostTimer = null;
      _hostTimerUid = null;
      _room.enqueue(() async {
        final cur = _r;
        final hs = cur.hostSeat;
        if (_disposed ||
            cur.status != RoomStatus.lobby ||
            cur.hostUid != uid ||
            hs == null ||
            _room.isConnected(hs) ||
            !_room.anyHumanConnected) {
          return;
        }
        _room.migrateHost();
      });
    });
    _hostTimer = t;
  }

  void _syncIdle() {
    if (_r.status == RoomStatus.closed || _room.anyHumanConnected) {
      _idleTimer?.cancel();
      _idleTimer = null;
      return;
    }
    if (_idleTimer != null) return;
    late final ClockTimer t;
    t = _room.clock.timer(_room.config.roomIdleClose, () {
      if (_disposed || !identical(_idleTimer, t)) return;
      _idleTimer = null;
      _room.enqueue(() async {
        if (_disposed || _room.anyHumanConnected) return;
        _room.closeRoom('idle');
      });
    });
    _idleTimer = t;
  }

  bool get _postMatchLobby => _r.status == RoomStatus.lobby && _r.matchNo > 0;

  void _syncPostMatch() {
    if (!_postMatchLobby) {
      _postMatchTimer?.cancel();
      _postMatchTimer = null;
      _postMatchFor = null;
      return;
    }
    final at = _r.updatedAtMs;
    if (_postMatchTimer != null && _postMatchFor == at) return;
    _postMatchTimer?.cancel();
    final limit = _room.config.postMatchIdleClose.inMilliseconds;
    final left = at + limit - _now;
    _postMatchFor = at;
    late final ClockTimer t;
    t = _room.clock.timer(Duration(milliseconds: left < 0 ? 0 : left), () {
      if (_disposed || !identical(_postMatchTimer, t)) return;
      _postMatchTimer = null;
      _room.enqueue(() async {
        if (_disposed || !_postMatchLobby || _now - _r.updatedAtMs < limit) {
          return;
        }
        _room.closeRoom('idle');
      });
    });
    _postMatchTimer = t;
  }

  // ------------------------------------------------------------------ Skip

  /// Seats whose acceptance is required: connected, human-controlled human
  /// seats (bots and bot-controlled seats always accept).
  List<int> _neededSeats() => [
        for (var i = 0; i < _r.seats.length; i++)
          if (_r.seats[i].isHuman &&
              _r.seats[i].control == SeatControl.human &&
              _room.isConnected(i))
            i
      ];

  @override
  Map<String, Object?>? skipStatus() {
    if (_disposed) return null;
    final s = _state;
    if (s == null) return null;
    if (_skipRunning && _skipHand == _handKey) {
      return {'votes': List.of(_skipNeeded), 'needed': List.of(_skipNeeded)};
    }
    if (!s.canSkip) return null;
    final votes = _voteHand == _handKey ? (_votes.toList()..sort()) : <int>[];
    return {'votes': votes, 'needed': _neededSeats()};
  }

  /// `skipVote{accept}` (server.md §5.6). Rules:
  /// - Only while `Engine.canSkip(state)`; otherwise `bad_request`.
  /// - Votes count for the current hand only and reset when the hand ends,
  ///   when Skip stops being offered, or on any `accept:false` from a
  ///   human-controlled seat.
  /// - A vote from a bot-controlled seat is ignored (its bot accepts).
  /// - When every connected, human-controlled seat has accepted (and at
  ///   least one vote was cast), the rest of the hand is played out with
  ///   MediumBot (`BotDifficulty.easy`) for every seat, with no pacing, via
  ///   [RoomControl.autoMove] (`unpaced`): each move is a normal commit
  ///   (`to-<v>` for human-controlled seats, `bot-<v>` for bot seats) and
  ///   clients get one `state` per trick. Run moves do not count toward
  ///   `away`. The run pauses while no human is connected.
  /// - A vote change is shown to everyone with [RoomControl.broadcastState]
  ///   (no commit).
  @override
  Future<void> onSkipVote(int seat, bool accept) async {
    final s = _state;
    if (_disposed || s == null || !s.canSkip) {
      throw const ProtocolException(
          ErrorCode.badRequest, 'Skip is not available now.');
    }
    if (_skipRunning && _skipHand == _handKey) return; // already skipping
    if (_voteHand != _handKey) {
      _votes.clear();
      _voteHand = _handKey;
    }
    final st = _r.seats[seat];
    if (st.control != SeatControl.human) return;
    if (accept) {
      _votes.add(seat);
    } else {
      _votes.clear();
    }
    _maybeStartSkip();
    _room.broadcastState();
    _driveSkip();
  }

  /// Starts the Skip run if every needed seat has accepted.
  bool _maybeStartSkip() {
    if (_skipRunning || _votes.isEmpty) return false;
    final s = _state;
    if (s == null || _voteHand != _handKey || !s.canSkip) return false;
    final needed = _neededSeats();
    if (!needed.every(_votes.contains)) return false;
    _skipRunning = true;
    _skipHand = _handKey;
    _skipNeeded = needed;
    _syncTurn(); // no turn timer during the run
    return true;
  }

  /// Plays the next move of a Skip run (any seat, MediumBot, unpaced).
  void _driveSkip() {
    if (!_skipRunning) return;
    final s = _state;
    if (s == null || _handKey != _skipHand) {
      _endSkip();
      return;
    }
    final t = s.turn;
    if (t == null || _room.handPauseActive || !_room.anyHumanConnected) return;
    _room.autoMove(t, s.version,
        difficulty: BotDifficulty.easy, countsAsTimeout: false, unpaced: true);
  }

  void _endSkip() {
    _skipRunning = false;
    _skipHand = null;
    _skipNeeded = const [];
    _votes.clear();
  }
}
