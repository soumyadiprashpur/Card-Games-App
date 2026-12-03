import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// One six-card: [shown] of its six pips are uncovered (0–6).
class SixCard extends StatelessWidget {
  const SixCard({
    super.key,
    required this.red,
    required this.shown,
    this.width = 32,
  });

  final bool red;
  final int shown;
  final double width;

  @override
  Widget build(BuildContext context) {
    final pip = red ? '♥︎' : '♠︎';
    final color = red ? Royal.cardRed : Royal.cardBlack;
    final active = shown > 0;
    return Opacity(
      opacity: active ? 1 : 0.35,
      child: Container(
        width: width,
        height: width * 1.42,
        padding: EdgeInsets.symmetric(
          horizontal: width * 0.14,
          vertical: width * 0.12,
        ),
        decoration: BoxDecoration(
          color: Royal.ivory,
          borderRadius: BorderRadius.circular(width * 0.16),
          boxShadow: const [
            BoxShadow(
              blurRadius: 2,
              color: Color(0x59000000),
              offset: Offset(0, 1),
            ),
          ],
        ),
        child: GridView.count(
          crossAxisCount: 2,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          childAspectRatio: 1.1,
          children: [
            for (var i = 0; i < 6; i++)
              Center(
                child: Text(
                  pip,
                  style: TextStyle(
                    color: color.withValues(alpha: i < shown ? 1 : 0.15),
                    fontSize: width * 0.3,
                    height: 1,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A team's score shown with two sixes: the red six counts plus points and
/// the black six counts minus points (RULES: two sixes per team).
class SixScore extends StatelessWidget {
  const SixScore({
    super.key,
    required this.score,
    required this.label,
    this.alignEnd = false,
    this.width = 32,
  });

  final int score;
  final String label;
  final bool alignEnd;
  final double width;

  @override
  Widget build(BuildContext context) {
    final plus = score > 0 ? score.clamp(0, 6) : 0;
    final minus = score < 0 ? (-score).clamp(0, 6) : 0;
    final cards = [
      SixCard(red: true, shown: plus, width: width),
      SizedBox(width: width * 0.18),
      SixCard(red: false, shown: minus, width: width),
    ];
    final text = Flexible(
      child: Column(
        crossAxisAlignment: alignEnd
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Royal.textMuted, fontSize: 12),
          ),
          Text(
            score > 0 ? '+$score' : '$score',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 17,
            ),
          ),
        ],
      ),
    );
    return Semantics(
      label: '$label score $score',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: alignEnd
            ? [text, const SizedBox(width: 6), ...cards]
            : [...cards, const SizedBox(width: 6), text],
      ),
    );
  }
}
