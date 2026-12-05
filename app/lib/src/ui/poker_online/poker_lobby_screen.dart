/// The poker room lobby (`/proom/:code`): 2–10 seats in a two-column list
/// (name, connection dot, ready, host, bot and matches won, all as text
/// too), the room code and invite, host controls (number of players, bots,
/// remove a player or a bot, Start), Ready for guests, rematch votes after
/// a match, and Leave.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_room_controller.dart';
import '../../online/protocol.dart';
import '../../online/room_socket.dart';
import '../../poker/poker_routes.dart';
import '../countdown.dart';
import '../friends/friends_hub.dart' show botLabel;
import '../friends/friends_providers.dart';
import '../friends/friends_widgets.dart';
import '../friends/host_change_toast.dart';
import '../friends/lobby_screen.dart'
    show absentNote, absentQuestion, absentTitle;
import '../theme.dart';
import 'poker_create_sheet.dart';

/// What one poker lobby seat shows, as text (nothing is colour-only).
class PokerLobbySeatInfo {
  PokerLobbySeatInfo(RoomSnapshot room, this.seat, this.mySeat)
    : s = room.seats[seat],
      isHost =
          room.seats[seat].playerId != null &&
          room.seats[seat].playerId == room.hostPlayerId,
      bots = botLabel(room.botDifficulty).$1,
      postMatch = room.matchNo > 0;

  final RoomSeat s;
  final int seat;
  final int? mySeat;
  final bool isHost;
  final String bots;
  final bool postMatch;

  bool get isMe => seat == mySeat;

  String get name => isMe
      ? 'You'
      : s.isHuman
      ? (s.name ?? 'Player')
      : s.isBot
      ? 'Bot'
      : 'Open seat';

  int get wins => s.wins ?? 0;

  String get status {
    final parts = <String>['Seat ${seat + 1}'];
    if (s.isEmpty) {
      parts.add('$bots bot if empty');
    } else if (s.isBot) {
      parts.add('Bot ($bots)');
    } else {
      if (!s.connected) {
        parts.add(s.away ? 'Away' : 'Reconnecting');
      }
      if (isHost) {
        parts.add('Host');
        // After a match the host votes for the rematch too.
        if (postMatch && s.connected && s.ready) parts.add('Ready');
      } else if (s.connected) {
        parts.add(s.ready ? 'Ready' : 'Not ready');
      }
    }
    if (wins > 0) parts.add(wins == 1 ? '1 win' : '$wins wins');
    return parts.join(' · ');
  }

  (Color, bool) get dot {
    if (s.isEmpty) return (offGrey, false);
    if (s.isBot || s.connected) return (onlineGreen, true);
    return s.away ? (offGrey, false) : (warnAmber, true);
  }

  String get semantics => [
    isMe ? 'You' : name,
    if (s.isHuman) s.connected ? 'connected' : 'not connected',
    status,
  ].join(', ');
}

/// The message when the host's `setSeats` is refused with `room_full`.
String seatsFullText(int seats, int players) =>
    "Can't make it $seats players: $players are seated. "
    'Remove someone first.';

class PokerLobbyScreen extends ConsumerStatefulWidget {
  const PokerLobbyScreen({super.key, required this.code});
  final String code;

  @override
  ConsumerState<PokerLobbyScreen> createState() => _PokerLobbyScreenState();
}

class _PokerLobbyScreenState extends ConsumerState<PokerLobbyScreen> {
  String? _actionError;

  OnlineRoomController get _ctrl => ref.read(onlineRoomProvider.notifier);

  Future<void> _run(Future<String?> Function() command) async {
    setState(() => _actionError = null);
    final err = await command();
    if (mounted && err != null) setState(() => _actionError = err);
  }

  Future<void> _setSeats(RoomSnapshot room, int n) async {
    setState(() => _actionError = null);
    final err = await _ctrl.setSeats(n);
    if (!mounted || err == null) return;
    setState(
      () => _actionError = err == friendlyError(ErrorCode.roomFull)
          ? seatsFullText(n, room.humanCount)
          : err,
    );
  }

  Future<void> _share(String code) =>
      ref.read(inviteSharerProvider)(pokerInviteText(code), pokerInviteSubject);

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Code copied')));
  }

  Future<void> _leave() async {
    final playing = ref.read(onlineRoomProvider).playing;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Leave room?'),
        content: Text(
          playing
              ? 'A bot will play your chips for the rest of the match.'
              : 'Your seat will be freed for someone else.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Stay'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _ctrl.leave();
    if (mounted) context.go(PokerRoutes.friends);
  }

  Future<void> _start(RoomSnapshot room, List<String> absent) async {
    final empty = room.seats.where((x) => x.isEmpty).length;
    if (absent.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const ValueKey('absent-start'),
          title: Text(absentTitle(absent)),
          content: Text(absentQuestion(absent, empty)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Wait'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Start with a bot'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      await _run(() => _ctrl.start(botForAbsent: true));
      return;
    }
    if (empty > 0) {
      final label = botLabel(room.botDifficulty).$1;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const ValueKey('bots-start'),
          title: Text('Start with $empty ${empty == 1 ? 'bot' : 'bots'}?'),
          content: Text('Empty seats will be played by $label bots.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Wait'),
            ),
            FilledButton(
              key: const ValueKey('bots-start-confirm'),
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Start'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _run(_ctrl.start);
  }

  List<_SeatAction> _actionsFor(OnlineRoomState state, int seat) {
    final room = state.room!;
    final me = state.mySeat;
    if (me == null || room.status != RoomStatus.lobby || seat == me) {
      return const [];
    }
    final s = room.seats[seat];
    final out = <_SeatAction>[];
    if (state.isHost) {
      if (s.isEmpty) {
        out.add(
          _SeatAction(
            'Move here',
            Icons.open_with,
            () => _run(() => _ctrl.swap(me, seat)),
          ),
        );
      }
      if (s.isHuman) {
        out.add(
          _SeatAction(
            'Remove from room',
            Icons.person_remove,
            () => _confirmKick(room, seat),
          ),
        );
      }
      if (s.isBot) {
        out.add(
          _SeatAction(
            'Remove bot',
            Icons.smart_toy_outlined,
            () => _run(() => _ctrl.kick(seat)),
          ),
        );
      }
    } else if (s.isEmpty) {
      out.add(
        _SeatAction(
          'Sit here',
          Icons.event_seat,
          () => _run(() => _ctrl.sit(seat)),
        ),
      );
    }
    if (s.isEmpty) {
      out.add(
        _SeatAction('Invite a friend', Icons.share, () => _share(room.code)),
      );
    }
    return out;
  }

  Future<void> _openSeat(OnlineRoomState state, int seat) async {
    final actions = _actionsFor(state, seat);
    if (actions.isEmpty) return;
    final info = PokerLobbySeatInfo(state.room!, seat, state.mySeat);
    final chosen = await showModalBottomSheet<_SeatAction>(
      context: context,
      backgroundColor: Royal.velvetDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Royal.trim, width: 2),
      ),
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  '${info.name} · Seat ${seat + 1}',
                  style: Royal.title(18),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              for (final a in actions)
                ListTile(
                  leading: Icon(a.icon, color: Royal.gold),
                  title: Text(
                    a.label,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                  onTap: () => Navigator.pop(c, a),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen != null && mounted) chosen.run();
  }

  Future<void> _confirmKick(RoomSnapshot room, int seat) async {
    final name = room.seats[seat].name ?? 'this player';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Remove $name?'),
        content: const Text('They will not be able to rejoin this room.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _run(() => _ctrl.kick(seat));
  }

  Future<void> _clearBots(RoomSnapshot room) async {
    for (final s in room.seats) {
      if (!s.isBot) continue;
      final err = await _ctrl.kick(s.seat);
      if (!mounted) return;
      if (err != null) {
        setState(() => _actionError = err);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(onlineRoomProvider);
    final room = state.room;
    final size = MediaQuery.sizeOf(context);
    final short = size.height < 500 && size.width > size.height;
    final code = room?.code ?? widget.code;

    return HostChangeToast(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leave();
        },
        child: Scaffold(
          appBar: AppBar(
            toolbarHeight: short ? 48 : null,
            leading: BackButton(onPressed: _leave),
            titleSpacing: 0,
            title: Semantics(
              label: 'Poker room ${spokenRoomCode(code)}',
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  'Poker · ${formatRoomCode(code)}',
                  key: const ValueKey('poker-lobby-title'),
                ),
              ),
            ),
            actions: [
              IconButton(
                key: const ValueKey('copy-code'),
                tooltip: 'Copy code',
                icon: const Icon(Icons.copy),
                onPressed: () => _copy(code),
              ),
              IconButton(
                key: const ValueKey('share-invite'),
                tooltip: 'Share invite',
                icon: const Icon(Icons.share),
                onPressed: () => _share(code),
              ),
              if (room != null)
                TextButton.icon(
                  key: const ValueKey('leave-room'),
                  icon: const Icon(Icons.logout),
                  label: const Text('Leave'),
                  onPressed: _leave,
                ),
            ],
          ),
          body: SafeArea(
            child: room == null || state.mySeat == null
                ? _NotInRoom(state: state, code: code)
                : short
                ? _landscape(state, room)
                : _portrait(state, room),
          ),
        ),
      ),
    );
  }

  List<Widget> _banners(OnlineRoomState state) {
    final text = _actionError ?? state.error ?? state.notice;
    return [
      if (!state.online)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: state.connection == ConnectionStatus.reconnecting
              ? Countdown(
                  until: state.nextRetryAt,
                  builder: (context, left) => ConnectionLine(
                    key: const ValueKey('lobby-reconnect'),
                    status: state.connection,
                    text: state.serverUnreachable
                        ? '$cantReachServer. '
                              '${unreachableDetail(state.reconnectAttempt, left)}'
                        : reconnectingText(state.reconnectAttempt, left),
                    onRetry: _ctrl.reconnectNow,
                  ),
                )
              : ConnectionLine(
                  status: state.connection,
                  onRetry: _ctrl.reconnectNow,
                ),
        ),
      if (text != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: NoticeBanner(
            text: text,
            onClose: () {
              setState(() => _actionError = null);
              _ctrl
                ..clearError()
                ..clearNotice();
            },
          ),
        ),
    ];
  }

  Widget _seats(OnlineRoomState state, RoomSnapshot room) => PokerSeatGrid(
    room: room,
    mySeat: state.mySeat,
    canTap: (seat) => _actionsFor(state, seat).isNotEmpty,
    onTap: (seat) => _openSeat(state, seat),
  );

  Widget _portrait(OnlineRoomState state, RoomSnapshot room) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._banners(state),
            Expanded(
              child: SingleChildScrollView(
                key: const ValueKey('poker-lobby-seats'),
                child: _seats(state, room),
              ),
            ),
            const SizedBox(height: 8),
            ..._controls(state, room, compact: false),
          ],
        ),
      ),
    ),
  );

  Widget _landscape(OnlineRoomState state, RoomSnapshot room) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 11,
          child: SingleChildScrollView(
            key: const ValueKey('poker-lobby-seats'),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: _seats(state, room),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 9,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              ..._banners(state),
              ..._controls(state, room, compact: true),
            ],
          ),
        ),
      ],
    ),
  );

  List<Widget> _controls(
    OnlineRoomState state,
    RoomSnapshot room, {
    required bool compact,
  }) {
    final me = state.mySeat!;
    final mine = room.seats[me];
    final humans = room.humanCount;
    final seats = room.seatCount;
    final host = state.isHost;
    final hostName = room.hostSeat == null
        ? null
        : room.seats[room.hostSeat!].name;
    final lobby = room.status == RoomStatus.lobby;
    final busy = state.busy || !state.online;
    final postMatch = room.matchNo > 0;
    final closesAt = state.roomClosesAtLocal;
    final botSeats = room.seats.where((s) => s.isBot).length;

    final absent = <String>[
      for (var i = 0; i < room.seats.length; i++)
        if (i != me && room.seats[i].isHuman && !room.seats[i].connected)
          room.seats[i].name ?? 'A player',
    ];
    final waitingFor = <String>[
      for (var i = 0; i < room.seats.length; i++)
        if (i != me &&
            room.seats[i].isHuman &&
            room.seats[i].connected &&
            !room.seats[i].ready)
          '${room.seats[i].name ?? 'a player'} to be ready',
    ];
    final canStart = host && lobby && waitingFor.isEmpty && !busy;
    final readyLabel = postMatch ? 'Ready for a rematch' : "I'm ready";
    final (votes, voters) = state.rematchVotes;

    final headline = '$humans of $seats seats taken';
    final sub = !lobby
        ? 'The match is starting…'
        : host
        ? (waitingFor.isNotEmpty
              ? 'Waiting for ${waitingFor.join(', ')}.'
              : absent.isNotEmpty
              ? absentNote(absent)
              : humans < seats
              ? 'Empty seats will be bots. Start when you like.'
              : 'Everyone is ready. Start when you like.')
        : !mine.ready
        ? "Tap $readyLabel when you're set."
        : (hostName == null
              ? 'Waiting for the host to start.'
              : 'Waiting for $hostName to start.');

    final status = Semantics(
      liveRegion: true,
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            headline,
            key: const ValueKey('lobby-headline'),
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          Text(
            sub,
            key: const ValueKey('lobby-sub'),
            style: const TextStyle(fontSize: 14, color: Royal.textSoft),
          ),
          if (postMatch && voters > 0)
            Text(
              'Rematch votes: $votes of $voters',
              key: const ValueKey('rematch-votes'),
              style: const TextStyle(fontSize: 14, color: Royal.textSoft),
            ),
        ],
      ),
    );

    final mainButton = host
        ? FilledButton.icon(
            key: const ValueKey('start-match'),
            icon: const Icon(Icons.play_arrow),
            label: Text(postMatch ? 'Start rematch' : 'Start match'),
            onPressed: canStart ? () => _start(room, absent) : null,
          )
        : Semantics(
            toggled: mine.ready,
            child: (mine.ready ? OutlinedButton.icon : FilledButton.icon)(
              key: const ValueKey('ready-toggle'),
              icon: Icon(
                mine.ready ? Icons.check_box : Icons.check_box_outline_blank,
              ),
              label: Text(
                mine.ready ? "Ready (tap if you're not)" : readyLabel,
              ),
              onPressed: !lobby || busy
                  ? null
                  : () => _run(() => _ctrl.setReady(!mine.ready)),
            ),
          );

    final settings = <Widget>[
      if (host)
        PokerSeatStepper(
          key: const ValueKey('poker-lobby-seats-stepper'),
          seats: seats,
          compact: true,
          onChanged: !lobby || busy ? null : (n) => _setSeats(room, n),
        )
      else
        Text(
          'Players: $seats',
          style: const TextStyle(fontSize: 15, color: Royal.textSoft),
        ),
      const SizedBox(height: 4),
      if (host)
        Row(
          children: [
            const Text(
              'Bots:',
              style: TextStyle(fontSize: 15, color: Colors.white),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SegmentedButton<BotDifficulty>(
                key: const ValueKey('bot-difficulty'),
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final d in BotDifficulty.values)
                    ButtonSegment(value: d, label: Text(botLabel(d).$1)),
                ],
                selected: {room.botDifficulty},
                onSelectionChanged: !lobby || busy
                    ? null
                    : (v) => _run(() => _ctrl.setBots(v.first)),
              ),
            ),
            if (botSeats > 0) ...[
              const SizedBox(width: 4),
              TextButton(
                key: const ValueKey('clear-bots'),
                onPressed: !lobby || busy ? null : () => _clearBots(room),
                child: const Text('Clear bots'),
              ),
            ],
          ],
        )
      else
        Text(
          'Bots: ${botLabel(room.botDifficulty).$1}',
          style: const TextStyle(fontSize: 15, color: Royal.textSoft),
        ),
    ];

    final closing = lobby && closesAt != null
        ? Countdown(
            until: DateTime.fromMillisecondsSinceEpoch(closesAt),
            builder: (context, left) {
              final text = roomClosingText(
                left,
                because: room.closesBecause,
                postMatch: postMatch,
              );
              if (text == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(
                  children: [
                    const Icon(Icons.schedule, size: 16, color: Royal.gold),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        text,
                        key: const ValueKey('room-closes'),
                        style: const TextStyle(fontSize: 14, color: Royal.gold),
                      ),
                    ),
                  ],
                ),
              );
            },
          )
        : null;

    // Landscape: the main button right under the status, so it shows
    // without scrolling; portrait: the settings first, the button last.
    return compact
        ? [
            status,
            const SizedBox(height: 6),
            mainButton,
            const SizedBox(height: 6),
            ...settings,
            ?closing,
          ]
        : [
            status,
            const SizedBox(height: 6),
            ...settings,
            const SizedBox(height: 6),
            mainButton,
            ?closing,
          ];
  }
}

class _SeatAction {
  const _SeatAction(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// The seats in two columns, in seat order (play goes round in that order).
class PokerSeatGrid extends StatelessWidget {
  const PokerSeatGrid({
    super.key,
    required this.room,
    required this.mySeat,
    required this.canTap,
    required this.onTap,
  });
  final RoomSnapshot room;
  final int? mySeat;
  final bool Function(int seat) canTap;
  final void Function(int seat) onTap;

  Widget _tile(int seat) => PokerLobbySeat(
    key: ValueKey('pseat-$seat'),
    info: PokerLobbySeatInfo(room, seat, mySeat),
    onTap: canTap(seat) ? () => onTap(seat) : null,
  );

  @override
  Widget build(BuildContext context) {
    final n = room.seats.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var row = 0; row * 2 < n; row++) ...[
          if (row > 0) const SizedBox(height: 6),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _tile(row * 2)),
                const SizedBox(width: 6),
                Expanded(
                  child: row * 2 + 1 < n
                      ? _tile(row * 2 + 1)
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// One poker lobby seat: dot, name (and a host star), then its status line
/// ("Seat 3 · Ready · 2 wins").
class PokerLobbySeat extends StatelessWidget {
  const PokerLobbySeat({super.key, required this.info, this.onTap});
  final PokerLobbySeatInfo info;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (dotColor, filled) = info.dot;
    final empty = info.s.isEmpty;
    return Semantics(
      container: true,
      button: onTap != null,
      label: info.semantics,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: info.isMe ? const Color(0x33E9C46A) : Royal.feltShade,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
            color: info.isMe ? Royal.gold : Royal.goldLine,
            width: info.isMe ? 2 : 1.2,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  StatusDot(color: dotColor, filled: filled),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  info.name,
                                  key: ValueKey('pseat-name-${info.seat}'),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w800,
                                    fontStyle: empty ? FontStyle.italic : null,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ),
                            if (info.isHost) ...[
                              const SizedBox(width: 3),
                              const Icon(
                                Icons.star,
                                size: 16,
                                color: Royal.gold,
                              ),
                            ],
                          ],
                        ),
                        Text(
                          info.status,
                          key: ValueKey('pseat-status-${info.seat}'),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Royal.textSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Before the room arrives: "Rejoining room …", or not in this room.
class _NotInRoom extends ConsumerWidget {
  const _NotInRoom({required this.state, required this.code});
  final OnlineRoomState state;
  final String code;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ctrl = ref.read(onlineRoomProvider.notifier);
    final waiting =
        state.resuming ||
        state.connection == ConnectionStatus.connecting ||
        state.connection == ConnectionStatus.idle;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (waiting) ...[
                const Center(child: CircularProgressIndicator()),
                const SizedBox(height: 16),
              ],
              Semantics(
                liveRegion: true,
                child: Text(
                  waiting
                      ? 'Rejoining room ${formatRoomCode(code)}…'
                      : 'You are not in room ${formatRoomCode(code)}.',
                  key: const ValueKey('not-in-room'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 17, color: Colors.white),
                ),
              ),
              const SizedBox(height: 12),
              ConnectionLine(
                status: state.connection,
                onRetry: () => state.connection == ConnectionStatus.reconnecting
                    ? ctrl.reconnectNow()
                    : ctrl.connect(),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () async {
                  await ctrl.leave();
                  if (context.mounted) context.go(PokerRoutes.friends);
                },
                child: Text(waiting ? 'Cancel' : 'Play with friends'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
