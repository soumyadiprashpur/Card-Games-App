/// The online match source: [OnlineRoomState] behind the table contract
/// (docs/friends/app.md §2.4, §3, §4.5-4.6). See `README.md` in this folder
/// and in `lib/src/online/`.
///
/// The route `/room/:code/table` renders
/// `OnlineTableScope(child: TableScreen())`.
library;

import 'dart:async';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/providers.dart' show trickCollectionDuration;
import '../online/online_room_controller.dart';
import '../online/protocol.dart';
import '../online/room_socket.dart' as net;
import '../ui/friends/host_change_toast.dart';
import '../ui/table_ctx.dart'
    show MatchResultExits, SeatReclaimer, trickCollectedProvider;
import 'table_source.dart';

/// The online table's model, from [onlineRoomProvider].
final onlineTableModelProvider = Provider<TableModel>(
  (ref) => onlineTableModel(
    ref.watch(onlineRoomProvider),
    ackedHand: ref.watch(ackedHandProvider),
  ),
);

/// The online table's commands, sent through [onlineRoomProvider].
final onlineMatchCommandsProvider = Provider<MatchCommands>(
  (ref) => OnlineMatchCommands(
    () => ref.read(onlineRoomProvider.notifier),
    () => ref.read(onlineRoomProvider),
    onResultDone: (key) => ref.read(matchResultDoneProvider.notifier).set(key),
    onHandAcked: (key) => ref.read(ackedHandProvider.notifier).set(key),
  ),
);

/// Identifies one match of a room: `roomId:matchNo`.
String matchKey(OnlineMatch m) => '${m.roomId}:${m.matchNo}';

/// The match ([matchKey]) whose final result this player is done with: they
/// voted Rematch or (the host) went back to the lobby. Until then the table
/// keeps showing the result, whatever the seats' `ready` flags say (a
/// server may leave every seat ready after the match).
class MatchResultDone extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? key) {
    if (state != key) state = key;
  }
}

final matchResultDoneProvider = NotifierProvider<MatchResultDone, String?>(
  MatchResultDone.new,
);

/// Identifies one hand's result: `roomId:matchNo#hand`.
String handKey(OnlineMatch m, int hand) => '${matchKey(m)}#$hand';

/// The hand ([handKey]) whose result I pressed Continue for. The room
/// controller forgets its `handToAck` at once; this keeps the panel up as
/// "Waiting for others" until the server's `handAck` lists me and the
/// pause ends.
class AckedHand extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? key) {
    if (state != key) state = key;
  }
}

final ackedHandProvider = NotifierProvider<AckedHand, String?>(AckedHand.new);

/// An RTT at or above this shows "Slow connection" (app.md §3.1).
const slowRtt = Duration(milliseconds: 300);

/// The full turn time from an older server that sends only the deadline
/// (its defaults: 45 s to choose trump, 30 s otherwise). Newer servers send
/// `turnLimitMs` ([OnlineRoomState.turnLimit]), which wins.
Duration turnLimitFor(Phase phase) => phase == Phase.trumpSelect
    ? const Duration(seconds: 45)
    : const Duration(seconds: 30);

/// "482 913" (codes are always shown grouped 3+3).
String groupedRoomCode(String code) =>
    code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

/// The header dot for my socket's [status].
ConnectionStatus tableConnection(net.ConnectionStatus status, Duration? rtt) =>
    switch (status) {
      net.ConnectionStatus.online =>
        rtt != null && rtt >= slowRtt
            ? ConnectionStatus.slow
            : ConnectionStatus.online,
      net.ConnectionStatus.connecting ||
      net.ConnectionStatus.reconnecting => ConnectionStatus.reconnecting,
      _ => ConnectionStatus.offline,
    };

/// Seat names for the table: the players' names; a bot seat (the server
/// calls every bot "Bot") is named by its place, "East bot".
List<String?> tableNames(OnlineRoomState s) => [
  for (var i = 0; i < 4; i++)
    switch (s.room?.seats[i]) {
      null => null,
      final seat when seat.isBot =>
        seat.name == null || seat.name == 'Bot'
            ? '${_compass(i)} bot'
            : seat.name,
      final seat when seat.isHuman => seat.name,
      _ => null,
    },
];

String _compass(int seat) => switch (seat) {
  Seats.north => 'North',
  Seats.east => 'East',
  Seats.west => 'West',
  _ => 'South',
};

/// Presentation views by match snapshot, so that rebuilding the model (a
/// pong, a room update) never makes a new collecting trick object, which
/// would restart the collection animation.
final _presented = Expando<SeatView>('presentation');

/// What to draw for [m] while collecting: the finished trick still on the
/// table (`SeatView.presentCompletedTrick`), when the snapshot one version
/// earlier is known; else the latest view.
SeatView presentationView(OnlineMatch m) {
  final cached = _presented[m];
  if (cached != null) return cached;
  var view = m.view;
  final prev = m.previousView;
  PlayedCard? last;
  for (final e in m.events) {
    if (e.kind == RoomEventKind.cardPlayed && e.seat != null) {
      final card = e.card;
      if (card != null) last = PlayedCard(e.seat!, card);
    }
  }
  if (prev != null && last != null && prev.currentTrick.length == 3) {
    view = SeatView.presentCompletedTrick(prev, m.view, last);
  }
  _presented[m] = view;
  return view;
}

/// "Ready 2/4" during the hand-end pause: who pressed Continue, among the
/// connected humans. [ackedHand] is my own local acknowledgement
/// ([ackedHandProvider]): it counts before the server's `handAck` lists me.
/// `null` outside the pause or from an older server.
VoteCount? handReady(OnlineRoomState s, {String? ackedHand}) {
  final m = s.match;
  final a = s.handAck;
  final me = s.mySeat;
  if (m == null || a == null || me == null) return null;
  final serverHas = a.acked.contains(me);
  final mine = serverHas || ackedHand == handKey(m, a.hand);
  final total = a.needed.length;
  var done = a.acked.where(a.needed.contains).length;
  if (mine && !serverHas && a.needed.contains(me)) done++;
  return VoteCount(done: done > total ? total : done, total: total, mine: mine);
}

/// Whether the result of the hand that just ended should show: the server
/// holds the hand-end pause (`pauseUntil`) and either I have not sent
/// `handAck` for it, or I have and others are still reading ("Waiting for
/// others", only with a server that reports `handAck`). It closes when the
/// pause ends (everyone is ready, or time ran out); with an older server,
/// as soon as I acknowledge.
///
/// The final hand of a match has no server pause: its result shows first
/// (as offline) until I press Continue, which is only remembered locally
/// ([ackedHand]); then the match result shows.
bool awaitingHandAck(OnlineRoomState s, {String? ackedHand}) {
  final m = s.match;
  if (m == null) return false;
  final r = m.view.lastHandResult;
  if (r == null) return false;
  if (m.matchOver) return ackedHand != handKey(m, r.handNumber);
  if (m.pauseUntil == null) return false;
  if (s.handToAck != null) return true;
  final a = s.handAck;
  if (a == null || a.hand != r.handNumber) return false;
  return handReady(s, ackedHand: ackedHand)?.mine ?? false;
}

/// The [TableModel] for [s] (pure; tests call it directly). [ackedHand]:
/// see [ackedHandProvider].
TableModel onlineTableModel(OnlineRoomState s, {String? ackedHand}) {
  final m = s.match;
  final me = s.mySeat;
  final room = s.room;
  if (m == null || me == null || room == null) {
    return TableModel.none(error: s.error);
  }
  final collecting = s.collecting;
  final view = collecting ? presentationView(m) : m.view;
  final awaiting = awaitingHandAck(s, ackedHand: ackedHand);
  final deadline = s.turnDeadlineLocal;
  final showClock = deadline != null && !collecting && !awaiting;
  Duration? limit;
  if (showClock) {
    limit = s.turnLimit;
    if (limit == null || limit <= Duration.zero) {
      limit = turnLimitFor(m.view.phase);
      final given = Duration(milliseconds: m.turnDeadline! - m.serverNow);
      if (given > limit) limit = given;
    }
  }
  final skip = s.skip;
  final (votes, voters) = s.rematchVotes;
  return TableModel(
    view: view,
    legal: awaiting ? const [] : s.legal,
    collecting: collecting,
    awaitingHandAck: awaiting,
    busy: s.busy || !s.online || s.mySeatBotControlled,
    canSkip: m.canSkip,
    error: s.error ?? s.notice,
    subtitle: 'Room ${groupedRoomCode(room.code)}',
    handResultRevealForced: view.lastHandResult?.revealForced ?? false,
    labels: SeatLabels(me, names: tableNames(s)),
    online: OnlineExtras(
      connection: tableConnection(s.connection, s.rtt),
      seats: [
        for (var i = 0; i < 4; i++)
          OnlineSeat(
            connected: s.connected[i],
            botControlled: s.botForPlayer(i) != null,
          ),
      ],
      turnDeadline: showClock
          ? DateTime.fromMillisecondsSinceEpoch(deadline)
          : null,
      turnLimit: limit,
      handReady: awaiting ? handReady(s, ackedHand: ackedHand) : null,
      skip: skip == null
          ? null
          : VoteCount(
              done: skip.count,
              total: skip.needed.length,
              mine: s.mySkipVote,
            ),
      rematch: m.matchOver && room.status == RoomStatus.lobby
          ? VoteCount(done: votes, total: voters, mine: s.myReady)
          : null,
      reconnectAttempt: s.reconnectAttempt,
      nextRetryAt: s.nextRetryAt,
      serverUnreachable: s.serverUnreachable,
    ),
  );
}

/// The table's commands, sent to the room controller.
class OnlineMatchCommands
    implements MatchCommands, SeatReclaimer, MatchResultExits {
  OnlineMatchCommands(
    this._controller,
    this._state, {
    this.onResultDone,
    this.onHandAcked,
  });

  final OnlineRoomController Function() _controller;
  final OnlineRoomState Function() _state;

  /// Called with the finished match's [matchKey] when this player is done
  /// with its result (Rematch, Back to lobby): the room screens then move
  /// to the lobby.
  final void Function(String key)? onResultDone;

  /// Called with the [handKey] of the result I pressed Continue for.
  final void Function(String key)? onHandAcked;

  void _resultDone() {
    final m = _state().match;
    if (m != null && m.matchOver) onResultDone?.call(matchKey(m));
  }

  @override
  Future<String?> play(Move move) => _controller().play(move);

  @override
  Future<void> acknowledgeHand() async {
    final s = _state();
    final m = s.match;
    final hand = s.handToAck ?? m?.view.lastHandResult?.handNumber;
    if (m != null && hand != null) onHandAcked?.call(handKey(m, hand));
    // The final hand has no server pause: Continue is only remembered here.
    if (m != null && m.matchOver) return;
    _controller().ackHand();
  }

  @override
  Future<void> skip() async => _controller().skipVote(true);

  @override
  Future<void> retry() async => _controller().retry();

  @override
  void clearError() {
    _controller()
      ..clearError()
      ..clearNotice();
  }

  /// A rematch vote (`ready` after the match), the same for the host and
  /// the others: the server starts the rematch when everyone is ready.
  @override
  Future<void> playAgain() async {
    await _controller().rematch();
    _resultDone();
  }

  @override
  bool get canReturnToLobby => _state().isHost;

  /// The host leaves the result for the lobby (to change seats or bots, or
  /// start) without voting.
  @override
  void backToLobby(BuildContext context) => _resultDone();

  @override
  Future<String?> reclaimSeat() => _controller().reclaimSeat();

  /// Confirms during a match, leaves the room (a bot takes the seat) and
  /// goes to the friends hub.
  @override
  void leave(BuildContext context) => unawaited(_leave(context));

  Future<void> _leave(BuildContext context) async {
    final router = GoRouter.maybeOf(context);
    final m = _state().match;
    if (m != null && !m.matchOver) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Leave this game?'),
          content: const Text(
            'A bot will take your seat and the others keep playing.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Stay'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _controller().leave();
    router?.go('/friends');
  }
}

/// Mounts [child] (the `TableScreen`) on the online source: overrides
/// [tableModelProvider] and [matchCommandsProvider] in a nested scope, and
/// runs the room's trick-collection hold (released when the table's
/// collect animation ends, or by a safety timer).
class OnlineTableScope extends ConsumerStatefulWidget {
  const OnlineTableScope({super.key, required this.child});
  final Widget child;

  /// Releases a collection hold the table could not animate (e.g. a resync
  /// left no trick to draw), so play never freezes.
  static final collectFallback = trickCollectionDuration * 2;

  @override
  ConsumerState<OnlineTableScope> createState() => _OnlineTableScopeState();
}

class _OnlineTableScopeState extends ConsumerState<OnlineTableScope> {
  late final OnlineRoomController _room;
  Timer? _fallback;

  @override
  void initState() {
    super.initState();
    _room = ref.read(onlineRoomProvider.notifier)..holdAfterTrick = true;
    if (ref.read(onlineRoomProvider).collecting) _arm();
  }

  @override
  void dispose() {
    _fallback?.cancel();
    final room = _room..holdAfterTrick = false;
    // Never leave the room's messages queued behind a hold nobody ends.
    scheduleMicrotask(() {
      try {
        room.setCollecting(false);
      } on Object {
        // The room is gone too.
      }
    });
    super.dispose();
  }

  void _arm() {
    _fallback?.cancel();
    _fallback = Timer(OnlineTableScope.collectFallback, _release);
  }

  /// The collect animation finished: apply the queued messages.
  void _release() {
    _fallback?.cancel();
    _fallback = null;
    if (!mounted) return;
    if (ref.read(onlineRoomProvider).collecting) _room.setCollecting(false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(onlineRoomProvider.select((s) => s.collecting), (_, now) {
      if (now) {
        _arm();
      } else {
        _fallback?.cancel();
      }
    });
    // The hand-end pause ended without my "ready" (the next hand started):
    // drop the stale acknowledgement.
    ref.listen(onlineRoomProvider.select((s) => s.match?.pauseUntil), (
      was,
      now,
    ) {
      if (was != null &&
          now == null &&
          ref.read(onlineRoomProvider).handToAck != null) {
        _room.ackHand();
      }
    });
    return HostChangeToast(
      banner: true,
      child: ProviderScope(
        overrides: [
          tableModelProvider.overrideWith(
            (ref) => ref.watch(onlineTableModelProvider),
          ),
          matchCommandsProvider.overrideWith(
            (ref) => ref.watch(onlineMatchCommandsProvider),
          ),
          trickCollectedProvider.overrideWithValue(_release),
        ],
        child: widget.child,
      ),
    );
  }
}
