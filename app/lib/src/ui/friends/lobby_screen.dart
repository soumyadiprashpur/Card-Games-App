/// The room lobby (`/room/:code`, docs/friends/app.md §2.3): four seats laid
/// out like the table from your seat, teams by colour and by text, host
/// controls, Ready / Start, the invite code and Leave.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_room_controller.dart';
import '../../online/protocol.dart';
import '../../online/room_socket.dart';
import '../countdown.dart';
import '../theme.dart';
import 'friends_hub.dart' show botLabel;
import 'friends_providers.dart';
import 'friends_widgets.dart';
import 'host_change_toast.dart';

/// Where a seat sits on screen, seen from [mySeat] (engine seats run
/// counter-clockwise: the next seat is on your right).
enum SeatSpot { bottom, right, top, left }

SeatSpot spotOf(int seat, int mySeat) =>
    SeatSpot.values[(seat - mySeat + 4) % 4];

String _spotName(SeatSpot s) => switch (s) {
  SeatSpot.bottom => 'Your seat',
  SeatSpot.right => 'Right seat',
  SeatSpot.top => 'Seat across',
  SeatSpot.left => 'Left seat',
};

/// Everything a seat plate shows, as text (so nothing is colour-only).
class SeatInfo {
  SeatInfo(RoomSnapshot room, this.seat, this.mySeat)
    : s = room.seats[seat],
      isHost =
          room.seats[seat].playerId != null &&
          room.seats[seat].playerId == room.hostPlayerId,
      bots = botLabel(room.botDifficulty).$1;

  final RoomSeat s;
  final int seat;
  final int mySeat;
  final bool isHost;
  final String bots;

  bool get isMe => seat == mySeat;
  bool get myTeam => seat % 2 == mySeat % 2;

  String get name => isMe
      ? 'You'
      : s.isHuman
      ? (s.name ?? 'Player')
      : s.isBot
      ? 'Bot'
      : 'Open seat';

  String get tag => isMe
      ? 'Your team'
      : myTeam
      ? 'Partner'
      : 'Opponent';

  String get status {
    if (s.isEmpty) return 'Bot ($bots) if empty';
    if (s.isBot) return 'Bot ($bots)';
    // Offline: the connection says it all. Ready or not does not matter
    // then (the host may start with a bot in the seat), so the label stays
    // short: "Reconnecting", not "Reconnecting · Not re…".
    final parts = <String>[
      if (!s.connected) s.away ? 'Away' : 'Reconnecting',
      if (isHost) 'Host' else if (s.connected) s.ready ? 'Ready' : 'Not ready',
    ];
    return parts.join(' · ');
  }

  /// Dot: green filled (connected human or bot), amber (reconnecting),
  /// hollow grey (away / empty).
  (Color, bool) get dot {
    if (s.isEmpty) return (offGrey, false);
    if (s.isBot || s.connected) return (onlineGreen, true);
    return s.away ? (offGrey, false) : (warnAmber, true);
  }

  String get semantics {
    final who = isMe ? 'you' : name;
    final conn = s.isHuman ? (s.connected ? 'connected' : 'not connected') : '';
    return [
      _spotName(spotOf(seat, mySeat)),
      who,
      tag,
      if (isHost) 'host',
      ?(conn.isEmpty ? null : conn),
      status,
    ].join(', ');
  }
}

class LobbyScreen extends ConsumerStatefulWidget {
  const LobbyScreen({super.key, required this.code});
  final String code;

  @override
  ConsumerState<LobbyScreen> createState() => _LobbyScreenState();
}

class _LobbyScreenState extends ConsumerState<LobbyScreen> {
  String? _actionError;

  OnlineRoomController get _ctrl => ref.read(onlineRoomProvider.notifier);

  Future<void> _run(Future<String?> Function() command) async {
    setState(() => _actionError = null);
    final err = await command();
    if (mounted && err != null) setState(() => _actionError = err);
  }

  Future<void> _share(String code) =>
      ref.read(inviteSharerProvider)(inviteText(code), inviteSubject);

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
              ? 'A bot will play your seat for the rest of the match.'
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
    if (mounted) context.go('/friends');
  }

  Future<void> _start(RoomSnapshot room, List<String> absent) async {
    if (absent.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          key: const ValueKey('absent-start'),
          title: Text(absentTitle(absent)),
          content: Text(
            absentQuestion(absent, room.seats.where((x) => x.isEmpty).length),
          ),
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
    final bots = 4 - room.humanCount;
    if (bots > 0) {
      final label = botLabel(room.botDifficulty).$1;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Start with $bots ${bots == 1 ? 'bot' : 'bots'}?'),
          content: Text('Empty seats will be played by $label bots.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Wait'),
            ),
            FilledButton(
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

  /// The actions a tap on [seat] offers, or empty.
  List<_SeatAction> _actionsFor(OnlineRoomState state, int seat) {
    final room = state.room!;
    final me = state.mySeat;
    if (me == null || room.status != RoomStatus.lobby) return const [];
    final s = room.seats[seat];
    final out = <_SeatAction>[];
    if (seat == me) return out;
    if (state.isHost) {
      out.add(
        _SeatAction(
          'Move here',
          Icons.open_with,
          () => _run(() => _ctrl.swap(me, seat)),
        ),
      );
      if (!s.isEmpty) {
        out.add(
          _SeatAction(
            'Swap with…',
            Icons.swap_horiz,
            () => _pickSwap(state, seat),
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
    final info = SeatInfo(state.room!, seat, state.mySeat!);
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
                  '${info.name} · ${info.tag}',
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

  Future<void> _pickSwap(OnlineRoomState state, int seat) async {
    final room = state.room!;
    final me = state.mySeat!;
    final other = await showDialog<int>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('Swap ${SeatInfo(room, seat, me).name} with…'),
        children: [
          for (var i = 0; i < 4; i++)
            if (i != seat)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    '${SeatInfo(room, i, me).name} '
                    '(${_spotName(spotOf(i, me)).toLowerCase()})',
                    style: const TextStyle(fontSize: 16),
                  ),
                ),
              ),
        ],
      ),
    );
    if (other != null && mounted) await _run(() => _ctrl.swap(seat, other));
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
              label: 'Room ${spokenRoomCode(code)}',
              excludeSemantics: true,
              child: Text('Room ${formatRoomCode(code)}'),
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
              // Landscape: Leave sits up here so the side panel fits.
              if (short && room != null)
                TextButton.icon(
                  key: const ValueKey('leave-room'),
                  icon: const Icon(Icons.logout),
                  label: const Text('Leave room'),
                  onPressed: _leave,
                ),
            ],
          ),
          body: SafeArea(
            child: room == null || state.mySeat == null
                ? _NotInRoom(state: state, code: code, onLeave: _leave)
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

  Widget _seats(
    OnlineRoomState state,
    RoomSnapshot room, {
    required bool compact,
  }) => _SeatTable(
    room: room,
    mySeat: state.mySeat!,
    compact: compact,
    canTap: (seat) => _actionsFor(state, seat).isNotEmpty,
    onTap: (seat) => _openSeat(state, seat),
  );

  Widget _portrait(OnlineRoomState state, RoomSnapshot room) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 480),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          ..._banners(state),
          _seats(state, room, compact: false),
          const SizedBox(height: 12),
          ..._controls(state, room),
        ],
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
          child: Center(
            child: SingleChildScrollView(
              child: _seats(state, room, compact: true),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 9,
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 4),
            children: [
              ..._banners(state),
              ..._controls(state, room, leave: false),
            ],
          ),
        ),
      ],
    ),
  );

  List<Widget> _controls(
    OnlineRoomState state,
    RoomSnapshot room, {
    bool leave = true,
  }) {
    final me = state.mySeat!;
    final mine = room.seats[me];
    final humans = room.humanCount;
    final host = state.isHost;
    final hostName = room.hostSeat == null
        ? null
        : room.seats[room.hostSeat!].name;
    final lobby = room.status == RoomStatus.lobby;
    final busy = state.busy || !state.online;
    final postMatch = room.matchNo > 0;
    final closesAt = state.roomClosesAtLocal;

    // Start rule (server): every other connected human is ready. Offline
    // humans block it unless the host starts with a bot in their seats
    // (`start{botForAbsent}`; they take the seat back on reconnect).
    final absent = <String>[
      for (var i = 0; i < 4; i++)
        if (i != me && room.seats[i].isHuman && !room.seats[i].connected)
          room.seats[i].name ?? 'A player',
    ];
    final waitingFor = <String>[
      for (var i = 0; i < 4; i++)
        if (i != me &&
            room.seats[i].isHuman &&
            room.seats[i].connected &&
            !room.seats[i].ready)
          '${room.seats[i].name ?? 'a player'} to be ready',
    ];
    final canStart = host && lobby && waitingFor.isEmpty && !busy;
    final readyLabel = postMatch ? 'Ready for a rematch' : "I'm ready";

    final headline = humans < 4
        ? 'Waiting for players… $humans of 4'
        : 'All 4 seats are filled';
    final sub = !lobby
        ? 'The match is starting…'
        : host
        ? (waitingFor.isNotEmpty
              ? 'Waiting for ${waitingFor.join(', ')}.'
              : absent.isNotEmpty
              ? absentNote(absent)
              : humans < 4
              ? 'Empty seats will be bots. Start when you like.'
              : 'Everyone is ready. Start when you like.')
        : !mine.ready
        ? "Tap $readyLabel when you're set."
        : (hostName == null
              ? 'Waiting for the host to start.'
              : 'Waiting for $hostName to start.');

    return [
      Semantics(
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
            const SizedBox(height: 2),
            Text(
              sub,
              key: const ValueKey('lobby-sub'),
              style: const TextStyle(fontSize: 14, color: Royal.textSoft),
            ),
            if (postMatch && room.teamWins.length == 2) ...[
              const SizedBox(height: 2),
              Text(
                'Matches won: your team ${room.teamWins[me % 2]} · '
                'opponents ${room.teamWins[1 - me % 2]}',
                style: const TextStyle(fontSize: 14, color: Royal.textSoft),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 8),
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
          ],
        )
      else
        Text(
          'Bots: ${botLabel(room.botDifficulty).$1}',
          style: const TextStyle(fontSize: 15, color: Royal.textSoft),
        ),
      const SizedBox(height: 8),
      if (host)
        FilledButton.icon(
          key: const ValueKey('start-match'),
          icon: const Icon(Icons.play_arrow),
          label: Text(postMatch ? 'Start rematch' : 'Start match'),
          onPressed: canStart ? () => _start(room, absent) : null,
        )
      else
        Semantics(
          toggled: mine.ready,
          child: (mine.ready ? OutlinedButton.icon : FilledButton.icon)(
            key: const ValueKey('ready-toggle'),
            icon: Icon(
              mine.ready ? Icons.check_box : Icons.check_box_outline_blank,
            ),
            label: Text(mine.ready ? "Ready (tap if you're not)" : readyLabel),
            onPressed: !lobby || busy
                ? null
                : () => _run(() => _ctrl.setReady(!mine.ready)),
          ),
        ),
      if (leave) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('leave-room'),
          icon: const Icon(Icons.logout),
          label: const Text('Leave room'),
          onPressed: _leave,
        ),
      ],
      // When the room closes: a note under the buttons, so they stay on
      // screen on a short phone.
      if (lobby && closesAt != null)
        Countdown(
          until: DateTime.fromMillisecondsSinceEpoch(closesAt),
          builder: (context, left) {
            final text = roomClosingText(
              left,
              because: room.closesBecause,
              postMatch: postMatch,
            );
            if (text == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(top: 10),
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
        ),
    ];
  }
}

String _names(List<String> names) => names.length == 1
    ? names.single
    : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

/// "Ravi is offline" / "Ravi and Hema are offline".
String absentTitle(List<String> absent) =>
    '${_names(absent)} ${absent.length == 1 ? 'is' : 'are'} offline';

/// The confirm before starting with bots in offline friends' seats.
String absentQuestion(List<String> absent, int emptySeats) {
  final seats = absent.length == 1 ? 'their seat' : 'their seats';
  final they = absent.length == 1 ? 'They take it' : 'They take them';
  return [
    'Start with a bot in $seats? $they back when they reconnect.',
    if (emptySeats > 0) 'Empty seats will be bots too.',
  ].join(' ');
}

/// The host's lobby line while only offline friends hold up the start.
String absentNote(List<String> absent) =>
    '${absentTitle(absent)}. You can start with a bot in '
    '${absent.length == 1 ? 'their seat' : 'their seats'}.';

class _SeatAction {
  const _SeatAction(this.label, this.icon, this.run);
  final String label;
  final IconData icon;
  final VoidCallback run;
}

/// The four seats around a small felt, from [mySeat]'s point of view.
class _SeatTable extends StatelessWidget {
  const _SeatTable({
    required this.room,
    required this.mySeat,
    required this.compact,
    required this.canTap,
    required this.onTap,
  });
  final RoomSnapshot room;
  final int mySeat;
  final bool compact;
  final bool Function(int seat) canTap;
  final void Function(int seat) onTap;

  int _at(SeatSpot spot) => (mySeat + spot.index) % 4;

  Widget _plate(SeatSpot spot) {
    final seat = _at(spot);
    return LobbySeatPlate(
      key: ValueKey('seat-$seat'),
      info: SeatInfo(room, seat, mySeat),
      compact: compact,
      onTap: canTap(seat) ? () => onTap(seat) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final gap = compact ? 4.0 : 8.0;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth.isFinite ? c.maxWidth : 360.0;
        final centre = compact ? 44.0 : 52.0;
        final mid = (w - centre - 2 * gap) / 2;
        final topW = (w * 0.5).clamp(mid, 220.0);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(width: topW, child: _plate(SeatSpot.top)),
            SizedBox(height: gap),
            Row(
              children: [
                Expanded(child: _plate(SeatSpot.left)),
                SizedBox(width: gap),
                ExcludeSemantics(
                  child: Container(
                    width: centre,
                    height: centre,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Royal.feltLight,
                      border: Border.all(color: Royal.trim, width: 2),
                    ),
                    child: Text('29', style: Royal.title(compact ? 18 : 22)),
                  ),
                ),
                SizedBox(width: gap),
                Expanded(child: _plate(SeatSpot.right)),
              ],
            ),
            SizedBox(height: gap),
            SizedBox(width: topW, child: _plate(SeatSpot.bottom)),
          ],
        );
      },
    );
  }
}

/// One lobby seat: name, team tag and status as text, a connection dot,
/// and a host star. Your team is gold-trimmed, opponents cream.
class LobbySeatPlate extends StatelessWidget {
  const LobbySeatPlate({
    super.key,
    required this.info,
    this.compact = false,
    this.onTap,
  });
  final SeatInfo info;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (dotColor, filled) = info.dot;
    final team = info.myTeam;
    final nameSize = compact ? 14.0 : 15.0;
    final smallSize = compact ? 12.0 : 13.0;
    final empty = info.s.isEmpty;
    return Semantics(
      container: true,
      button: onTap != null,
      label: info.semantics,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: team ? const Color(0x33E9C46A) : Royal.feltShade,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: team ? Royal.gold : Royal.cream,
            width: info.isMe ? 2.5 : 1.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 8,
                vertical: compact ? 3 : 6,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      StatusDot(color: dotColor, filled: filled),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          info.name,
                          maxLines: compact ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: nameSize,
                            fontWeight: FontWeight.w800,
                            fontStyle: empty ? FontStyle.italic : null,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (info.isHost) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.star, size: nameSize + 2, color: Royal.gold),
                      ],
                    ],
                  ),
                  Text(
                    info.tag,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: smallSize,
                      fontWeight: FontWeight.w700,
                      color: team ? Royal.gold : Royal.cream,
                    ),
                  ),
                  // "Reconnecting · Not ready" wraps rather than being cut.
                  Text(
                    info.status,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: smallSize,
                      color: Royal.textSoft,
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
  const _NotInRoom({
    required this.state,
    required this.code,
    required this.onLeave,
  });
  final OnlineRoomState state;
  final String code;
  final VoidCallback onLeave;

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
                  if (context.mounted) context.go('/friends');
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
