import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import '../../ui/theme.dart';
import '../poker_table_model.dart';
import '../poker_text.dart';
import 'poker_card.dart';
import 'poker_felt_layout.dart';
import 'poker_seat_plate.dart';

/// The oval table: opponents' plates around it, the pot and the board in
/// the middle, and my bet chip at the bottom (my plate and cards are drawn
/// under the felt by the table screen).
class PokerFelt extends StatelessWidget {
  const PokerFelt({super.key, required this.model});

  final PokerTableModel model;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final size = Size(c.maxWidth, c.maxHeight);
      final m = model;
      final v = m.view!;
      final layout = PokerFeltLayout.of(size, v.seats);
      final result = m.currentResult;
      final board = result?.board ?? v.board;
      final me = m.mySeat < 0 ? 0 : m.mySeat;
      final myInfo = PokerSeatInfo.of(m, me);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fromRect(rect: layout.oval, child: const _Oval()),
          Positioned.fromRect(
            rect: layout.pot,
            child: _PotLabel(text: _potText(v, result)),
          ),
          Positioned.fromRect(
            rect: layout.board,
            child: _Board(
              cards: board,
              cardWidth: layout.cardWidth,
              hand: result?.handNumber ?? v.handNumber,
            ),
          ),
          for (var k = 1; k < v.seats; k++)
            Positioned.fromRect(
              rect: layout.slots[k - 1].rect,
              child: PokerSeatPlate(
                key: ValueKey('poker-seat-${(me + k) % v.seats}'),
                info: PokerSeatInfo.of(m, (me + k) % v.seats),
                width: layout.plateWidth,
                metrics: layout.metrics,
                stripBelow: layout.slots[k - 1].stripBelow,
                stripAlignment: layout.slots[k - 1].align,
              ),
            ),
          Positioned.fromRect(
            rect: layout.myBet,
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                // Keyed by amount: a raise right after a call switches
                // chips, so the outgoing and incoming ones differ.
                child: myInfo.bet > 0
                    ? KeyedSubtree(
                        key: ValueKey('my-bet-${myInfo.round}-${myInfo.bet}'),
                        child: PokerBetChip(
                          key: ValueKey('poker-bet-$me'),
                          amount: myInfo.bet,
                          height: layout.myBet.height - 2,
                        ),
                      )
                    : myInfo.checked
                    ? Text(
                        'Check',
                        key: ValueKey('my-check-${myInfo.round}'),
                        style: const TextStyle(
                          color: Royal.textSoft,
                          fontStyle: FontStyle.italic,
                        ),
                      )
                    : SizedBox.shrink(key: ValueKey('my-none-${myInfo.round}')),
              ),
            ),
          ),
        ],
      );
    },
  );

  static String _potText(PokerSeatView v, PokerHandResult? r) {
    if (r != null) return 'Pot ${chips(r.totalPot)}';
    final pots = v.pots;
    if (pots.length <= 1) return 'Pot ${chips(v.potTotal)}';
    final parts = [
      for (var i = 0; i < pots.length; i++)
        '${i == 0
                ? 'Main'
                : pots.length == 2
                ? 'Side'
                : 'Side $i'} '
            '${chips(pots[i].amount)}',
    ];
    return 'Pot ${chips(v.potTotal)} · ${parts.join(' · ')}';
  }
}

class _Oval extends StatelessWidget {
  const _Oval();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: const RadialGradient(
          colors: [Royal.feltLight, Royal.velvet],
          radius: 0.8,
        ),
        borderRadius: BorderRadius.all(
          Radius.elliptical(c.maxWidth / 2, c.maxHeight / 2),
        ),
        border: Border.all(color: Royal.trim, width: 3),
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 12)],
      ),
    ),
  );
}

class _PotLabel extends StatelessWidget {
  const _PotLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        key: const ValueKey('poker-pot'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
        decoration: BoxDecoration(
          color: Royal.feltShade,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          text,
          maxLines: 1,
          style: const TextStyle(
            color: Royal.gold,
            fontWeight: FontWeight.w800,
            fontSize: 13,
            height: 1.2,
          ),
        ),
      ),
    ),
  );
}

class _Board extends StatelessWidget {
  const _Board({
    required this.cards,
    required this.cardWidth,
    required this.hand,
  });
  final List<PokerCard> cards;
  final double cardWidth;

  /// The hand shown: empty slots of a new hand are new children.
  final int hand;

  @override
  Widget build(BuildContext context) => Row(
    key: const ValueKey('poker-board'),
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      for (var i = 0; i < 5; i++)
        // A fixed box per card: while the felt resizes, the outgoing card
        // of a switch may still be the old size.
        SizedBox(
          width: cardWidth,
          height: cardWidth * 1.4,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: ScaleTransition(scale: a, child: child),
            ),
            child: i < cards.length
                ? PokerCardFace(
                    key: ValueKey('board-${cards[i].code}'),
                    card: cards[i],
                    width: cardWidth,
                  )
                : PokerCardSlot(
                    key: ValueKey('slot-$hand-$i'),
                    width: cardWidth,
                  ),
          ),
        ),
    ],
  );
}
