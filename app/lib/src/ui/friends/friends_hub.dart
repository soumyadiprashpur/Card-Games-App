/// The "Play with friends" hub (`/friends` for 29, `/poker/friends` for
/// poker; docs/friends/app.md §2.2): your name, Create a room, Join with a
/// code, and the server status. A code joins whatever game its room plays:
/// the hub then opens that game's lobby (`roomLobbyPath`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_providers.dart';
import '../../online/online_room_controller.dart';
import '../../online/protocol.dart';
import '../../online/room_socket.dart';
import '../poker_online/poker_create_sheet.dart';
import '../theme.dart';
import 'code_entry.dart';
import 'friends_providers.dart';
import 'friends_widgets.dart';
import 'name_sheet.dart';
import 'room_guard.dart' show roomLobbyPath;

class FriendsHubScreen extends ConsumerStatefulWidget {
  const FriendsHubScreen({
    super.key,
    this.initialCode,
    this.game = OnlineGame.twentyNine,
  });

  /// From `/friends/join?code=…`: filled in and joined once connected.
  final String? initialCode;

  /// Which game "Create a room" makes (and where Back goes).
  final OnlineGame game;

  @override
  ConsumerState<FriendsHubScreen> createState() => _FriendsHubScreenState();
}

class _FriendsHubScreenState extends ConsumerState<FriendsHubScreen> {
  final _code = TextEditingController();
  String? _joinError;
  String? _createError;
  bool _joining = false;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCode?.replaceAll(RegExp(r'[^0-9]'), '');
    if (initial != null && initial.length <= 6) _code.text = initial;
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  OnlineRoomController get _ctrl => ref.read(onlineRoomProvider.notifier);

  bool get _poker => widget.game == OnlineGame.poker;

  /// The game hub Back returns to.
  String get _hub => _poker ? '/poker' : '/29';

  Future<void> _open() async {
    if (!mounted) return;
    if (!await ensureDisplayName(context, ref)) {
      if (mounted) context.go(_hub);
      return;
    }
    if (!mounted) return;
    final s = ref.read(onlineRoomProvider);
    if (s.connection == ConnectionStatus.online) {
      if (_code.text.length == 6) _join(_code.text);
      return;
    }
    final err = await _ctrl.connect();
    if (!mounted) return;
    if (err == null && _code.text.length == 6) _join(_code.text);
  }

  Future<void> _editName() async {
    final saved = await showNameSheet(context);
    if (!saved || !mounted) return;
    // The server learns the name from `hello`: reconnect if not in a room.
    final s = ref.read(onlineRoomProvider);
    if (!s.inRoom && s.connection == ConnectionStatus.online) {
      await _ctrl.disconnect();
      if (mounted) await _ctrl.connect();
    }
  }

  void _retry() {
    final s = ref.read(onlineRoomProvider).connection;
    if (s == ConnectionStatus.reconnecting) {
      _ctrl.reconnectNow();
    } else {
      _ctrl.connect();
    }
  }

  Future<void> _create() async {
    if (_creating || _joining) return;
    final String? err;
    if (_poker) {
      final choice = await showPokerCreateSheet(context);
      if (choice == null || !mounted) return;
      setState(() {
        _creating = true;
        _createError = null;
      });
      err = await _ctrl.createPokerRoom(choice.bots, seats: choice.seats);
    } else {
      final bots = await showCreateRoomSheet(context);
      if (bots == null || !mounted) return;
      setState(() {
        _creating = true;
        _createError = null;
      });
      err = await _ctrl.createRoom(bots);
    }
    if (!mounted) return;
    setState(() {
      _creating = false;
      _createError = err;
    });
    if (err == null) _goToRoom();
  }

  Future<void> _join(String code) async {
    if (_joining || _creating) return;
    if (code.replaceAll(RegExp(r'\s'), '').length != 6) {
      setState(() => _joinError = 'Enter the 6-digit room code.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _joining = true;
      _joinError = null;
    });
    final err = await _ctrl.joinRoom(code);
    if (!mounted) return;
    setState(() {
      _joining = false;
      _joinError = err;
    });
    if (err == null) _goToRoom();
  }

  void _goToRoom() {
    final room = ref.read(onlineRoomProvider).room;
    if (room == null) return;
    ref.read(friendsNoticeProvider.notifier).set(null);
    context.go(roomLobbyPath(room.code, game: room.game));
  }

  void _back() {
    final s = ref.read(onlineRoomProvider);
    // Not in a room: no need to keep the socket open on Home.
    if (!s.inRoom) _ctrl.disconnect();
    context.go(_hub);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(onlineRoomProvider);
    final name = ref.watch(identityProvider).value?.displayName;
    final notice = ref.watch(friendsNoticeProvider);
    final blocked = state.connection == ConnectionStatus.upgradeRequired;
    final short = MediaQuery.sizeOf(context).height < 500;

    final noticeRow = <Widget>[
      if (notice != null) ...[
        NoticeBanner(
          text: notice,
          onClose: () => ref.read(friendsNoticeProvider.notifier).set(null),
        ),
        const SizedBox(height: 12),
      ],
    ];
    final identity = <Widget>[
      Row(
        children: [
          const Icon(Icons.person, color: Royal.gold),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name == null ? 'No name yet' : 'Playing as $name',
              key: const ValueKey('playing-as'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, color: Colors.white),
            ),
          ),
          TextButton.icon(
            icon: const Icon(Icons.edit, size: 18),
            label: const Text('Edit'),
            onPressed: _editName,
          ),
        ],
      ),
      if (state.inRoom && state.room != null) ...[
        const SizedBox(height: 8),
        FilledButton.icon(
          icon: const Icon(Icons.meeting_room),
          label: Text('Back to room ${formatRoomCode(state.room!.code)}'),
          onPressed: () => context.go(
            roomLobbyPath(state.room!.code, game: state.room!.game),
          ),
        ),
      ],
    ];

    final status = ConnectionLine(status: state.connection, onRetry: _retry);

    final create = _Panel(
      children: [
        // Landscape: name and status share the Create panel, so both
        // panels fit a short screen.
        if (short) ...[...identity, const SizedBox(height: 4)],
        FilledButton.icon(
          key: const ValueKey('create-room'),
          icon: _creating
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Icon(Icons.add),
          label: const Text('Create a room'),
          onPressed: blocked || _creating || _joining || state.inRoom
              ? null
              : _create,
        ),
        const SizedBox(height: 8),
        Text(
          _poker
              ? 'Pick 2 to 10 players. Bots fill the empty seats.'
              : 'Invite 1–3 friends. Bots fill the empty seats.',
          style: const TextStyle(fontSize: 14, color: Royal.textSoft),
        ),
        if (_createError != null) ...[
          const SizedBox(height: 8),
          InlineError(_createError!),
        ],
        if (short) ...[const SizedBox(height: 8), status],
      ],
    );

    final join = _Panel(
      children: [
        Text('Join with a code', style: Royal.title(18)),
        const SizedBox(height: 10),
        CodeEntry(
          controller: _code,
          enabled: !_joining && !blocked && !state.inRoom,
          hasError: _joinError != null,
          onComplete: _join,
        ),
        if (_joinError != null) ...[
          const SizedBox(height: 8),
          InlineError(_joinError!),
        ],
        const SizedBox(height: 10),
        OutlinedButton.icon(
          key: const ValueKey('join-room'),
          icon: _joining
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Icon(Icons.login),
          label: const Text('Join'),
          onPressed: blocked || _joining || _creating || state.inRoom
              ? null
              : () => _join(_code.text),
        ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: short ? 48 : null,
          leading: BackButton(onPressed: _back),
          title: Text(_poker ? 'Poker with friends' : 'Play with friends'),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: short ? 860 : 480),
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, short ? 8 : 12, 16, 16),
                children: [
                  ...noticeRow,
                  if (!short) ...[...identity, const SizedBox(height: 12)],
                  if (short)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: create),
                        const SizedBox(width: 12),
                        Expanded(child: join),
                      ],
                    )
                  else ...[
                    create,
                    const SizedBox(height: 12),
                    join,
                  ],
                  if (!short) ...[const SizedBox(height: 12), status],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Royal.feltShade,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: Royal.goldLine, width: 1.5),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

/// Label and description of an online bot difficulty.
(String, String) botLabel(BotDifficulty d) => switch (d) {
  BotDifficulty.easy => ('Easy', 'Weaker bots: good for new players'),
  BotDifficulty.hard => ('Hard', 'Bots play their best'),
};

/// "Bots for empty seats" sheet. Returns the choice, or null if dismissed.
Future<BotDifficulty?> showCreateRoomSheet(BuildContext context) =>
    showModalBottomSheet<BotDifficulty>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Royal.velvetDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Royal.trim, width: 2),
      ),
      builder: (_) => const _CreateSheet(),
    );

class _CreateSheet extends StatefulWidget {
  const _CreateSheet();

  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  BotDifficulty _bots = BotDifficulty.easy;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Bots for empty seats',
                style: Royal.title(20),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 4),
              for (final d in BotDifficulty.values)
                BotChoiceTile(
                  difficulty: d,
                  selected: _bots == d,
                  onTap: () => setState(() => _bots = d),
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Match: first to +6 / −6.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Royal.textSoft),
                ),
              ),
              const SizedBox(height: 4),
              FilledButton(
                key: const ValueKey('create-confirm'),
                onPressed: () => Navigator.of(context).pop(_bots),
                child: const Text('Create room'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// One selectable bot difficulty row (radio-like; the selection is also
/// told by the icon and to screen readers, not by colour alone).
class BotChoiceTile extends StatelessWidget {
  const BotChoiceTile({
    super.key,
    required this.difficulty,
    required this.selected,
    required this.onTap,
  });
  final BotDifficulty difficulty;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (label, description) = botLabel(difficulty);
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: InkWell(
        key: ValueKey('bots-${difficulty.name}'),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: Royal.gold,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        label,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        description,
                        style: const TextStyle(
                          fontSize: 14,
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
    );
  }
}
