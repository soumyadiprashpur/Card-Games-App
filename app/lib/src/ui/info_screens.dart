import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../game/providers.dart';
import '../persistence/local_store.dart';
import 'theme.dart';

class RulesScreen extends StatelessWidget {
  const RulesScreen({super.key});

  static const _sections = <(String, String)>[
    (
      'Players and cards',
      '4 players in 2 teams; partners sit opposite. 32 cards: J, 9, A, 10, K, Q, 8, 7 '
          'of each suit. Card order (high to low): J, 9, A, 10, K, Q, 8, 7.',
    ),
    ('Points', 'J = 3, 9 = 2, A = 1, 10 = 1, others 0. 28 points in total.'),
    (
      'Bidding (duel)',
      'After 4 cards each, two players bid at a time, starting from the dealer\'s right. '
          'The first (the holder) opens at 16–28 or passes. The challenger must bid higher; '
          'the holder may then “hold” (equal the bid) or go higher. Whoever passes is out, '
          'and the next player challenges the one left. The last player left wins the bid. '
          'If everyone passes, the next dealer deals again.',
    ),
    (
      'Choosing trump',
      'The winner secretly picks a suit (Spades, Hearts, Diamonds or Clubs), '
          'Joker (no trump — also kept hidden), or 7th card (your 7th card sets the trump; '
          'you see it, but it stays face down until trump is revealed). '
          'Nobody else knows until someone asks to see trump.',
    ),
    (
      'Double',
      'Before the next 4 cards, an opponent may double (×2); then the bidding team may redouble (×4).',
    ),
    (
      'Play',
      'The player on the bidder\'s right leads the first trick. Follow suit if you can. '
          'If you can\'t, you may discard, or call for trump to be revealed — then you must play '
          'a trump if you have one. The highest trump wins, otherwise the highest card of the led suit.',
    ),
    (
      'Marriage',
      'Holding the K and Q of trump after the reveal, claim the pair on your turn: '
          'target −4 for the bidding team, +4 for the opponents (always 16–28).',
    ),
    (
      'Scoring',
      'Bidding team reaches the target: +1 (×2/×4 if doubled). Otherwise −1. '
          'First team to +6 wins; a team at −6 loses. Each team\'s score is shown '
          'with two sixes: red for plus, black for minus.',
    ),
    (
      'Skip',
      'Once the bid is reached — or the opponents have 13 points (if a K–Q pair could '
          'still be shown) or 28 − bid + 1 points (if not) — you can Skip to finish the '
          'hand quickly. The remaining cards are still played out, so the score is exact.',
    ),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('How to play 29')),
    // Lines stay a readable length on a wide (landscape) screen.
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final (title, body) in _sections) ...[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(body),
              const SizedBox(height: 16),
            ],
          ],
        ),
      ),
    ),
  );
}

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(statsProvider);
    String pct(int a, int b) => b == 0 ? '–' : '${(100 * a / b).round()}%';
    final rows = <(String, String)>[
      ('Matches played', '${s.matchesPlayed}'),
      ('Won', '${s.matchesWon}'),
      ('Lost', '${s.matchesLost}'),
      ('Win rate', pct(s.matchesWon, s.matchesPlayed)),
      ('Current win streak', '${s.currentStreak}'),
      ('Best win streak', '${s.bestStreak}'),
      ('Contracts by your team', '${s.contractsBid}'),
      ('Contracts made', pct(s.contractsMade, s.contractsBid)),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Stats')),
      body: ListView(
        children: [
          for (final (k, v) in rows)
            ListTile(
              title: Text(k),
              trailing: Text(v, style: Theme.of(context).textTheme.titleMedium),
            ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Offline results are kept on this phone only.'),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('Reset stats?'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('Cancel'),
                      ),
                      FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Reset'),
                      ),
                    ],
                  ),
                );
                if (ok == true) await ref.read(statsProvider.notifier).reset();
              },
              child: const Text('Reset stats'),
            ),
          ),
        ],
      ),
    );
  }
}

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Bot speed', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<BotSpeed>(
            // The chosen speed: gold with dark text, clearly selected.
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: Royal.gold,
              selectedForegroundColor: Royal.velvetDark,
              foregroundColor: Colors.white,
              side: const BorderSide(color: Royal.trim, width: 1.5),
              textStyle: const TextStyle(fontWeight: FontWeight.w800),
            ),
            segments: [
              for (final s in BotSpeed.values)
                ButtonSegment(value: s, label: Text(s.label)),
            ],
            selected: {settings.botSpeed},
            onSelectionChanged: (sel) =>
                ref.read(settingsProvider.notifier).setBotSpeed(sel.first),
          ),
        ],
      ),
    );
  }
}
