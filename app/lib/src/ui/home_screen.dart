import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../game/game_controller.dart';
import '../persistence/saved_match.dart';
import 'theme.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  Future<void> _newMatch(BuildContext context, WidgetRef ref) async {
    final session = ref.read(gameProvider);
    if (session.busy) return;
    if (session.resumable) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Start a new match?'),
          content: const Text('Your match in progress will be lost.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('New match'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    if (!context.mounted) return;
    final difficulty = await showDialog<Difficulty>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Choose bot difficulty'),
        children: [
          for (final d in Difficulty.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, d),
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
        ],
      ),
    );
    if (difficulty == null || !context.mounted) return;
    await ref.read(gameProvider.notifier).newMatch(difficulty);
    if (!context.mounted) return;
    final next = ref.read(gameProvider);
    if (next.error case final error?) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Something went wrong: $error')));
      return;
    }
    if (next.match != null) context.go('/table');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(gameProvider);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                Text('29', textAlign: TextAlign.center, style: Royal.title(96)),
                Text(
                  'Card Game',
                  textAlign: TextAlign.center,
                  style: Royal.title(28).copyWith(color: Royal.cream),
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
                  'Play offline against bots — no login needed.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Royal.textSoft,
                  ),
                ),
                const SizedBox(height: 32),
                if (session.resumable) ...[
                  FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Continue match'),
                    onPressed: session.busy ? null : () => context.go('/table'),
                  ),
                  const SizedBox(height: 12),
                ],
                (session.resumable ? OutlinedButton.icon : FilledButton.icon)(
                  icon: const Icon(Icons.add),
                  label: const Text('New match vs bots'),
                  onPressed: session.busy
                      ? null
                      : () => _newMatch(context, ref),
                ),
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.menu_book),
                      label: const Text('Rules'),
                      onPressed: () => context.push('/rules'),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.bar_chart),
                      label: const Text('Stats'),
                      onPressed: () => context.push('/stats'),
                    ),
                    TextButton.icon(
                      icon: const Icon(Icons.settings),
                      label: const Text('Settings'),
                      onPressed: () => context.push('/settings'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
