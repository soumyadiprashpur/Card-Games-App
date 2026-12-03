import 'package:engine_29/engine_29.dart' hide Card;
import 'package:material_ui/material_ui.dart';

import 'playing_card.dart';

/// The cards in the middle of the table. When a trick is won, it stays put
/// for a moment (winner highlighted), then the four cards slide to the
/// winner's seat and fade.
class TrickArea extends StatefulWidget {
  const TrickArea({
    super.key,
    required this.currentTrick,
    required this.lastTrick,
    required this.completedCount,
    required this.handNumber,
    required this.slotOf,
    required this.exitOf,
    required this.cardWidth,
    this.trumpSuit,
    this.nameOf,
    this.hold = const Duration(milliseconds: 450),
    this.slide = const Duration(milliseconds: 400),
  });

  final List<PlayedCard> currentTrick;
  final CompletedTrick? lastTrick;
  final int completedCount;
  final int handNumber;

  /// Where each seat's card sits in the trick area.
  final Alignment Function(int seat) slotOf;

  /// Where a winner's collected cards fly to (towards that seat).
  final Alignment Function(int seat) exitOf;
  final double cardWidth;

  /// Trump suit as the viewer knows it (marks trump cards), if any.
  final Suit? trumpSuit;

  /// Seat names for the "Won by East · 3 pts" label during the hold.
  final String Function(int seat)? nameOf;
  final Duration hold;
  final Duration slide;

  @override
  State<TrickArea> createState() => _TrickAreaState();
}

class _TrickAreaState extends State<TrickArea>
    with SingleTickerProviderStateMixin {
  // One controller covers the pause and the slide (no Timer needed).
  late final AnimationController _ctrl =
      AnimationController(vsync: this, duration: widget.hold + widget.slide)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed && mounted) {
            setState(() => _collecting = null);
          }
        });
  CompletedTrick? _collecting;

  @override
  void didUpdateWidget(TrickArea old) {
    super.didUpdateWidget(old);
    final newTrick =
        widget.handNumber == old.handNumber &&
        widget.completedCount > old.completedCount &&
        widget.lastTrick != null;
    if (newTrick) {
      _collecting = widget.lastTrick;
      _ctrl.forward(from: 0);
    } else if (widget.currentTrick.isNotEmpty ||
        widget.handNumber != old.handNumber) {
      _stop();
    }
  }

  void _stop() {
    _ctrl.stop();
    _collecting = null;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Widget _card(PlayedCard p, {bool winner = false}) => PlayingCard(
    key: ValueKey(p.card.code),
    card: p.card,
    width: widget.cardWidth,
    highlighted: winner,
    trump: widget.trumpSuit != null && p.card.suit == widget.trumpSuit,
  );

  @override
  Widget build(BuildContext context) {
    if (widget.currentTrick.isNotEmpty) {
      return Stack(
        children: [
          for (final p in widget.currentTrick)
            Align(
              alignment: widget.slotOf(p.seat),
              child: TweenAnimationBuilder<double>(
                key: ValueKey('in-${p.card.code}'),
                tween: Tween(begin: 0.6, end: 1),
                duration: const Duration(milliseconds: 180),
                builder: (_, v, child) =>
                    Transform.scale(scale: v, child: child),
                child: _card(p),
              ),
            ),
        ],
      );
    }
    final t = _collecting;
    if (t == null) return const SizedBox.expand();
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final total = (widget.hold + widget.slide).inMicroseconds;
        final elapsed = _ctrl.value * total - widget.hold.inMicroseconds;
        final v = Curves.easeIn.transform(
          (elapsed / widget.slide.inMicroseconds).clamp(0.0, 1.0),
        );
        final name = widget.nameOf;
        return Stack(
          clipBehavior: Clip.none, // cards fly out towards the winner's seat
          children: [
            for (final p in t.cards)
              Align(
                alignment: Alignment.lerp(
                  widget.slotOf(p.seat),
                  widget.exitOf(t.winner),
                  v,
                )!,
                child: Opacity(
                  opacity: (1 - v).clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 1 - 0.3 * v,
                    child: _card(p, winner: p.seat == t.winner),
                  ),
                ),
              ),
            if (elapsed < 0 && name != null)
              Align(
                alignment: Alignment.center,
                child: _WonLabel(
                  text:
                      '${name(t.winner)} won'
                      ' · ${t.points} ${t.points == 1 ? 'pt' : 'pts'}',
                ),
              ),
          ],
        );
      },
    );
  }
}

class _WonLabel extends StatelessWidget {
  const _WonLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0xE63A0812),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: const Color(0xFFE9C46A), width: 1.5),
    ),
    child: Text(
      text,
      style: const TextStyle(
        color: Color(0xFFE9C46A),
        fontWeight: FontWeight.w800,
        fontSize: 14,
      ),
    ),
  );
}
