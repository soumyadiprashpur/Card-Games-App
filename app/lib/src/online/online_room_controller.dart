/// The online room: lobby and match state from the server, and every
/// command the UI can send (docs/friends/app.md §4.2–§4.6).
///
/// The server is authoritative. The client never runs `Engine.apply` or
/// `Engine.legalActions` online: it shows the latest [StateMsg] and only
/// enables what `state.legal` allows. See `README.md` in this folder for the
/// API the table adapter (`OnlineTableSource`) builds on.
library;

import 'dart:async';
import 'dart:collection';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:uuid/uuid.dart';

import 'online_providers.dart';
import 'online_store.dart';
import 'protocol.dart';
import 'room_socket.dart';

/// A move sent and not yet answered. Resent with the same [actionId].
/// Exactly one of [move] (29) and [pokerMove] (poker) is set.
class PendingAction {
  const PendingAction({
    required this.actionId,
    required this.expectedVersion,
    this.move,
    this.pokerMove,
    this.resends = 0,
    this.accepted = false,
  });
  final String actionId;
  final int expectedVersion;
  final Move? move;
  final PokerMove? pokerMove;
  final int resends;

  /// The server accepted it; input stays locked until the `state` with the
  /// new version arrives (it follows the `actionResult`).
  final bool accepted;

  PendingAction resent() => PendingAction(
    actionId: actionId,
    expectedVersion: expectedVersion,
    move: move,
    pokerMove: pokerMove,
    resends: resends + 1,
  );

  PendingAction markAccepted() => PendingAction(
    actionId: actionId,
    expectedVersion: expectedVersion,
    move: move,
    pokerMove: pokerMove,
    resends: resends,
    accepted: true,
  );
}

/// The latest authoritative poker snapshot for this seat (poker rooms).
class OnlinePokerMatch {
  const OnlinePokerMatch({
    required this.roomId,
    required this.matchNo,
    required this.stateVersion,
    required this.view,
    required this.legal,
    required this.turnSeat,
    required this.turnDeadline,
    required this.turnLimitMs,
    required this.pauseUntil,
    required this.handAck,
    required this.serverNow,
    required this.seats,
  });

  factory OnlinePokerMatch.from(PokerStateMsg s, int matchNo) =>
      OnlinePokerMatch(
        roomId: s.roomId,
        matchNo: matchNo,
        stateVersion: s.stateVersion,
        view: s.view,
        legal: s.legal,
        turnSeat: s.turnSeat,
        turnDeadline: s.turnDeadline,
        turnLimitMs: s.turnLimitMs,
        pauseUntil: s.pauseUntil,
        handAck: s.handAck,
        serverNow: s.serverNow,
        seats: List.unmodifiable(s.seats),
      );

  final String roomId;
  final int matchNo;
  final int stateVersion;

  /// My seat's view (`view.seat` = my seat): my hole cards only.
  final PokerSeatView view;

  /// Raw `pokerState.legal`; prefer [OnlineRoomState.pokerLegal].
  final PokerLegalActions legal;
  final int? turnSeat;

  /// Server epoch ms; see [OnlineRoomState.turnDeadlineLocal].
  final int? turnDeadline;
  final int? turnLimitMs;

  /// The pause after a hand (server epoch ms), while the results show.
  final int? pauseUntil;
  final HandAckStatus? handAck;
  final int serverNow;
  final List<SeatStatus> seats;

  bool get matchOver => view.phase == PokerPhase.matchEnd;
}

/// The latest authoritative match snapshot for this seat.
class OnlineMatch {
  const OnlineMatch({
    required this.roomId,
    required this.matchNo,
    required this.stateVersion,
    required this.view,
    required this.legal,
    required this.turnSeat,
    required this.turnDeadline,
    required this.pauseUntil,
    required this.serverNow,
    required this.canSkip,
    required this.skip,
    required this.seats,
    required this.events,
    required this.previousView,
    this.turnLimitMs,
    this.handAck,
  });

  factory OnlineMatch.from(StateMsg s, int matchNo, SeatView? previous) =>
      OnlineMatch(
        roomId: s.roomId,
        matchNo: matchNo,
        stateVersion: s.stateVersion,
        view: s.view,
        legal: List.unmodifiable(s.legal),
        turnSeat: s.turnSeat,
        turnDeadline: s.turnDeadline,
        pauseUntil: s.pauseUntil,
        serverNow: s.serverNow,
        canSkip: s.canSkip,
        skip: s.skip,
        seats: List.unmodifiable(s.seats),
        events: List.unmodifiable(s.events),
        previousView: previous,
        turnLimitMs: s.turnLimitMs,
        handAck: s.handAck,
      );

  final String roomId;
  final int matchNo;
  final int stateVersion;
  final SeatView view;

  /// Raw `state.legal`; prefer [OnlineRoomState.legal], which is empty while
  /// input is locked.
  final List<Move> legal;
  final int? turnSeat;

  /// Server epoch ms; see [OnlineRoomState.turnDeadlineLocal].
  final int? turnDeadline;
  final int? pauseUntil;
  final int serverNow;
  final bool canSkip;

  /// Skip votes (`state.skip`): `votes`, `needed`, `count`, `running`.
  /// Null when Skip is not offered.
  final SkipStatus? skip;
  final List<SeatStatus> seats;

  /// The full length (ms) of the turn [turnDeadline] ends (null from older
  /// servers or when there is no deadline).
  final int? turnLimitMs;

  /// Hand-end pause acks ("Ready 2/4"): `hand`, `acked`, `needed`. Set
  /// while [pauseUntil] is (newer servers).
  final HandAckStatus? handAck;

  /// Events of the action that produced this version (empty on a resync).
  final List<RoomEvent> events;

  /// The view just before this one in the same match (null after a resync
  /// gap or at the start), for the trick-collection presentation.
  final SeatView? previousView;

  /// The action's own event (app.md's `lastEvent`), if any.
  RoomEvent? get lastEvent => events.isEmpty ? null : events.last;

  /// True if this version completed a trick (a `trickWon` event).
  bool get completedTrick =>
      events.any((e) => e.kind == RoomEventKind.trickWon);

  bool get matchOver => view.phase == Phase.matchEnd;
}

/// Why the client is no longer in a room (the UI navigates on it).
enum RoomExitKind {
  left,
  kicked,
  closed,
  replaced,
  upgradeRequired,
  authFailed,
}

class RoomExit {
  const RoomExit(this.kind, this.message);
  final RoomExitKind kind;

  /// Friendly text to show (app.md §6).
  final String message;
}

/// The host moved to another player (`hostChanged`), for a one-off toast.
class HostChange {
  const HostChange({
    required this.previousName,
    required this.name,
    required this.reason,
    required this.youAreHost,
  });

  /// Display names (null if unknown).
  final String? previousName;
  final String? name;

  /// `left` or `disconnected`.
  final String reason;

  /// The new host is this client.
  final bool youAreHost;

  /// "Rahul left. Priya is now the host." / "… You are now the host."
  String get message {
    final who = previousName ?? 'The host';
    final first = reason == 'disconnected'
        ? '$who lost connection.'
        : '$who left.';
    final next = youAreHost
        ? 'You are now the host.'
        : '${name ?? 'Someone else'} is now the host.';
    return '$first $next';
  }
}

class OnlineRoomState {
  const OnlineRoomState({
    this.connection = ConnectionStatus.idle,
    this.reconnectAttempt = 0,
    this.rtt,
    this.clockOffsetMs = 0,
    this.uid,
    this.room,
    this.match,
    this.pending,
    this.requestsInFlight = 0,
    this.collecting = false,
    this.handToAck,
    this.error,
    this.errorCode,
    this.notice,
    this.exit,
    this.resuming = false,
    this.hostChange,
    this.nextRetryAt,
    this.serverUnreachable = false,
    this.poker,
    this.pokerResults = const [],
    this.pokerHoleCards = const {},
  });

  final ConnectionStatus connection;

  /// Poker rooms: the latest poker snapshot (kept after the match ends for
  /// the results; cleared when you leave). Null in 29 rooms.
  final OnlinePokerMatch? poker;

  /// Poker: finished hands not yet dismissed with `continuePokerResult()`,
  /// oldest first (also the final hand after the match ends).
  final List<PokerHandResult> pokerResults;

  /// Poker: my hole cards per recent hand number (the view already holds
  /// the next hand's cards when a result shows).
  final Map<int, List<PokerCard>> pokerHoleCards;

  /// Reconnect attempts since the connection was lost (1 for the first
  /// retry, counting up while `reconnecting`); 0 once online again.
  final int reconnectAttempt;

  /// When the next reconnect attempt starts (local time), while
  /// `reconnecting`; null otherwise.
  final DateTime? nextRetryAt;

  /// While not online: the last attempt could not reach the server at all
  /// (server down / no network), not just a dropped socket. Lets the UI say
  /// "Can't reach the server" instead of "Reconnecting…".
  final bool serverUnreachable;
  final Duration? rtt;
  final int clockOffsetMs;

  /// Own uid (from `welcome`).
  final String? uid;

  /// Lobby / seats (also during a match). Null when not in a room.
  final RoomSnapshot? room;

  /// Latest match snapshot (kept after the match ends for the results).
  final OnlineMatch? match;
  final PendingAction? pending;

  /// Lobby requests waiting for their reply.
  final int requestsInFlight;

  /// Set by the UI during its trick-collection animation; incoming game
  /// messages are queued meanwhile and applied in order afterwards.
  final bool collecting;

  /// Hand number whose result is showing and not yet acknowledged.
  final int? handToAck;

  /// Sticky friendly error (cleared by `clearError`).
  final String? error;
  final ErrorCode? errorCode;

  /// Soft one-off message, e.g. "The table changed. Try again."
  final String? notice;

  /// Set when the room is gone for this client (navigate away).
  final RoomExit? exit;

  /// Reconnecting into a saved room ("Rejoining room …").
  final bool resuming;

  /// The last host change, for a toast. `clearHostChange()` clears it.
  final HostChange? hostChange;

  bool get online => connection == ConnectionStatus.online;
  bool get inRoom => room != null;
  int? get mySeat => room?.youSeat;
  bool get isHost => room?.isHost ?? false;
  bool get playing => room?.status == RoomStatus.playing;
  bool get busy => pending != null || requestsInFlight > 0;

  /// My seat is played by a bot (timeout / disconnect takeover).
  bool get mySeatBotControlled {
    final s = mySeat;
    if (s == null || room == null) return false;
    return room!.seats[s].botControlled;
  }

  /// The room plays poker (use [poker], [pokerLegal], [pokerResults]).
  bool get isPoker => room?.isPoker ?? false;

  /// Poker: no input (offline, a move pending, bot-controlled, a result
  /// still showing, or not my turn).
  bool get pokerInputLocked =>
      !online ||
      pending != null ||
      mySeatBotControlled ||
      pokerResults.isNotEmpty ||
      (poker?.legal.isEmpty ?? true);

  /// Poker: what the action bar may enable now (the server's list only).
  PokerLegalActions get pokerLegal =>
      pokerInputLocked ? PokerLegalActions.none : poker!.legal;

  /// Poker: the hand result to show now, if any.
  PokerHandResult? get currentPokerResult =>
      pokerResults.isEmpty ? null : pokerResults.first;

  /// Poker: my hole cards in [currentPokerResult]'s hand, if known.
  List<PokerCard> get pokerResultHoleCards {
    final r = currentPokerResult;
    final me = mySeat;
    if (r == null || me == null) return const [];
    return r.shownFor(me)?.cards ?? pokerHoleCards[r.handNumber] ?? const [];
  }

  /// Poker: the match is over and its last result has been dismissed.
  bool get pokerMatchOver =>
      (poker?.matchOver ?? false) && pokerResults.isEmpty;

  /// No game input: offline, a move pending, collecting, bot-controlled, or
  /// not my turn.
  bool get inputLocked =>
      !online ||
      pending != null ||
      collecting ||
      mySeatBotControlled ||
      (match?.legal.isEmpty ?? true);

  /// What the UI may enable now (only the server's list, never computed).
  List<Move> get legal => inputLocked ? const [] : match!.legal;

  /// Display names per seat: the player's name, "Bot" for bot seats, null
  /// for empty seats.
  List<String?> get names => [
    for (var i = 0; i < (room?.seats.length ?? 4); i++)
      switch (room?.seats[i]) {
        null => null,
        final s when s.isHuman => s.name,
        final s when s.isBot => s.name ?? 'Bot',
        _ => null,
      },
  ];

  /// Whether the per-seat [connected] flags are current: only while this
  /// client is online. Otherwise they are unknown and [connected] reads all
  /// false (no green dots while we are the ones offline).
  bool get seatsConnectionKnown => online;

  /// Connected flag per seat (bots count as connected). All false while
  /// this client is not online (see [seatsConnectionKnown]).
  List<bool> get connected => [
    for (var i = 0; i < (room?.seats.length ?? 4); i++)
      switch (room?.seats[i]) {
        _ when !online => false,
        null => false,
        final s when s.isBot => true,
        final s => s.connected,
      },
  ];

  /// My rematch vote after a match (`room.seats[mySeat].ready`).
  bool get myReady {
    final s = mySeat;
    return s != null && (room?.seats[s].ready ?? false);
  }

  /// The match is over (room back in the lobby) and I have not voted for a
  /// rematch yet: keep showing the match result. `rematch()` votes.
  bool get awaitingRematchVote =>
      (match?.matchOver ?? poker?.matchOver ?? false) &&
      room?.status == RoomStatus.lobby &&
      !myReady;

  /// Rematch votes in the post-match lobby: (humans ready, humans seated).
  (int, int) get rematchVotes {
    final humans = room?.seats.where((s) => s.isHuman) ?? const <RoomSeat>[];
    return (humans.where((s) => s.ready).length, humans.length);
  }

  /// For a human seat currently played by a bot: that human's name
  /// ("Bot · for Rahul"), else null.
  String? botForPlayer(int seat) {
    final s = room?.seats[seat];
    if (s == null || !s.isHuman || !s.botControlled) return null;
    return s.name;
  }

  /// The turn deadline in local epoch ms (for the turn ring), or null.
  int? get turnDeadlineLocal {
    final d = match != null ? match!.turnDeadline : poker?.turnDeadline;
    return d == null ? null : d - clockOffsetMs;
  }

  /// The full length of the current turn (`state.turnLimitMs`), or null.
  Duration? get turnLimit {
    final m = match;
    final p = poker;
    final ms = m != null
        ? (m.turnDeadline == null ? null : m.turnLimitMs)
        : (p?.turnDeadline == null ? null : p?.turnLimitMs);
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// When the room will close (age cap or post-match idle), in local epoch
  /// ms, or null. `room.closesBecause` says why.
  int? get roomClosesAtLocal {
    final c = room?.closesAt;
    return c == null ? null : c - clockOffsetMs;
  }

  /// Skip votes, when Skip is offered (else null).
  SkipStatus? get skip => match?.skip;

  /// I accepted Skip for this hand.
  bool get mySkipVote {
    final s = mySeat;
    return s != null && (match?.skip?.votes.contains(s) ?? false);
  }

  /// Hand-end pause acks ("Ready 2/4"), while the pause runs.
  HandAckStatus? get handAck => match != null
      ? (match!.pauseUntil == null ? null : match!.handAck)
      : (poker?.pauseUntil == null ? null : poker?.handAck);

  OnlineRoomState copyWith({
    ConnectionStatus? connection,
    int? reconnectAttempt,
    Duration? rtt,
    int? clockOffsetMs,
    String? uid,
    RoomSnapshot? Function()? room,
    OnlineMatch? Function()? match,
    PendingAction? Function()? pending,
    int? requestsInFlight,
    bool? collecting,
    int? Function()? handToAck,
    String? Function()? error,
    ErrorCode? Function()? errorCode,
    String? Function()? notice,
    RoomExit? Function()? exit,
    bool? resuming,
    HostChange? Function()? hostChange,
    DateTime? Function()? nextRetryAt,
    bool? serverUnreachable,
    OnlinePokerMatch? Function()? poker,
    List<PokerHandResult>? pokerResults,
    Map<int, List<PokerCard>>? pokerHoleCards,
  }) => OnlineRoomState(
    poker: poker == null ? this.poker : poker(),
    pokerResults: pokerResults ?? this.pokerResults,
    pokerHoleCards: pokerHoleCards ?? this.pokerHoleCards,
    connection: connection ?? this.connection,
    reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
    rtt: rtt ?? this.rtt,
    clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
    uid: uid ?? this.uid,
    room: room == null ? this.room : room(),
    match: match == null ? this.match : match(),
    pending: pending == null ? this.pending : pending(),
    requestsInFlight: requestsInFlight ?? this.requestsInFlight,
    collecting: collecting ?? this.collecting,
    handToAck: handToAck == null ? this.handToAck : handToAck(),
    error: error == null ? this.error : error(),
    errorCode: errorCode == null ? this.errorCode : errorCode(),
    notice: notice == null ? this.notice : notice(),
    exit: exit == null ? this.exit : exit(),
    resuming: resuming ?? this.resuming,
    hostChange: hostChange == null ? this.hostChange : hostChange(),
    nextRetryAt: nextRetryAt == null ? this.nextRetryAt : nextRetryAt(),
    serverUnreachable: serverUnreachable ?? this.serverUnreachable,
  );
}

/// Timing knobs (tests shorten them).
class OnlineTimings {
  const OnlineTimings({
    this.resendAfter = const Duration(seconds: 5),
    this.maxResends = 3,
    this.requestTimeout = const Duration(seconds: 10),
    this.connectTimeout = const Duration(seconds: 15),
  });
  final Duration resendAfter;
  final int maxResends;
  final Duration requestTimeout;
  final Duration connectTimeout;
}

final onlineTimingsProvider = Provider<OnlineTimings>(
  (ref) => const OnlineTimings(),
);

const _notConnected = 'Not connected. Try again in a moment.';
const _noAnswer = 'The server did not answer. Try again.';
const _connectionLost = 'Connection lost. Try again.';
const _stillWaiting = 'Still waiting for the server…';

class OnlineRoomController extends Notifier<OnlineRoomState> {
  late RoomSocket _socket;
  late OnlineTimings _t;
  final List<StreamSubscription<Object?>> _subs = [];
  final Map<String, Completer<String?>> _requests = {};
  final Queue<ServerMessage> _queue = Queue();
  Completer<String?>? _playDone;
  Timer? _resendTimer;
  String? _resumeRoomId;
  bool _resumeRequested = false;

  /// The last hand this client acknowledged (`roomId:matchNo:hand`), so a
  /// resync during the same pause does not prompt again.
  String? _ackedHandKey;

  /// Poker hands this client dismissed (`roomId:matchNo:hand`).
  final Set<String> _pokerDismissed = {};

  /// When true, the controller enters [OnlineRoomState.collecting] by itself
  /// right after applying a state that completed a trick, so the following
  /// messages queue until the UI calls `setCollecting(false)`. The table
  /// adapter turns this on; lobby-only screens leave it off.
  bool holdAfterTrick = false;

  /// The socket (tests and the connection indicator).
  RoomSocket get socket => _socket;

  @override
  OnlineRoomState build() {
    _t = ref.read(onlineTimingsProvider);
    final initial = ref.read(initialActiveRoomProvider);
    _resumeRoomId = initial?.roomId;
    _socket = ref.read(roomSocketFactoryProvider)(_resumeInfo);
    _subs
      ..add(_socket.messages.listen(_onMessage))
      ..add(_socket.statusChanges.listen(_onStatus))
      ..add(_socket.attemptChanges.listen(_onAttempt));
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
      _resendTimer?.cancel();
      _failRequests(_connectionLost);
      _socket.dispose();
    });
    return OnlineRoomState(resuming: initial != null);
  }

  ResumeInfo _resumeInfo() {
    final id = _resumeRoomId;
    if (id == null) return const ResumeInfo();
    final m = state.match;
    return ResumeInfo(
      roomId: id,
      lastVersion: m != null && m.roomId == id ? m.stateVersion : null,
    );
  }

  // ------------------------------------------------------------ connection

  /// Opens the socket (resuming the saved room, if any) and waits until it is
  /// online. Returns a friendly error if it could not connect in time.
  Future<String?> connect() async {
    if (_resumeRoomId == null) {
      final saved = await _loadActiveRoom();
      if (saved != null &&
          saved.serverUrl == ref.read(onlineServerUrlProvider).toString()) {
        _resumeRoomId = saved.roomId;
        _set(state.copyWith(resuming: true));
      }
    }
    _set(state.copyWith(exit: () => null));
    _socket.start();
    return _waitOnline();
  }

  /// Retry now (app resumed / network back / "Try again").
  void reconnectNow() => _socket.reconnectNow();

  /// Closes the socket (app backgrounded for long). The room stays saved.
  Future<void> disconnect() => _socket.stop();

  Future<String?> _waitOnline() async {
    final now = _socket.status;
    if (now == ConnectionStatus.online) return null;
    if (now == ConnectionStatus.idle || now == ConnectionStatus.stopped) {
      _socket.start();
    } else if (now.isTerminal) {
      return _terminalText(now);
    }
    try {
      final s = await _socket.statusChanges
          .firstWhere((s) => s == ConnectionStatus.online || s.isTerminal)
          .timeout(_t.connectTimeout);
      return s == ConnectionStatus.online ? null : _terminalText(s);
    } on TimeoutException {
      return "Can't reach the game server. Check your internet.";
    } on StateError {
      return _notConnected;
    }
  }

  String _terminalText(ConnectionStatus s) => switch (s) {
    ConnectionStatus.upgradeRequired => friendlyError(
      ErrorCode.upgradeRequired,
    ),
    ConnectionStatus.authFailed => friendlyError(ErrorCode.unauthenticated),
    ConnectionStatus.replaced => 'You opened this game on another device.',
    _ => _notConnected,
  };

  // ----------------------------------------------------------------- lobby

  Future<String?> createRoom(BotDifficulty bots, {int? seat}) async {
    final err = await _waitOnline();
    if (err != null) return err;
    return _request(CreateRoomMsg(botDifficulty: bots, seat: seat));
  }

  /// Creates a poker room with [seats] seats ([minPokerSeats]..
  /// [maxPokerSeats], default [defaultPokerSeats]) and sits in it (at
  /// [seat], default 0). Empty seats get bots of [bots] at start.
  Future<String?> createPokerRoom(
    BotDifficulty bots, {
    int? seats,
    int? seat,
  }) async {
    final err = await _waitOnline();
    if (err != null) return err;
    return _request(
      CreateRoomMsg(
        botDifficulty: bots,
        seat: seat,
        game: OnlineGame.poker,
        seats: seats,
      ),
    );
  }

  /// Poker lobby, host only: change the number of seats (2–10). Players in
  /// removed seats move to free seats; "This room is full." if they can't.
  Future<String?> setSeats(int seats) => _request(SetSeatsMsg(seats: seats));

  Future<String?> joinRoom(String code, {int? seat}) async {
    final c = code.replaceAll(RegExp(r'\s'), '');
    if (!RegExp(r'^[0-9]{6}$').hasMatch(c)) {
      return 'Enter the 6-digit room code.';
    }
    final err = await _waitOnline();
    if (err != null) return err;
    return _request(
      JoinRoomMsg(code: c, seat: seat),
      roomCode: c,
    );
  }

  Future<String?> sit(int seat) => _request(SitMsg(seat: seat));
  Future<String?> swap(int a, int b) => _request(SwapMsg(a: a, b: b));

  /// Host only: remove the player in [seat].
  Future<String?> kick(int seat) {
    final id = state.room?.seats[seat].playerId;
    if (id == null) return Future.value('Nobody to remove there.');
    return _request(KickMsg(playerId: id));
  }

  Future<String?> setBots(BotDifficulty d) =>
      _request(SetBotsMsg(botDifficulty: d));
  Future<String?> setReady(bool ready) => _request(ReadyMsg(ready: ready));

  /// Host only: start the match. [botForAbsent]: start even though some seated friends are offline; a
  /// bot plays each offline seat until its player reconnects. Connected
  /// players must still be ready.
  Future<String?> start({bool botForAbsent = false}) =>
      _request(StartMsg(botForAbsent: botForAbsent));

  /// Post-match rematch vote (`ready{true}` in the post-match lobby).
  Future<String?> rematch() => setReady(true);

  /// "I'm back": take the seat back from the bot at the trick boundary.
  Future<String?> reclaimSeat() => _request(const ReclaimSeatMsg());

  /// Skip (RULES.md §10) vote.
  void skipVote(bool accept) => _socket.send(SkipVoteMsg(accept: accept));

  /// Leaves the room (frees the seat; mid-match a bot takes over) and clears
  /// the saved room. Always ends out of the room, even if offline.
  Future<String?> leave() async {
    String? err;
    if (state.inRoom && state.online) {
      err = await _request(const LeaveMsg());
    }
    await _exitRoom(const RoomExit(RoomExitKind.left, ''));
    return err;
  }

  // ----------------------------------------------------------------- match

  /// Sends [move] (authoritative, no optimistic change). Completes with null
  /// once accepted, else the text to show.
  Future<String?> play(Move move) {
    final m = state.match;
    if (state.pending != null) return Future.value('Wait for the table.');
    if (!state.online) return Future.value(_notConnected);
    if (state.collecting) return Future.value('Wait for the table.');
    if (state.mySeatBotControlled) {
      return Future.value(friendlyError(ErrorCode.seatBotControlled));
    }
    if (m == null || !m.legal.contains(move)) {
      return Future.value(friendlyError(ErrorCode.illegalMove));
    }
    final p = PendingAction(
      actionId: const Uuid().v4(),
      expectedVersion: m.stateVersion,
      move: move,
    );
    final done = Completer<String?>();
    _playDone = done;
    _set(state.copyWith(pending: () => p, notice: () => null));
    _sendPending();
    return done.future;
  }

  /// Poker: sends [move] (amounts are street totals). Authoritative, no
  /// optimistic change; completes with null once accepted, else the text to
  /// show. Same pending / resend / dedupe rules as [play].
  Future<String?> playPoker(PokerMove move) {
    final m = state.poker;
    if (state.pending != null) return Future.value('Wait for the table.');
    if (!state.online) return Future.value(_notConnected);
    if (state.mySeatBotControlled) {
      return Future.value(friendlyError(ErrorCode.seatBotControlled));
    }
    if (state.pokerResults.isNotEmpty) {
      return Future.value('Wait for the table.');
    }
    if (m == null || !m.legal.allows(move)) {
      return Future.value(friendlyError(ErrorCode.illegalMove));
    }
    final p = PendingAction(
      actionId: const Uuid().v4(),
      expectedVersion: m.stateVersion,
      pokerMove: move,
    );
    final done = Completer<String?>();
    _playDone = done;
    _set(state.copyWith(pending: () => p, notice: () => null));
    _sendPending();
    return done.future;
  }

  /// Poker: dismisses [OnlineRoomState.currentPokerResult] and acks that
  /// hand to the server (ending its pause early once everyone has).
  void continuePokerResult() {
    final list = state.pokerResults;
    if (list.isEmpty) return;
    final r = list.first;
    _pokerDismissed.add(_pokerKey(r.handNumber));
    _socket.send(HandAckMsg(handNumber: r.handNumber));
    _set(state.copyWith(pokerResults: List.unmodifiable(list.skip(1))));
  }

  /// Acknowledges the hand result (ends the server's hand pause early).
  void ackHand() {
    final n = state.handToAck;
    if (n == null) return;
    _socket.send(HandAckMsg(handNumber: n));
    _ackedHandKey = _handKey(n);
    _set(state.copyWith(handToAck: () => null));
  }

  /// Resend the pending move now, or reconnect if offline.
  void retry() {
    if (!state.online) {
      _socket.reconnectNow();
    } else if (state.pending != null) {
      _sendPending();
    }
  }

  void clearError() =>
      _set(state.copyWith(error: () => null, errorCode: () => null));
  void clearNotice() => _set(state.copyWith(notice: () => null));
  void clearExit() => _set(state.copyWith(exit: () => null));
  void clearHostChange() => _set(state.copyWith(hostChange: () => null));

  /// The UI's trick-collection hold. While true, game messages queue; when
  /// set back to false they are applied in order (stopping again if one of
  /// them completes a trick and [holdAfterTrick] is on).
  void setCollecting(bool value) {
    if (state.collecting == value) return;
    _set(state.copyWith(collecting: value));
    if (!value) _drain();
  }

  // ------------------------------------------------------------- internals

  void _set(OnlineRoomState s) {
    if (ref.mounted) state = s;
  }

  Future<ActiveRoom?> _loadActiveRoom() async {
    try {
      return await ref.read(onlineStoreProvider).loadActiveRoom();
    } on Object {
      return null;
    }
  }

  Future<String?> _request(ClientMessage msg, {String? roomCode}) {
    final rid = _socket.send(msg);
    if (rid == null) return Future.value(_notConnected);
    final c = Completer<String?>();
    _requests[rid] = c;
    _set(state.copyWith(requestsInFlight: _requests.length));
    return c.future.timeout(_t.requestTimeout, onTimeout: () => _noAnswer).then(
      (err) {
        _requests.remove(rid);
        _set(state.copyWith(requestsInFlight: _requests.length));
        return err == null
            ? null
            : (roomCode != null && err == friendlyError(ErrorCode.roomNotFound)
                  ? friendlyError(ErrorCode.roomNotFound, roomCode: roomCode)
                  : err);
      },
    );
  }

  void _completeRequest(String? re, String? error) {
    if (re == null) return;
    final c = _requests.remove(re);
    if (c != null && !c.isCompleted) c.complete(error);
  }

  void _failRequests(String text) {
    final all = _requests.values.toList();
    _requests.clear();
    for (final c in all) {
      if (!c.isCompleted) c.complete(text);
    }
  }

  void _sendPending() {
    final p = state.pending;
    if (p == null || p.accepted) return;
    _resendTimer?.cancel();
    if (!state.online) return; // Resent after the next welcome.
    final pm = p.pokerMove;
    _socket.send(
      pm != null
          ? PokerActionMsg(
              actionId: p.actionId,
              expectedVersion: p.expectedVersion,
              move: pm,
            )
          : ActionMsg(
              actionId: p.actionId,
              expectedVersion: p.expectedVersion,
              move: p.move!,
            ),
    );
    _resendTimer = Timer(_t.resendAfter, () {
      final cur = state.pending;
      if (cur == null || cur.actionId != p.actionId) return;
      if (cur.resends >= _t.maxResends) {
        _set(state.copyWith(notice: () => _stillWaiting));
        return;
      }
      _set(state.copyWith(pending: () => cur.resent()));
      _sendPending();
    });
  }

  void _resolvePending(String? error) {
    _resendTimer?.cancel();
    _set(state.copyWith(pending: () => null));
    _completePlay(error);
  }

  void _completePlay(String? error) {
    final done = _playDone;
    _playDone = null;
    if (done != null && !done.isCompleted) done.complete(error);
  }

  void _onAttempt(int attempt) {
    _set(
      state.copyWith(
        reconnectAttempt: attempt,
        nextRetryAt: () => _socket.nextRetryAt,
        serverUnreachable: _socket.unreachable,
      ),
    );
  }

  void _onStatus(ConnectionStatus s) {
    _set(
      state.copyWith(
        connection: s,
        reconnectAttempt: _socket.attempt,
        rtt: _socket.rtt,
        nextRetryAt: s == ConnectionStatus.reconnecting ? null : () => null,
        serverUnreachable: s != ConnectionStatus.online && _socket.unreachable,
      ),
    );
    if (s != ConnectionStatus.online) {
      _resendTimer?.cancel();
      _failRequests(_connectionLost);
    }
    switch (s) {
      case ConnectionStatus.replaced:
        _exitRoom(
          const RoomExit(
            RoomExitKind.replaced,
            'You opened this game on another device.',
          ),
          clearSaved: false,
        );
      case ConnectionStatus.upgradeRequired:
        _set(
          state.copyWith(
            error: () => friendlyError(ErrorCode.upgradeRequired),
            errorCode: () => ErrorCode.upgradeRequired,
            exit: () => RoomExit(
              RoomExitKind.upgradeRequired,
              friendlyError(ErrorCode.upgradeRequired),
            ),
          ),
        );
        if (state.pending != null) {
          _resolvePending(friendlyError(ErrorCode.upgradeRequired));
        }
      case ConnectionStatus.authFailed:
        _set(
          state.copyWith(
            error: () => friendlyError(ErrorCode.unauthenticated),
            errorCode: () => ErrorCode.unauthenticated,
            exit: () => RoomExit(
              RoomExitKind.authFailed,
              friendlyError(ErrorCode.unauthenticated),
            ),
          ),
        );
      default:
        break;
    }
  }

  void _onMessage(ServerMessage msg) {
    switch (msg) {
      case WelcomeMsg():
        _onWelcome(msg);
        return;
      case PongMsg():
        _set(
          state.copyWith(
            rtt: _socket.rtt,
            clockOffsetMs: _socket.clockOffsetMs,
          ),
        );
        return;
      case StateMsg() || PokerStateMsg() || ActionResultMsg() || RoomMsg():
        if (state.collecting || _queue.isNotEmpty) {
          _queue.add(msg);
          if (!state.collecting) _drain();
          return;
        }
        _apply(msg);
      default:
        _apply(msg);
    }
  }

  void _drain() {
    while (_queue.isNotEmpty && !state.collecting) {
      _apply(_queue.removeFirst());
    }
  }

  void _onWelcome(WelcomeMsg w) {
    _set(
      state.copyWith(
        uid: w.uid,
        clockOffsetMs: _socket.clockOffsetMs,
        reconnectAttempt: 0,
      ),
    );
    if (_resumeRoomId == null && w.roomId != null && !_resumeRequested) {
      // The server has us seated (e.g. the saved room file was lost):
      // reconnect once with that room to resume it.
      _resumeRequested = true;
      _resumeRoomId = w.roomId;
      _set(state.copyWith(resuming: true));
      _socket.dropConnection();
      return;
    }
    if (_resumeRoomId != null && w.roomId != _resumeRoomId) {
      // The saved room is gone (the hello error follows). Nothing to resend.
      if (state.pending != null) _resolvePending(_connectionLost);
      return;
    }
    // Resend an unanswered move with the same actionId: the server either
    // applies it once or answers `duplicate` / `stale_version`.
    if (state.pending != null) _sendPending();
  }

  void _apply(ServerMessage msg) {
    switch (msg) {
      case RoomMsg():
        _onRoom(msg.room);
        _completeRequest(msg.re, null);
      case StateMsg():
        _onState(msg);
        _completeRequest(msg.re, null);
      case PokerStateMsg():
        _onPokerState(msg);
        _completeRequest(msg.re, null);
      case ActionResultMsg():
        _onActionResult(msg);
      case ErrorMsg():
        _onError(msg);
      case KickedMsg():
        _exitRoom(
          const RoomExit(
            RoomExitKind.kicked,
            'The host removed you from the room.',
          ),
        );
      case LeftMsg():
        _completeRequest(msg.re, null);
        _exitRoom(const RoomExit(RoomExitKind.left, ''));
      case RoomClosedMsg():
        _exitRoom(
          RoomExit(RoomExitKind.closed, friendlyRoomClosed(msg.reason)),
        );
      case HostChangedMsg():
        if (!state.inRoom) break;
        final me = state.room?.youPlayerId;
        _set(
          state.copyWith(
            hostChange: () => HostChange(
              previousName: msg.previousName,
              name: msg.name,
              reason: msg.reason,
              youAreHost: me != null && me == msg.playerId,
            ),
          ),
        );
      case WelcomeMsg() || PongMsg() || ServerRestartingMsg():
        break;
    }
  }

  void _onRoom(RoomSnapshot r) {
    final prev = state.room;
    _resumeRoomId = r.roomId;
    _set(state.copyWith(room: () => r, resuming: false, exit: () => null));
    if (r.status == RoomStatus.closed) {
      _exitRoom(RoomExit(RoomExitKind.closed, friendlyRoomClosed('closed')));
      return;
    }
    if (prev == null ||
        prev.roomId != r.roomId ||
        prev.youSeat != r.youSeat ||
        prev.game != r.game) {
      unawaited(_saveActiveRoom(r));
    }
  }

  Future<void> _saveActiveRoom(RoomSnapshot r) async {
    try {
      await ref
          .read(onlineStoreProvider)
          .saveActiveRoom(
            ActiveRoom(
              roomId: r.roomId,
              roomCode: r.code,
              seat: r.youSeat,
              serverUrl: ref.read(onlineServerUrlProvider).toString(),
              joinedAt: DateTime.now(),
              game: r.game,
            ),
          );
    } on Object {
      // Resume after a kill is best effort.
    }
  }

  String _handKey(int hand) =>
      '${state.match?.roomId}:${state.match?.matchNo}:$hand';

  void _onState(StateMsg s) {
    final cur = state.match;
    final matchNo = state.room?.matchNo ?? cur?.matchNo ?? 0;
    // A finished match followed by a lower version is a new match (rematch),
    // even if its `room` message has not arrived yet.
    final sameMatch =
        cur != null &&
        cur.roomId == s.roomId &&
        cur.matchNo == matchNo &&
        !(cur.matchOver && s.stateVersion < cur.stateVersion);
    if (sameMatch && s.stateVersion < cur.stateVersion) return; // Old.
    final previous = sameMatch && s.stateVersion == cur.stateVersion + 1
        ? cur.view
        : null;
    final next = OnlineMatch.from(s, matchNo, previous);
    int? handToAck = state.handToAck;
    for (final e in s.events) {
      if (e.kind == RoomEventKind.handEnded) {
        handToAck = e.fields['handNumber'] as int?;
      }
    }
    // A resync (reconnect / resume) during the hand-end pause carries no
    // `handEnded` event: still prompt for the result unless this seat has
    // acknowledged it (server `handAck`, or our own ack of this hand).
    final paused = s.pauseUntil != null ? s.view.lastHandResult : null;
    if (handToAck == null && paused != null) {
      final hand = s.handAck?.hand ?? paused.handNumber;
      final me = state.mySeat;
      final serverSaysAcked =
          me != null && (s.handAck?.acked.contains(me) ?? false);
      final key = '${s.roomId}:$matchNo:$hand';
      if (!serverSaysAcked && _ackedHandKey != key) handToAck = hand;
    }
    if (next.matchOver) handToAck = null;
    _set(state.copyWith(match: () => next, handToAck: () => handToAck));
    final p = state.pending;
    if (p != null && s.stateVersion > p.expectedVersion) {
      // The table moved on (our move, or a bot/timeout won the race).
      _resolvePending(null);
    }
    if (holdAfterTrick && next.completedTrick) {
      _set(state.copyWith(collecting: true));
    }
  }

  String _pokerKey(int hand) =>
      '${state.poker?.roomId}:${state.poker?.matchNo}:$hand';

  void _onPokerState(PokerStateMsg s) {
    final cur = state.poker;
    final matchNo = state.room?.matchNo ?? cur?.matchNo ?? 0;
    final sameMatch =
        cur != null &&
        cur.roomId == s.roomId &&
        cur.matchNo == matchNo &&
        !(cur.matchOver && s.stateVersion < cur.stateVersion);
    if (sameMatch && s.stateVersion < cur.stateVersion) return; // Old.
    final next = OnlinePokerMatch.from(s, matchNo);
    // Remember my hole cards per hand (the result of a hand shows after the
    // next hand has been dealt).
    final holes = <int, List<PokerCard>>{
      if (sameMatch) ...state.pokerHoleCards,
    };
    if (sameMatch && cur.view.myHoleCards.isNotEmpty) {
      holes[cur.view.handNumber] = cur.view.myHoleCards;
    }
    if (s.view.myHoleCards.isNotEmpty) {
      holes[s.view.handNumber] = s.view.myHoleCards;
    }
    while (holes.length > 6) {
      holes.remove(holes.keys.reduce((a, b) => a < b ? a : b));
    }
    // Queue each finished hand once (also after a resync during the pause),
    // unless this seat has already acknowledged it.
    final results = List<PokerHandResult>.of(
      sameMatch ? state.pokerResults : const <PokerHandResult>[],
    );
    final me = state.mySeat;
    final serverAcked = me != null && (s.handAck?.acked.contains(me) ?? false);
    _set(state.copyWith(poker: () => next));
    for (final r in s.view.recentHandResults) {
      final key = _pokerKey(r.handNumber);
      final queued = results.any((x) => x.handNumber == r.handNumber);
      final acked =
          _pokerDismissed.contains(key) ||
          (serverAcked && s.handAck?.hand == r.handNumber);
      if (!queued && !acked) results.add(r);
    }
    _set(
      state.copyWith(
        pokerResults: List.unmodifiable(results),
        pokerHoleCards: Map.unmodifiable(holes),
      ),
    );
    final p = state.pending;
    if (p != null && s.stateVersion > p.expectedVersion) {
      _resolvePending(null);
    }
  }

  void _onActionResult(ActionResultMsg r) {
    final p = state.pending;
    if (p == null || r.actionId != p.actionId) return; // Old / duplicate.
    if (r.accepted) {
      if (r.stateVersion > p.expectedVersion &&
          (state.match?.stateVersion ?? -1) > p.expectedVersion) {
        _resolvePending(null); // The new state is already here.
      } else {
        // Answer the caller now; unlock when the new state arrives.
        _resendTimer?.cancel();
        _set(state.copyWith(pending: () => p.markAccepted()));
        _completePlay(null);
      }
      return;
    }
    final code = r.code ?? ErrorCode.unknown;
    final text = friendlyError(code);
    if (code == ErrorCode.staleVersion) {
      _set(state.copyWith(notice: () => text));
    } else if (r.retryable) {
      // e.g. storage_unavailable: keep pending, resend the same actionId.
      return;
    }
    _resolvePending(text);
  }

  void _onError(ErrorMsg e) {
    if (e.re == helloRid) {
      if (e.code == ErrorCode.roomNotFound) {
        // The saved room is gone.
        _exitRoom(RoomExit(RoomExitKind.closed, friendlyRoomClosed('gone')));
      }
      return;
    }
    final text = friendlyError(e.code);
    if (_requests.containsKey(e.re)) {
      _completeRequest(e.re, text);
      return;
    }
    if (e.code == ErrorCode.notInRoom && state.inRoom) {
      _exitRoom(RoomExit(RoomExitKind.closed, friendlyRoomClosed('gone')));
      return;
    }
    if (state.pending != null && e.code != ErrorCode.rateLimited) {
      // An error answering the move (e.g. not_in_room after a restart).
      _resolvePending(text);
      return;
    }
    _set(state.copyWith(error: () => text, errorCode: () => e.code));
  }

  Future<void> _exitRoom(RoomExit exit, {bool clearSaved = true}) async {
    _resumeRoomId = null;
    _resumeRequested = false;
    _queue.clear();
    if (state.pending != null) _resolvePending(exit.message);
    _set(
      state.copyWith(
        room: () => null,
        match: () => null,
        poker: () => null,
        pokerResults: const [],
        pokerHoleCards: const {},
        exit: () => exit,
        resuming: false,
        collecting: false,
        handToAck: () => null,
        hostChange: () => null,
      ),
    );
    if (clearSaved) {
      try {
        await ref.read(onlineStoreProvider).clearActiveRoom();
      } on Object {
        // Best effort.
      }
    }
  }
}

final onlineRoomProvider =
    NotifierProvider<OnlineRoomController, OnlineRoomState>(
      OnlineRoomController.new,
    );
