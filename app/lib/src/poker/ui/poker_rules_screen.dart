import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart' show pokerCards;

import '../../ui/hub/hub_back_button.dart';
import '../../ui/theme.dart';
import 'poker_card.dart';

/// The poker rules in the app (docs/POKER-RULES.md, shortened where the
/// app shows the detail itself), with a hand-ranking chart.
class PokerRulesScreen extends StatelessWidget {
  const PokerRulesScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    body: HubBackStack(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            key: const ValueKey('poker-rules-list'),
            padding: const EdgeInsets.fromLTRB(20, 56, 20, 32),
            children: [
              Text(
                'Poker rules',
                textAlign: TextAlign.center,
                style: Royal.title(30),
              ),
              Text(
                "No-Limit Texas Hold'em · sit-and-go",
                textAlign: TextAlign.center,
                style: Royal.title(16).copyWith(color: Royal.cream),
              ),
              const SizedBox(height: 16),
              const _Heading('Hand ranking (best first)'),
              const HandRankingChart(),
              for (final s in _sections) ...[
                _Heading(s.$1),
                for (final p in s.$2) _Para(p),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 18, bottom: 6),
    child: Text(text, style: Royal.title(20)),
  );
}

class _Para extends StatelessWidget {
  const _Para(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final bullet = text.startsWith('• ');
    final style = const TextStyle(
      color: Royal.textSoft,
      fontSize: 15,
      height: 1.35,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: 6, left: bullet ? 8 : 0),
      child: bullet
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('•  ', style: style.copyWith(color: Royal.gold)),
                Expanded(child: Text(text.substring(2), style: style)),
              ],
            )
          : Text(text, style: style),
    );
  }
}

/// The nine hand categories with an example hand each.
class HandRankingChart extends StatelessWidget {
  const HandRankingChart({super.key});

  static final _rows = <(String, String, String)>[
    ('Royal flush', 'A-K-Q-J-10, all one suit', 'AS KS QS JS TS'),
    ('Straight flush', 'Five in a row, one suit', '9H 8H 7H 6H 5H'),
    ('Four of a kind', 'Four cards of one rank', 'QC QD QH QS 4D'),
    ('Full house', 'Three of a kind plus a pair', 'KS KH KD 3C 3S'),
    ('Flush', 'Five of one suit', 'AD JD 8D 6D 2D'),
    ('Straight', 'Five ranks in a row', 'TC 9D 8S 7H 6C'),
    ('Three of a kind', 'Three of one rank', '7S 7H 7D KC 2S'),
    ('Two pair', 'Two different pairs', 'JS JD 5C 5H AS'),
    ('One pair', 'Two of one rank', 'AH AC 9S 6D 3C'),
    ('High card', 'None of the above', 'KD JS 8C 5H 2D'),
  ];

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('poker-hand-ranking'),
    decoration: BoxDecoration(
      color: Royal.velvetDark,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Royal.trim),
    ),
    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 10),
    child: Column(
      children: [
        for (var i = 0; i < _rows.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                SizedBox(
                  width: 170,
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '${i + 1}. ${_rows[i].$1}\n',
                          style: const TextStyle(
                            color: Royal.gold,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        TextSpan(
                          text: _rows[i].$2,
                          style: const TextStyle(
                            color: Royal.textSoft,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final c in pokerCards(_rows[i].$3)) ...[
                      PokerCardPill(card: c, height: 24),
                      const SizedBox(width: 3),
                    ],
                  ],
                ),
              ],
            ),
          ),
      ],
    ),
  );
}

const _sections = <(String, List<String>)>[
  (
    'The match',
    [
      'Offline you play against 5 bots (6 players). Online the host picks 2 '
          'to 10 players and can fill empty seats with bots.',
      'Everyone starts with 1,000 chips. Chips are play chips only.',
      'You play hand after hand until one player holds every chip: that '
          'player wins. A player with no chips left after a hand is out. If '
          'several go out in the same hand, the one who started it with '
          'fewer chips is placed lower.',
    ],
  ),
  (
    'Blinds and the button',
    [
      'There are no antes. The small blind is posted by the player left of '
          'the dealer button (D), the big blind by the next player.',
      'The blinds go up every 10 hands: 10/20, 15/30, 25/50, 50/100, '
          '75/150, 100/200, 150/300, 200/400, 300/600, 400/800, 500/1000, '
          '700/1400, 1000/2000, then they double every 10 hands. The header '
          'shows how many hands are left at this level.',
      'A player who cannot cover a blind posts everything and is all-in.',
      'The button moves one seat to the left every hand. Heads-up (two '
          'players left) the button posts the small blind and acts first '
          'before the flop, last after it.',
    ],
  ),
  (
    'A hand',
    [
      '• Each player gets two private hole cards.',
      '• Preflop betting, starting left of the big blind.',
      '• The flop: three shared cards on the board. Betting.',
      '• The turn: a fourth board card. Betting.',
      '• The river: a fifth board card. Betting.',
      '• Showdown, if two or more players are still in.',
      'After the flop, betting starts with the first player still in left of '
          'the button. If everyone else folds, the last player wins the pot '
          'at once and shows nothing. If everyone still in is all-in, the rest '
          'of the board is dealt with no more betting.',
    ],
  ),
  (
    'Betting',
    [
      '• Fold: give up the hand (only when there is a bet to call; if you '
          'can check, you check instead).',
      '• Check: pass when there is nothing to call.',
      '• Call: match the current bet (or put in all your chips if you have '
          'fewer).',
      '• Bet: the first bet on a street after the flop; at least the big '
          'blind.',
      '• Raise: increase the current bet. Before the flop the big blind '
          'counts as the opening bet.',
      '• All-in: put in every chip you have.',
      'No-limit: you can bet or raise any amount up to all your chips. '
          'Amounts are always the total for this street ("raise to 120").',
      'A raise must be at least as big as the last full bet or raise on this '
          'street (and never less than the big blind). Example, blinds 10/20: '
          'a raise to 60 is a raise of 40, so the next raise must be to at '
          'least 100. You may always go all-in for less.',
      'An all-in for less than a full raise does not reopen the betting: '
          'players who already acted may only call or fold, unless a full '
          'raise has been made since they last acted.',
      'If a bet is not fully called, the part nobody matched goes straight '
          'back to the player who made it.',
    ],
  ),
  (
    'Showdown',
    [
      'Each player still in makes the best five-card hand from their two hole '
          'cards and the five board cards (using both, one or none of their '
          'own). Everyone still in shows their cards.',
      'Suits never rank. Within a category the higher ranks win, then the '
          'remaining cards (kickers) in order: A-A-K-8-5 beats A-A-Q-J-10. '
          'The ace can be high (A-K-Q-J-10) or low (5-4-3-2-A) in a straight, '
          'but a straight cannot wrap round (Q-K-A-2-3 is not a straight).',
      'Hands that are equal after all five cards split the pot as evenly as '
          'possible. Odd chips go one at a time to the winners in seat order, '
          'starting left of the button.',
    ],
  ),
  (
    'All-ins and side pots',
    [
      'You can never win more from each opponent than you put in yourself. '
          'When a player is all-in with fewer chips than others are betting, '
          'the chips are split into a main pot and side pots.',
      '• The main pot holds, from every player, up to the amount the '
          'smallest all-in player put in. Everyone still in can win it.',
      '• Each side pot holds the next layer of chips; only the players who '
          'put chips into that layer can win it.',
      '• Folded players\' chips stay in the pots, but they cannot win them.',
      'Example: Ann (100 chips), Ben (300), Cara (600) and Dev (1,000) are '
          'all in for their stacks, Dev calling 600. Main pot 400 (100 × 4, '
          'anyone), side pot 1 600 (200 × 3: Ben, Cara, Dev), side pot 2 600 '
          '(300 × 2: Cara, Dev). Ann\'s aces win the main pot, Ben\'s kings '
          'side pot 1, and Cara\'s queens beat Dev for side pot 2.',
    ],
  ),
  (
    'Differences from casino rules',
    [
      '• No antes, no straddles and no time bank. Online, a player who runs '
          'out of time is played by a bot for that decision.',
      '• Everyone still in at showdown shows their cards; you can\'t muck.',
      '• The button simply moves to the next player still in the match.',
      '• Several short all-ins never add up to reopen the betting.',
      '• If you can check, you cannot fold.',
    ],
  ),
];

/// Kept public so tests can check every category appears.
List<String> get pokerRankingNames => [
  for (final r in HandRankingChart._rows) r.$1,
];
