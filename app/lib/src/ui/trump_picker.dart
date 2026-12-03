import 'dart:math' as math;

import 'package:engine_29/engine_29.dart' hide Card;
import 'package:engine_29/engine_29.dart' as e show Card;
import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';
import 'table_text.dart';
import 'theme.dart';

/// The bidder's secret choice among the 6 trump options (select, then
/// confirm). Card-shaped tiles: [7th CARD][JOKER] on row 1 and the four
/// suits on row 2 (portrait), or one row of 6 (landscape). It sizes itself
/// to the space it is given, so the hand stays visible underneath.
class TrumpPicker extends StatefulWidget {
  const TrumpPicker({
    super.key,
    required this.hand,
    required this.onConfirm,
    this.landscape = false,
  });

  final List<e.Card> hand;
  final ValueChanged<TrumpChoice> onConfirm;
  final bool landscape;

  @override
  State<TrumpPicker> createState() => _TrumpPickerState();
}

class _TrumpPickerState extends State<TrumpPicker> {
  TrumpChoice? _selected;

  double get _cardHeightRatio => widget.landscape ? 1.25 : 1.4;

  String _confirmText(TrumpChoice c) => switch (c) {
    TrumpChoice.joker => 'Make it Joker (no trump)',
    TrumpChoice.seventhCard => 'Make my 7th card trump',
    _ => 'Make ${suitSym(c.suit!)} ${trumpLabel(c)} trump',
  };

  Widget _tile(TrumpChoice c, double w) {
    final suit = c.suit;
    final selected = _selected == c;
    final special = suit == null;
    final bg = switch (c) {
      TrumpChoice.joker => Royal.plum,
      TrumpChoice.seventhCard => Royal.brown,
      _ => Royal.ivory,
    };
    final held = widget.hand.where((x) => x.suit == suit).length;
    final note = switch (c) {
      TrumpChoice.joker => 'no trump',
      TrumpChoice.seventhCard => 'sets trump',
      _ => '$held held',
    };
    return Semantics(
      button: true,
      selected: selected,
      label: trumpLabel(c),
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () => setState(() => _selected = c),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: w,
          height: w * _cardHeightRatio,
          padding: EdgeInsets.all(w * 0.06),
          transform: Matrix4.translationValues(0, selected ? -6 : 0, 0),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(w * 0.1),
            border: Border.all(
              color: selected
                  ? Royal.gold
                  : (special ? Royal.trim : Royal.cardBorder),
              width: selected ? 3.5 : 1.5,
            ),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Royal.goldGlow,
                      blurRadius: 12,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (special)
                  Text(
                    c == TrumpChoice.joker ? 'JOKER' : '7th\nCARD',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: Royal.titleFamily,
                      fontWeight: FontWeight.w900,
                      fontSize: widget.landscape ? 17 : 22,
                      color: Royal.gold,
                      height: 1.05,
                    ),
                  )
                else
                  SuitMark(suit: suit, size: math.min(42, w * 0.50)),
                if (!special)
                  Text(
                    trumpLabel(c),
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: widget.landscape ? 13 : 14,
                      color: Royal.cardBlack,
                    ),
                  ),
                Text(
                  note,
                  style: TextStyle(
                    fontSize: 12,
                    color: special ? Royal.textMuted : const Color(0xFF6B4A2A),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final maxH = box.maxHeight.isFinite ? box.maxHeight : 600.0;
      final tight = widget.landscape && maxH < 180;
      final chrome = widget.landscape ? (tight ? 82.0 : 110.0) : 120.0;
      final double w;
      final List<Widget> rows;
      if (widget.landscape) {
        w = math.min(
          92.0,
          math.min(
            (box.maxWidth - 5 * gap) / 6,
            (maxH - chrome) / _cardHeightRatio,
          ),
        );
        rows = [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (i, c) in [
                TrumpChoice.seventhCard,
                TrumpChoice.joker,
                TrumpChoice.spades,
                TrumpChoice.hearts,
                TrumpChoice.diamonds,
                TrumpChoice.clubs,
              ].indexed)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : gap),
                  child: _tile(c, math.max(w, 36)),
                ),
            ],
          ),
        ];
      } else {
        w = math.min(
          96.0,
          math.min(
            (box.maxWidth - 3 * gap) / 4,
            (maxH - chrome) / 2 / _cardHeightRatio,
          ),
        );
        Widget row(List<TrumpChoice> cs) => Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (i, c) in cs.indexed)
              Padding(
                padding: EdgeInsets.only(left: i == 0 ? 0 : gap),
                child: _tile(c, math.max(w, 36)),
              ),
          ],
        );
        rows = [
          row([TrumpChoice.seventhCard, TrumpChoice.joker]),
          const SizedBox(height: gap),
          row([
            TrumpChoice.spades,
            TrumpChoice.hearts,
            TrumpChoice.diamonds,
            TrumpChoice.clubs,
          ]),
        ];
      }
      final headingAndChoices = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Choose trump',
            textAlign: TextAlign.center,
            style: Royal.title(widget.landscape ? 18 : 22),
          ),
          if (!tight)
            const Text(
              'Only you will know. Others see a face-down TRUMP card.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Royal.textSoft, fontSize: 13),
            ),
          ...rows,
        ],
      );
      final confirm = FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _selected == null
            ? null
            : () => widget.onConfirm(_selected!),
        child: Text(
          _selected == null ? 'Select an option' : _confirmText(_selected!),
        ),
      );
      if (widget.landscape) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(child: SingleChildScrollView(child: headingAndChoices)),
            const SizedBox(height: 6),
            confirm,
          ],
        );
      }
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [headingAndChoices, const SizedBox(height: 10), confirm],
        ),
      );
    },
  );
}
