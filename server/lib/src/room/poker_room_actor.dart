part of 'room_actor.dart';

/// The single writer of one **poker** room (No-Limit Hold'em sit-and-go,
/// `PokerConfig.minSeats..maxSeats` seats).
///
/// It is a [RoomActor] and shares everything that is not about the game
/// itself: the mailbox, the atomic commit path (`_commit`), connections,
/// the lobby (join, sit, swap, kick, ready, setBots, leave, host
/// migration), the room fan-out, the hand pause gate, close / evict /
/// stop, and every [RoomControl] method the [TimerPolicy] uses. Only the
/// game hooks differ:
///
/// - moves are `pokerAction` (a `PokerMove`), applied with
///   `PokerEngine.apply` in [_pokerAction], with the same guarantees as
///   29's `_action`: dedupe of human `actionId`s (persisted per seat),
///   cached rejections, stale-version rejection by the engine, commit
///   before fan-out;
/// - clients get `pokerState` (their own `PokerSeatView` only);
/// - a turn timeout checks (if allowed) or folds for the human;
/// - a reclaim hands the seat back at the next **hand** boundary;
/// - after each hand the room pauses for `config.pokerHandPause` or until
///   every connected human sends `handAck`;
/// - busted players keep their seat and watch (their view has no hole
///   cards; the engine never gives them the turn);
/// - at match end the room goes back to the lobby in the same commit; the
///   winner's seat gets `wins + 1`, every human's `ready` is reset (rematch
///   votes), and `room.poker` keeps the finished state for the results;
/// - the host can change the seat count in the lobby (`setSeats`).
class PokerRoomActor extends RoomActor {
  PokerRoomActor({
    required super.room,
    required super.revision,
    required super.store,
    required super.bots,
    required super.clock,
    required super.config,
    required super.ids,
    super.policy,
    super.listener,
    super.log,
  }) {
    _resumeHandPause();
  }

  /// A room loaded from the store whose last commit ended a hand less than
  /// `pokerHandPause` ago is still in the pause after that hand: restart
  /// the pause for the time that is left (it is not persisted), so bots and
  /// turn timers keep waiting exactly as they would have.
  void _resumeHandPause() {
    final s = _ps;
    if (_room.status != RoomStatus.playing ||
        s == null ||
        s.phase == PokerPhase.matchEnd ||
        s.recentHandResults.isEmpty) {
      return;
    }
    final until = _room.updatedAtMs + config.pokerHandPause.inMilliseconds;
    if (until <= _now) return;
    _startGate(s.recentHandResults.last.handNumber, untilMs: until);
  }

  /// The state before / the action of the last accepted poker action (for
  /// the privacy auditor and diagnostics).
  PokerState? lastPrevPokerState;
  PokerAction? lastPokerAction;

  PokerState? get _ps => _room.poker?.state;

  @override
  bool get _hasMatch => _room.poker != null;

  @override
  GameProgress? get progress {
    final s = _room.status == RoomStatus.playing ? _ps : null;
    if (s == null) return null;
    return GameProgress(
      version: s.stateVersion,
      turn: s.turn,
      handNumber: s.handNumber,
      phase: s.phase.name,
      over: s.phase == PokerPhase.matchEnd,
      canSkip: false,
    );
  }

  @override
  Duration get _handPauseLength => config.pokerHandPause;

  // ---------------------------------------------------------------- lobby

  @override
  List<int> _joinOrder() => [for (var i = 0; i < _room.seatCount; i++) i];

  @override
  Room _withNewMatch(Room r, int matchNo) {
    // Nothing of the last match may pace the new match's bots (a street
    // delay) or feed the auditor.
    lastPrevPokerState = null;
    lastPokerAction = null;
    final state = PokerEngine.newMatch(
        matchSeed: ids.matchSeed(), config: PokerConfig(seats: r.seatCount));
    return r.copyWith(
        poker: PokerMatch(state: state, matchNo: matchNo, startedAtMs: _now));
  }

  /// `setSeats{seats}`: host only, lobby only. Growing adds empty seats at
  /// the end. Shrinking drops the last seats: bots there are removed, and
  /// a human there is **moved** to the lowest free seat that remains (an
  /// empty seat first, else one held by a bot, which is removed). If there
  /// are more humans than the new count, it is refused with `room_full`.
  /// A finished match's state is dropped (its seats no longer match).
  @override
  Future<void> _setSeats(String uid, SetSeats msg, Outbox out) async {
    _requireLobby();
    _requireHost(uid);
    final n = msg.seats;
    final cur = _room.seats;
    if (n == cur.length) {
      out.send(RoomMsg(re: msg.rid, info: roomInfoFor(uid)));
      return;
    }
    final List<Seat> seats;
    if (n > cur.length) {
      seats = [...cur, for (var i = cur.length; i < n; i++) Seat.empty];
    } else {
      seats = cur.sublist(0, n).toList();
      final movers = [
        for (var i = n; i < cur.length; i++)
          if (cur[i].isHuman) cur[i]
      ];
      final free = [
        for (var i = 0; i < n; i++)
          if (seats[i].isEmpty) i,
        for (var i = 0; i < n; i++)
          if (seats[i].isBot) i,
      ];
      if (movers.length > free.length) {
        throw const ProtocolException(
            ErrorCode.roomFull, 'Too many players for that many seats.');
      }
      final targets = free.take(movers.length).toList()..sort();
      for (var k = 0; k < movers.length; k++) {
        seats[targets[k]] = movers[k];
      }
    }
    final next = _room.copyWith(
      seats: seats,
      dedupe: [for (final _ in seats) <DedupeEntry>[]],
      clearPoker: true,
    );
    if (!await _commitLobby(next)) return;
    _broadcastRoom(reUid: uid, re: msg.rid);
  }

  // ---------------------------------------------------------------- fan-out

  /// The `pokerState` message for [seat] (its own view only).
  PokerStateMsg pokerStateFor(int seat, {String? re}) {
    final s = _ps!;
    final me = _room.seats[seat];
    final legal = _room.status == RoomStatus.playing &&
            me.control == SeatControl.human &&
            s.turn == seat
        ? PokerEngine.legalActions(s, seat)
        : PokerLegalActions.none;
    final deadline = policy.turnDeadlineMs();
    final gate = _gate;
    return PokerStateMsg(
      re: re,
      roomId: _room.roomId,
      stateVersion: s.stateVersion,
      view: PokerEngine.viewFor(s, seat),
      legal: legal,
      turnSeat: s.turn,
      turnDeadline: deadline,
      turnLimitMs: deadline == null
          ? null
          : config.turnTimeoutFor(s.phase.name).inMilliseconds,
      pauseUntil: gate?.untilMs,
      handAck: gate == null ? null : _handAckStatus(gate),
      serverNow: _now,
      seats: [
        for (var i = 0; i < _room.seats.length; i++)
          SeatStatus(
            seat: i,
            control: _room.seats[i].control.name,
            connected: _room.seats[i].isBot || isConnected(i),
            away: _room.seats[i].away,
          )
      ],
    );
  }

  @override
  void _broadcastState(List<PublicEvent> events,
      {List<GameAction> actions = const []}) {
    if (!_hasMatch) return;
    _outboxes.forEach((uid, out) {
      final seat = _room.seatOf(uid);
      if (seat != null) out.send(pokerStateFor(seat));
    });
  }

  @override
  void _sendState(int seat, Outbox out, {String? re}) {
    if (_hasMatch) out.send(pokerStateFor(seat, re: re));
  }

  // ------------------------------------------------------------- the match

  /// Between hands: the pause after a hand (the next hand has been dealt,
  /// but nobody has acted in it yet).
  @override
  bool get _atReclaimBoundary => _gate != null;

  @override
  Future<void> _onAction(int seat, ActionMsg msg, Outbox out) async =>
      throw const ProtocolException(
          ErrorCode.badRequest, 'This is a poker room: send pokerAction.');

  @override
  Future<void> _onPokerAction(int seat, PokerActionMsg msg, Outbox out) =>
      _pokerAction(
        seat: seat,
        actionId: msg.actionId,
        expectedVersion: msg.expectedVersion,
        move: msg.move,
        source: ActionSource.human,
        replyTo: out,
        re: msg.rid,
      );

  ErrorCode _pokerRejectCode(PokerRejectCode c) => switch (c) {
        PokerRejectCode.wrongVersion => ErrorCode.staleVersion,
        PokerRejectCode.notYourTurn => ErrorCode.notYourTurn,
        PokerRejectCode.illegalMove => ErrorCode.illegalMove,
        PokerRejectCode.matchOver => ErrorCode.matchOver,
      };

  /// The one path for every poker action (human, bot, timeout). Mirrors
  /// 29's `_action`; see the class comment.
  Future<void> _pokerAction({
    required int seat,
    required String actionId,
    required int expectedVersion,
    required PokerMove move,
    required ActionSource source,
    Outbox? replyTo,
    String? re,
    bool countsAsTimeout = true,
  }) async {
    if (_gone) return;
    final human = source == ActionSource.human;
    final m = _room.poker;
    int curVersion() => _room.poker?.state.stateVersion ?? 0;
    void reply(ActionResult r) {
      replyTo?.send(r);
      if (replyTo != null) _sendState(seat, replyTo);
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

    final action = PokerAction(
        seat: seat,
        move: move,
        actionId: actionId,
        expectedVersion: expectedVersion);
    final prevState = m.state;
    final result = PokerEngine.apply(prevState, action);
    if (result is PokerRejected) {
      final fallback = _fallbackMove(prevState, seat);
      if (source == ActionSource.bot &&
          result.code == PokerRejectCode.illegalMove &&
          move != fallback) {
        // A bot must never stall the table: play check / fold instead.
        _log('room $roomId: bot chose an illegal move $move; '
            'playing $fallback');
        return _pokerAction(
          seat: seat,
          actionId: actionId,
          expectedVersion: expectedVersion,
          move: fallback,
          source: source,
          countsAsTimeout: countsAsTimeout,
        );
      }
      if (human) {
        final r = ActionResult(
            actionId: actionId,
            accepted: false,
            code: _pokerRejectCode(result.code),
            stateVersion: curVersion());
        _cacheRejected(key, r);
        reply(ActionResult(
            re: re,
            actionId: r.actionId,
            accepted: false,
            code: r.code,
            stateVersion: r.stateVersion));
      } else {
        _log('room $roomId: dropped ${source.name} poker action: $result');
      }
      return;
    }
    final nextState = (result as PokerAccepted).state;
    final handEnded = nextState.recentHandResults.isNotEmpty;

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
    // Pending reclaims take effect at a hand boundary.
    if (handEnded) {
      for (var i = 0; i < seats.length; i++) {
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
      poker: m.withState(nextState),
      seats: seats,
      dedupe: dedupe,
    );
    final matchOver = nextState.phase == PokerPhase.matchEnd;
    if (matchOver) next = _pokerPostMatch(next, nextState.winner!);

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

    lastPrevPokerState = prevState;
    lastPokerAction = action;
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
    } else if (handEnded) {
      _startGate(nextState.recentHandResults.last.handNumber);
    } else if (_gate != null && _allAcked(_gate!)) {
      // Acting in the pause counts as the ack; with that, every connected
      // human has acked: the pause is over (the commit hooks below restart
      // the turn timer and the bots).
      _cancelGate();
    }
    _broadcastState(const []);
    final seatsChanged = !_sameControl(prevRoom.seats, _room.seats);
    if (matchOver || seatsChanged) _broadcastRoom();
    listener?.onRoomChanged(this);
    policy.onCommitted(CommitInfo(
        prev: prevRoom, next: _room, source: source, actionSeat: seat));
    _scheduleBot();
  }

  /// Check if allowed, else fold: always legal for the seat on turn.
  PokerMove _fallbackMove(PokerState s, int seat) =>
      PokerEngine.legalActions(s, seat).canCheck
          ? const CheckMove()
          : const FoldMove();

  /// The bot's move for [job], or check / fold if the bot fails.
  Future<PokerMove> _decidePoker(PokerBotJob job) async {
    try {
      return await bots.decidePoker(job);
    } catch (e, st) {
      _log('room $roomId: poker bot failed: $e\n$st');
      return _fallbackMove(job.state, job.seat);
    }
  }

  bool _allAcked(_HandGate g) {
    for (var i = 0; i < _room.seats.length; i++) {
      if (isConnected(i) && !g.acked.contains(i)) return false;
    }
    return true;
  }

  /// Match over: back to the (post-match) lobby with the same seats.
  Room _pokerPostMatch(Room r, int winner) => r.copyWith(
        status: RoomStatus.lobby,
        seats: [
          for (final (i, s) in r.seats.indexed)
            if (s.isHuman && s.leftMatch)
              Seat.empty
            else if (s.isHuman)
              s.copyWith(
                  ready: false,
                  control: SeatControl.human,
                  away: false,
                  timeouts: 0,
                  pendingReclaim: false,
                  wins: i == winner ? s.wins + 1 : null)
            else
              s.copyWith(wins: i == winner ? s.wins + 1 : null)
        ],
      );

  /// A timed-out human checks when allowed, else folds. A bot-controlled
  /// seat (Skip does not exist in poker) plays its bot.
  @override
  Future<void> _autoMove(int seat, int expectedVersion,
      {required BotDifficulty difficulty,
      required bool countsAsTimeout,
      required bool batch}) async {
    final m = _room.poker;
    if (_gone || _room.status != RoomStatus.playing || m == null) return;
    final s = m.state;
    if (s.stateVersion != expectedVersion || s.turn != seat) return;
    final human = _room.seats[seat].control == SeatControl.human;
    final PokerMove move;
    if (human) {
      move = _fallbackMove(s, seat);
    } else {
      move = await _decidePoker(PokerBotJob(
          roomId: roomId, state: s, seat: seat, difficulty: difficulty));
      if (_gone) return;
    }
    await _pokerAction(
      seat: seat,
      actionId: human ? 'to-$expectedVersion' : 'bot-$expectedVersion',
      expectedVersion: expectedVersion,
      move: move,
      source: human ? ActionSource.timeout : ActionSource.bot,
      countsAsTimeout: countsAsTimeout,
    );
  }

  // ------------------------------------------------------------------ bots

  @override
  bool get _botMayMove {
    if (_gone || _gate != null) return false;
    if (_room.status != RoomStatus.playing) return false;
    final s = _ps;
    if (s == null || s.phase == PokerPhase.matchEnd || s.turn == null) {
      return false;
    }
    if (_room.seats[s.turn!].control != SeatControl.bot) return false;
    return anyHumanConnected;
  }

  @override
  void _scheduleBot() {
    _botTimer?.cancel();
    _botTimer = null;
    if (!_botMayMove) return;
    final s = _ps!;
    final seat = s.turn!;
    final version = s.stateVersion;
    var ms = config.botDelay.inMilliseconds +
        ids.jitterMs(config.botJitter.inMilliseconds);
    // A new street was just dealt: let the cards land first.
    final prev = lastPrevPokerState;
    if (prev != null &&
        prev.handNumber == s.handNumber &&
        prev.board.length != s.board.length) {
      ms += config.trickHold.inMilliseconds;
    }
    _botTimer = clock.timer(Duration(milliseconds: ms), () {
      _botTimer = null;
      _runPokerBot(seat, version);
    });
  }

  void _runPokerBot(int seat, int version) {
    if (!_botMayMove) return;
    final s = _ps!;
    if (s.stateVersion != version || s.turn != seat) return;
    final job = PokerBotJob(
        roomId: roomId, state: s, seat: seat, difficulty: _room.botDifficulty);
    late final Future<void> f;
    f = () async {
      try {
        final move = await _decidePoker(job);
        await _run(() => _pokerAction(
              seat: seat,
              actionId: 'bot-$version',
              expectedVersion: version,
              move: move,
              source: ActionSource.bot,
            ));
      } catch (e, st) {
        _log('room $roomId: poker bot failed: $e\n$st');
      } finally {
        if (identical(_botInFlight, f)) _botInFlight = null;
      }
    }();
    _botInFlight = f;
  }
}
