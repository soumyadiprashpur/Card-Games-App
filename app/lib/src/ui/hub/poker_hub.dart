/// The poker hub (`/poker`): Play with bots (Easy/Hard and 2..6 players),
/// Play with friends and Rules. The buttons open the routes in
/// `poker_hook.dart`, where the poker game plugs in.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'hub_back_button.dart';
import 'poker_hook.dart';

/// Asks for the table size and the bot level. Null when dismissed.
Future<PokerTableArgs?> showPokerBotsDialog(BuildContext context) =>
    showDialog<PokerTableArgs>(
      context: context,
      builder: (_) => const _PokerBotsDialog(),
    );

class _PokerBotsDialog extends StatefulWidget {
  const _PokerBotsDialog();

  @override
  State<_PokerBotsDialog> createState() => _PokerBotsDialogState();
}

class _PokerBotsDialogState extends State<_PokerBotsDialog> {
  int _seats = PokerTableArgs.defaultSeats;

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
              const SizedBox(height: 12),
              Text(
                'Players (you + ${_seats - 1} '
                '${_seats == 2 ? 'bot' : 'bots'})',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Royal.cream,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (
                    var n = PokerTableArgs.minSeats;
                    n <= PokerTableArgs.maxSeats;
                    n++
                  )
                    ChoiceChip(
                      key: ValueKey('poker-seats-$n'),
                      label: Text('$n'),
                      selected: n == _seats,
                      onSelected: (_) => setState(() => _seats = n),
                    ),
                ],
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
                  onTap: () => Navigator.pop(
                    context,
                    PokerTableArgs(difficulty: d, seats: _seats),
                  ),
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
        'No-limit, sit-and-go, 2 to 6 players. Play chips only.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(color: Royal.textSoft),
      ),
    ];
    final actions = <Widget>[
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
