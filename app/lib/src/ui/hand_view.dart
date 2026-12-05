import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'playing_card.dart';
import 'table_ctx.dart';

/// The human's cards.
///
/// Always one row. Portrait cards sit side by side when they fit at
/// [HandView.minOneRowCard] or more, otherwise they overlap a little.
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

  /// The smallest portrait card width at which a hand of more than 4
  /// cards is laid out in one row.
  static const minOneRowCard = 54.0;

  /// In an overlapping row, the share of each card's width left uncovered
  /// (enough for the rank, suit, points badge and trump star).
  static const minVisible = 0.52;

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

    Widget card(Card c, double w, {bool leftIndex = false}) {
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
          leftIndex: leftIndex,
          onTap: mv == null ? null : () => sendMove(context, ref, mv),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final n = hand.length;
        final avail = box.maxWidth;
        // Landscape uses its fixed width. Portrait cards fill the row up to
        // the cap; when they can't sit side by side at [minOneRowCard], they
        // overlap, each still showing at least [minVisible] of its width.
        final sideBySide = n == 0
            ? maxCardWidth
            : math.min(maxCardWidth, (avail - (n - 1) * _gap) / n);
        final overlap = landscape || sideBySide < minOneRowCard;
        final double w;
        if (landscape) {
          w = landscapeCardWidth;
        } else if (!overlap) {
          w = sideBySide;
        } else {
          w = math.min(maxCardWidth, avail / (1 + (n - 1) * minVisible));
        }
        if (n == 0) return SizedBox(height: w * 1.4 + 8);
        final step = n == 1
            ? 0.0
            : math.min(w + (overlap ? 6 : _gap), (avail - w) / (n - 1));
        return SizedBox(
          height: w * 1.4 + 8,
          child: Center(
            child: SizedBox(
              width: w + step * (n - 1),
              height: w * 1.4 + 8,
              child: Stack(
                children: [
                  for (final (i, c) in hand.indexed)
                    Positioned(
                      left: step * i,
                      top: 8,
                      child: card(c, w, leftIndex: step < w),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
