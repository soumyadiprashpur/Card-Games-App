import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'playing_card.dart';
import 'theme.dart';

/// A small ivory chip with a suit mark, readable on maroon for all suits.
class SuitChip extends StatelessWidget {
  const SuitChip({super.key, required this.suit, this.size = 15});
  final Suit suit;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.all(size * 0.14),
    decoration: BoxDecoration(
      color: Royal.ivory,
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: SuitMark(suit: suit, size: size),
  );
}

/// Text in which every suit symbol (♠ ♥ ♦ ♣) is drawn as a [SuitChip], so a
/// black suit stays readable on maroon or gold (a text glyph would take the
/// text colour, or come out dark on some phones). Screen readers get
/// [text] as written.
class SuitText extends StatelessWidget {
  const SuitText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;

  static final _suits = {for (final s in Suit.values) s.symbol: s};

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final chip = (base.fontSize ?? 14) * 0.8;
    final spans = <InlineSpan>[];
    final plain = StringBuffer();
    void flush() {
      if (plain.isEmpty) return;
      spans.add(TextSpan(text: plain.toString()));
      plain.clear();
    }

    final chars = text.characters.toList();
    for (final ch in chars) {
      // The suit symbol may carry U+FE0E (text presentation) with it.
      final suit = _suits[ch.replaceAll('︎', '')];
      if (suit == null) {
        plain.write(ch);
        continue;
      }
      flush();
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: SuitChip(suit: suit, size: chip),
          ),
        ),
      );
    }
    flush();
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      semanticsLabel: text,
    );
  }
}
