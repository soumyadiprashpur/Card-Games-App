import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'playing_card.dart';
import 'table_ctx.dart';

/// The human's cards.
///
/// Portrait: more than 4 cards in two rows of 4, otherwise one big row.
/// Landscape: one overlapping fan. Playable cards are raised and the others
/// dimmed, only while a card must be chosen. The face-down 7th card lives
/// in the TRUMP slot (and joins the hand only when it is the last card).
class HandView extends ConsumerWidget {
  const HandView({
    super.key,
    required this.ctx,
    this.landscape = false,
    this.landscapeCardWidth = 70,
    this.maxCardWidth = 90,
  });

  final TableCtx ctx;
  final bool landscape;
  final double landscapeCardWidth;

  /// Portrait card width cap (smaller on short screens).
  final double maxCardWidth;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playable = ctx.busy ? const <Move>[] : ctx.legal;
    PlayCardMove? moveFor(Card c) {
      for (final mv in playable) {
        if (mv is PlayCardMove && mv.card == c) return mv;
      }
      return null;
    }

    final choosingCard = playable.any((mv) => mv is PlayCardMove);
    var hand = sortedHand(ctx.view.myHand);
    // Trick 8 with only the face-down 7th card left: show it here too, so
    // the hand row isn't empty and the card can be played from it (U24).
    final forced = ctx.forcedSeventh;
    if (hand.isEmpty && forced != null) hand = [forced.card];
    final trumpSuit = ctx.view.trumpSuit;

    Widget card(Card c, double w) {
      final mv = moveFor(c);
      return AnimatedSlide(
        duration: const Duration(milliseconds: 150),
        offset: choosingCard && mv != null
            ? const Offset(0, -0.07)
            : Offset.zero,
        child: PlayingCard(
          card: c,
          width: w,
          enabled: !choosingCard || mv != null,
          trump: trumpSuit != null && c.suit == trumpSuit,
          onTap: mv == null ? null : () => sendMove(context, ref, mv),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        if (landscape) {
          final w = landscapeCardWidth;
          final n = hand.length;
          if (n == 0) return SizedBox(height: w * 1.4 + 8);
          final step = n == 1
              ? 0.0
              : math.min(w + 6, (box.maxWidth - w) / (n - 1));
          return SizedBox(
            height: w * 1.4 + 8,
            child: Center(
              child: SizedBox(
                width: w + step * (n - 1),
                height: w * 1.4 + 8,
                child: Stack(
                  children: [
                    for (final (i, c) in hand.indexed)
                      Positioned(left: step * i, top: 8, child: card(c, w)),
                  ],
                ),
              ),
            ),
          );
        }
        final w = math.min(maxCardWidth, (box.maxWidth - 3 * _gap) / 4);
        Widget row(List<Card> cs) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (i, c) in cs.indexed)
                Padding(
                  padding: EdgeInsets.only(left: i == 0 ? 0 : _gap),
                  child: card(c, w),
                ),
            ],
          ),
        );
        if (hand.isEmpty) return SizedBox(height: w * 1.4 + 8);
        if (hand.length <= 4) return row(hand);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [row(hand.sublist(0, 4)), row(hand.sublist(4))],
        );
      },
    );
  }
}
