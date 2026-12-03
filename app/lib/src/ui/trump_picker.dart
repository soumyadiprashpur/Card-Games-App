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

  /// How far the selected tile lifts (set by the layout).
  double _lift = 6;

  static const _hint = 'Only you will know. Others see a face-down TRUMP card.';
  static const _hintStyle = TextStyle(color: Royal.textSoft, fontSize: 13);

  TextStyle get _titleStyle => TextStyle(
    fontFamily: Royal.titleFamily,
    fontWeight: FontWeight.w900,
    fontSize: widget.landscape ? 17 : 22,
    color: Royal.gold,
    height: 1.05,
  );

  TextStyle get _labelStyle => TextStyle(
    fontWeight: FontWeight.w800,
    fontSize: widget.landscape ? 13 : 14,
    color: Royal.cardBlack,
  );

  static const _noteStyle = TextStyle(fontSize: 12);

  double get _markSize => widget.landscape ? 36 : 42;

  static String _title(TrumpChoice c) =>
      c == TrumpChoice.joker ? 'JOKER' : '7th\nCARD';

  String _note(TrumpChoice c) => switch (c) {
    TrumpChoice.joker => 'no trump',
    TrumpChoice.seventhCard => 'sets trump',
    _ => '${widget.hand.where((x) => x.suit == c.suit).length} held',
  };

  /// One content size for every tile, so all six scale by the same factor
  /// and "Diamonds" is as big as "Clubs" (audit U8).
  Size _contentSize(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    Size measure(String text, TextStyle style) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: base.merge(style)),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        textScaler: scaler,
      )..layout();
      final size = tp.size;
      tp.dispose();
      return size;
    }

    var width = _markSize, height = 0.0;
    for (final c in TrumpChoice.values) {
      final note = measure(_note(c), _noteStyle);
      final Size top, label;
      if (c.suit == null) {
        top = measure(_title(c), _titleStyle);
        label = Size.zero;
      } else {
        top = Size(_markSize, _markSize);
        label = measure(trumpLabel(c), _labelStyle);
      }
      width = math.max(width, math.max(top.width, label.width));
      width = math.max(width, note.width);
      height = math.max(height, top.height + label.height + note.height);
    }
    return Size(width.ceilToDouble() + 2, height.ceilToDouble() + 2);
  }

  Widget _tile(TrumpChoice c, double w, Size content) {
    final suit = c.suit;
    final selected = _selected == c;
    final special = suit == null;
    final bg = switch (c) {
      TrumpChoice.joker => Royal.plum,
      TrumpChoice.seventhCard => Royal.brown,
      _ => Royal.ivory,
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
          transform: Matrix4.translationValues(0, selected ? -_lift : 0, 0),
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
            child: SizedBox.fromSize(
              size: content,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (special)
                    Text(
                      _title(c),
                      textAlign: TextAlign.center,
                      style: _titleStyle,
                    )
                  else ...[
                    SuitMark(suit: suit, size: _markSize),
                    Text(
                      trumpLabel(c),
                      textAlign: TextAlign.center,
                      style: _labelStyle,
                    ),
                  ],
                  Text(
                    _note(c),
                    textAlign: TextAlign.center,
                    style: _noteStyle.copyWith(
                      color: special ? Royal.textMuted : Royal.inkSoft,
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

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 8.0;
      final maxH = box.maxHeight.isFinite ? box.maxHeight : 600.0;
      final tight = widget.landscape && maxH < 180;
      // A short landscape pane has no room to lift the selected tile (its
      // gold border and glow still mark it).
      _lift = tight ? 0 : 6;
      final liftGap = tight ? 2.0 : 8.0;
      final confirmGap = widget.landscape ? 6.0 : 10.0;
      // Everything but the tiles, measured so the confirm button always
      // fits below them.
      final base = DefaultTextStyle.of(context).style;
      final scaler = MediaQuery.textScalerOf(context);
      double textHeight(String text, TextStyle style) {
        final tp = TextPainter(
          text: TextSpan(text: text, style: base.merge(style)),
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          textScaler: scaler,
        )..layout(maxWidth: box.maxWidth);
        final h = tp.height;
        tp.dispose();
        return h;
      }

      final double chrome;
      if (tight) {
        chrome = 48 + liftGap + 4; // title and confirm share one row
      } else {
        chrome =
            textHeight(
              'Choose trump',
              Royal.title(widget.landscape ? 18 : 22),
            ) +
            textHeight(_hint, _hintStyle) +
            liftGap +
            confirmGap +
            48 +
            2;
      }
      final content = _contentSize(context);
      Widget row(List<TrumpChoice> cs, double w) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (final (i, c) in cs.indexed)
            Padding(
              padding: EdgeInsets.only(left: i == 0 ? 0 : gap),
              child: _tile(c, math.max(w, 36), content),
            ),
        ],
      );
      const specials = [TrumpChoice.seventhCard, TrumpChoice.joker];
      const suits = [
        TrumpChoice.spades,
        TrumpChoice.hearts,
        TrumpChoice.diamonds,
        TrumpChoice.clubs,
      ];
      // Two rows: [7th CARD][JOKER] over the four suits.
      final twoRowW = math.min(
        96.0,
        math.min(
          (box.maxWidth - 3 * gap) / 4,
          (maxH - chrome - gap) / 2 / _cardHeightRatio,
        ),
      );
      final twoRows = [
        row(specials, twoRowW),
        const SizedBox(height: gap),
        row(suits, twoRowW),
      ];
      final List<Widget> rows;
      if (widget.landscape) {
        // One row of six, unless that makes the tiles too small and two
        // rows give bigger ones.
        final oneRowW = math.min(
          92.0,
          math.min(
            (box.maxWidth - 5 * gap) / 6,
            (maxH - chrome) / _cardHeightRatio,
          ),
        );
        rows = oneRowW < 60 && twoRowW > oneRowW
            ? twoRows
            : [
                row([...specials, ...suits], oneRowW),
              ];
      } else {
        rows = twoRows;
      }
      final confirm = FilledButton(
        style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
        onPressed: _selected == null
            ? null
            : () => widget.onConfirm(_selected!),
        child: Text(
          _selected == null ? 'Select an option' : _confirmText(_selected!),
        ),
      );
      final tightTitle = Text.rich(
        TextSpan(
          text: 'Choose trump',
          style: Royal.title(18),
          children: const [
            TextSpan(
              text: '  · only you will know',
              style: TextStyle(
                color: Royal.textSoft,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        textAlign: TextAlign.start,
      );
      final headingAndChoices = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tight)
            // A short landscape screen: the privacy hint joins the title and
            // the confirm button sits beside them, leaving the height to
            // the tiles.
            Row(
              children: [
                Expanded(child: tightTitle),
                const SizedBox(width: 8),
                Flexible(child: confirm),
              ],
            )
          else ...[
            Text(
              'Choose trump',
              textAlign: TextAlign.center,
              style: Royal.title(widget.landscape ? 18 : 22),
            ),
            const Text(_hint, textAlign: TextAlign.center, style: _hintStyle),
          ],
          // Room for a selected tile, which lifts.
          SizedBox(height: liftGap),
          ...rows,
        ],
      );
      if (tight) {
        return SingleChildScrollView(child: headingAndChoices);
      }
      if (widget.landscape) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(child: SingleChildScrollView(child: headingAndChoices)),
            SizedBox(height: confirmGap),
            confirm,
          ],
        );
      }
      return SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            headingAndChoices,
            SizedBox(height: confirmGap),
            confirm,
          ],
        ),
      );
    },
  );
}
