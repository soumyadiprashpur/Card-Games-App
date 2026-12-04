import 'package:engine_29/engine_29.dart' hide Card;
import 'package:material_ui/material_ui.dart';

import '../game/providers.dart';
import 'playing_card.dart';
import 'theme.dart';

/// The cards in the middle of the table. When a trick is won, it stays put
/// for a moment (winner highlighted), then the four cards slide to the
/// winner's seat and fade.
class TrickArea extends StatefulWidget {
  const TrickArea({
    super.key,
    required this.currentTrick,
    required this.collectingTrick,
    required this.slotOf,
    required this.exitOf,
    required this.cardWidth,
    this.trumpSuit,
    this.wonText,
    this.onCollected,
  });

  /// Called once a collection's hold and slide have finished (the online
  /// table then releases its collection hold).
  final VoidCallback? onCollected;

  final List<PlayedCard> currentTrick;
  final CompletedTrick? collectingTrick;

  /// Where each seat's card sits in the trick area.
  final Alignment Function(int seat) slotOf;

  /// Where a winner's collected cards fly to (towards that seat).
  final Alignment Function(int seat) exitOf;
  final double cardWidth;

  /// Trump suit as the viewer knows it (marks trump cards), if any.
  final Suit? trumpSuit;

  /// The "East won · 3 pts" label shown during the hold.
  final String Function(CompletedTrick trick)? wonText;

  @override
  State<TrickArea> createState() => _TrickAreaState();
}

class _TrickAreaState extends State<TrickArea>
    with SingleTickerProviderStateMixin {
  // One controller covers the pause and the slide (no Timer needed).
  late final AnimationController _ctrl =
      AnimationController(
        vsync: this,
        duration: trickHoldDuration + trickSlideDuration,
      )..addStatusListener((s) {
        if (s == AnimationStatus.completed && mounted) {
          setState(() => _collecting = null);
          widget.onCollected?.call();
        }
      });
  CompletedTrick? _collecting;

  @override
  void initState() {
    super.initState();
    _startCollection();
  }

  @override
  void didUpdateWidget(TrickArea old) {
    super.didUpdateWidget(old);
    if (widget.collectingTrick != old.collectingTrick) _startCollection();
  }

  void _startCollection() {
    _collecting = widget.collectingTrick;
    if (_collecting == null) {
      _ctrl.stop();
    } else {
      _ctrl.forward(from: 0);
    }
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
        final total = (trickHoldDuration + trickSlideDuration).inMicroseconds;
        final elapsed = _ctrl.value * total - trickHoldDuration.inMicroseconds;
        final v = Curves.easeIn.transform(
          (elapsed / trickSlideDuration.inMicroseconds).clamp(0.0, 1.0),
        );
        final won = widget.wonText;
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
            if (elapsed < 0 && won != null)
              // One line even over a small trick (it may spill past it).
              Center(
                child: OverflowBox(
                  maxWidth: double.infinity,
                  child: _WonLabel(text: won(t)),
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
      color: Royal.velvetDark.withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Royal.gold, width: 1.5),
    ),
    child: Text(
      text,
      maxLines: 1,
      softWrap: false,
      style: const TextStyle(
        color: Royal.gold,
        fontWeight: FontWeight.w800,
        fontSize: 14,
      ),
    ),
  );
}
