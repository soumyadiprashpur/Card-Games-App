/// The poker hub (`/poker`): Play with bots (Easy/Hard; you plus 5 bots),
/// Play with friends and Rules. The buttons open the routes in
/// `poker_hook.dart`, where the poker game plugs in.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../friends/friends_providers.dart';
import '../theme.dart';
import 'hub_back_button.dart';
import 'poker_hook.dart';

/// Asks for the bot level (offline poker is always you plus 5 bots). Null
/// when dismissed.
Future<PokerTableArgs?> showPokerBotsDialog(BuildContext context) =>
    showDialog<PokerTableArgs>(
      context: context,
      builder: (_) => const _PokerBotsDialog(),
    );

class _PokerBotsDialog extends StatelessWidget {
  const _PokerBotsDialog();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Play with bots', style: theme.dialogTheme.titleTextStyle),
              const SizedBox(height: 4),
              const Text(
                '6 players: you and 5 bots.',
                key: ValueKey('poker-bots-players'),
                style: TextStyle(color: Royal.textSoft),
              ),
              const SizedBox(height: 12),
              const Text(
                'Choose bot difficulty',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Royal.cream,
                ),
              ),
              for (final d in PokerDifficulty.values)
                InkWell(
                  key: ValueKey('poker-difficulty-${d.name}'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () =>
                      Navigator.pop(context, PokerTableArgs(difficulty: d)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          d.label,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          d.description,
                          style: const TextStyle(
                            fontSize: 14,
                            color: Royal.textSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PokerHubScreen extends ConsumerWidget {
  const PokerHubScreen({super.key});

  Future<void> _playWithBots(BuildContext context) async {
    final args = await showPokerBotsDialog(context);
    if (args == null || !context.mounted) return;
    context.go(args.location);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final height = MediaQuery.sizeOf(context).height;
    final short = height < 500;
    final compact = !short && height < 700;
    final resume = pokerResumeBanner(context, ref);
    final rejoin = ref.watch(rejoinCodeProvider);
    final title = <Widget>[
      Text(
        'Poker',
        textAlign: TextAlign.center,
        style: Royal.title(short || compact ? 56 : 72),
      ),
      Text(
        "Texas Hold'em",
        textAlign: TextAlign.center,
        style: Royal.title(short ? 22 : 26).copyWith(color: Royal.cream),
      ),
      const SizedBox(height: 4),
      const Divider(
        color: Royal.trim,
        indent: 80,
        endIndent: 80,
        thickness: 1.5,
      ),
      const SizedBox(height: 4),
      Text(
        'No-limit, sit-and-go. You and 5 bots, or 2 to 10 friends online. Play chips only.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(color: Royal.textSoft),
      ),
    ];
    final actions = <Widget>[
      // An online room still in play comes first (its timers keep running).
      if (rejoin != null) ...[
        FilledButton.icon(
          key: const ValueKey('rejoin-room'),
          icon: const Icon(Icons.replay),
          label: Text('Rejoin room ${formatRoomCode(rejoin)}'),
          onPressed: () =>
              context.go(rejoinLocation(rejoin, ref.read(rejoinGameProvider))),
        ),
        SizedBox(height: short ? 8 : 12),
      ],
      if (resume != null) ...[resume, SizedBox(height: short ? 8 : 12)],
      (resume != null ? OutlinedButton.icon : FilledButton.icon)(
        key: const ValueKey('poker-play-bots'),
        icon: const Icon(Icons.smart_toy),
        label: const Text('Play with bots'),
        onPressed: () => _playWithBots(context),
      ),
      SizedBox(height: short ? 8 : 12),
      FilledButton.tonalIcon(
        key: const ValueKey('poker-play-friends'),
        style: FilledButton.styleFrom(
          backgroundColor: Royal.velvetDark,
          foregroundColor: Royal.gold,
          side: const BorderSide(color: Royal.gold, width: 1.5),
        ),
        icon: const Icon(Icons.group),
        label: const Text('Play with friends'),
        onPressed: () => context.go(PokerRoutes.friends),
      ),
      SizedBox(height: short ? 4 : 8),
      Center(
        child: TextButton.icon(
          key: const ValueKey('poker-rules'),
          icon: const Icon(Icons.menu_book),
          label: const Text('Rules'),
          onPressed: () => context.go(PokerRoutes.rules),
        ),
      ),
    ];
    if (short) {
      return Scaffold(
        body: HubBackStack(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(56, 12, 24, 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: title,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: actions,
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
    return Scaffold(
      body: HubBackStack(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: 24,
                vertical: compact ? 12 : 24,
              ),
              shrinkWrap: true,
              children: [
                ...title,
                SizedBox(height: compact ? 16 : 32),
                ...actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
