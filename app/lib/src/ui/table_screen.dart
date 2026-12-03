import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/game_controller.dart';
import 'bid_controls.dart';
import 'hand_view.dart';
import 'last_trick.dart';
import 'result_panels.dart';
import 'seat_plate.dart';
import 'table_actions.dart';
import 'table_ctx.dart';
import 'table_header.dart';
import 'theme.dart';
import 'trick_area.dart';
import 'trump_picker.dart';
import 'trump_slot.dart';

export 'table_text.dart' show seatName, teamName;

class TableScreen extends ConsumerWidget {
  const TableScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(gameProvider);
    final m = session.match;
    if (m == null) {
      return Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () => context.go('/'),
            child: const Text('Home'),
          ),
        ),
      );
    }
    final view = Engine.viewFor(m.state, m.humanSeat);
    final ctx = TableCtx(m: m, view: view, busy: session.busy);
    return Scaffold(
      backgroundColor: Royal.velvet,
      body: SafeArea(
        child: Stack(
          children: [
            LayoutBuilder(
              builder: (context, box) => box.maxWidth > box.maxHeight * 1.15
                  ? _LandscapeTable(ctx: ctx, height: box.maxHeight)
                  : _PortraitTable(ctx: ctx),
            ),
            RevealBanner(view: view, human: m.humanSeat),
            if (m.awaitingHandAck)
              ResultOverlay(child: HandResultPanel(m: m))
            else if (m.state.phase == Phase.matchEnd)
              ResultOverlay(child: MatchResultPanel(m: m)),
          ],
        ),
      ),
    );
  }
}

/// The bottom bar glows gold while it is the human's turn.
BoxDecoration _handBar(bool glow) => BoxDecoration(
  color: Royal.velvetDark,
  border: Border(
    top: BorderSide(color: glow ? Royal.gold : Royal.trim, width: glow ? 3 : 2),
  ),
  boxShadow: glow
      ? const [
          BoxShadow(color: Color(0x66E9C46A), blurRadius: 14, spreadRadius: 1),
        ]
      : null,
);

// ------------------------------------------------------------------ layouts

class _PortraitTable extends StatelessWidget {
  const _PortraitTable({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    return Column(
      children: [
        TableHeader(ctx: ctx),
        Expanded(
          child: ctx.choosingTrump
              ? _PickerPane(ctx: ctx, landscape: false)
              : _Felt(ctx: ctx, landscape: false),
        ),
        Container(
          width: double.infinity,
          decoration: _handBar(ctx.myTurn),
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusLine(ctx: ctx),
              if (v.phase == Phase.play) ...[
                const SizedBox(height: 4),
                PlayButtons(ctx: ctx),
              ],
              if (v.phase == Phase.auction && ctx.myTurn) ...[
                const SizedBox(height: 6),
                BidControls(key: ValueKey(v.stateVersion), ctx: ctx),
              ],
              HandView(ctx: ctx),
            ],
          ),
        ),
      ],
    );
  }
}

class _LandscapeTable extends StatelessWidget {
  const _LandscapeTable({required this.ctx, required this.height});
  final TableCtx ctx;
  final double height;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final cardW = (height * 0.17).clamp(44.0, 70.0);
    return Column(
      children: [
        TableScoreBar(ctx: ctx),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ctx.choosingTrump
                    ? _PickerPane(ctx: ctx, landscape: true)
                    : _Felt(ctx: ctx, landscape: true),
              ),
              Container(
                width: 184,
                decoration: const BoxDecoration(
                  color: Royal.velvetDark,
                  border: Border(left: BorderSide(color: Royal.trim, width: 2)),
                ),
                padding: const EdgeInsets.all(8),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      StatusLine(ctx: ctx, compact: true),
                      const SizedBox(height: 8),
                      if (v.phase == Phase.play) PlayButtonColumn(ctx: ctx),
                      if (v.phase == Phase.auction && ctx.myTurn)
                        BidControls(
                          key: ValueKey(v.stateVersion),
                          ctx: ctx,
                          compact: true,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          decoration: _handBar(ctx.myTurn),
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: HandView(ctx: ctx, landscape: true, landscapeCardWidth: cardW),
        ),
      ],
    );
  }
}

class _PickerPane extends ConsumerWidget {
  const _PickerPane({required this.ctx, required this.landscape});
  final TableCtx ctx;
  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: TrumpPicker(
          hand: ctx.view.myHand,
          landscape: landscape,
          onConfirm: ctx.busy
              ? (_) {}
              : (c) => sendMove(context, ref, ChooseTrumpMove(c)),
        ),
      ),
    ),
  );
}

// --------------------------------------------------------------------- felt

/// The velvet table: seat plates around the trick (or the auction box), the
/// TRUMP slot bottom-right and the won-trick piles in the top corners.
class _Felt extends StatelessWidget {
  const _Felt({required this.ctx, required this.landscape});
  final TableCtx ctx;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final h = ctx.human;
    final partner = Seats.partner(h);
    final left = (h + 3) % 4;
    final right = Seats.next(h);
    final v = ctx.view;

    Alignment slotOf(int seat) {
      if (seat == partner) return Alignment.topCenter;
      if (seat == left) return Alignment.centerLeft;
      if (seat == right) return Alignment.centerRight;
      return Alignment.bottomCenter;
    }

    Alignment exitOf(int seat) {
      if (seat == partner) return const Alignment(0, -2.6);
      if (seat == left) return const Alignment(-3.2, 0);
      if (seat == right) return const Alignment(3.2, 0);
      return const Alignment(0, 2.6);
    }

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [Color(0xFF6E1626), Royal.velvet],
          radius: 0.9,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth, height = box.maxHeight;
            final plateW = landscape ? 124.0 : 84.0;
            final plateH = landscape ? 58.0 : 100.0;
            final cw = math
                .min(
                  (width - 2 * plateW - 12) / 3.1,
                  (height - plateH - 8) / 2.94,
                )
                .clamp(30.0, 90.0);
            final slotW = landscape
                ? math.min(cw, 42.0)
                : math
                      .min(cw * 0.85, (height * 0.38 - 60) / 1.4)
                      .clamp(32.0, 52.0);
            // Outside play the top corners are free (no trick piles), so portrait
            // side plates move up and leave the middle to the auction box or
            // the double prompt.
            final sideY = landscape
                ? -0.25
                : (v.phase == Phase.play ? -0.3 : -0.85);

            Widget center;
            switch (v.phase) {
              case Phase.auction:
                center = FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _AuctionBox(ctx: ctx),
                );
              case Phase.play:
                center = SizedBox(
                  width: cw * 3.1,
                  height: cw * 1.4 * 2.1,
                  child: TrickArea(
                    currentTrick: v.currentTrick,
                    lastTrick: v.completedTricks.isEmpty
                        ? null
                        : v.completedTricks.last,
                    completedCount: v.completedTricks.length,
                    handNumber: v.handNumber,
                    slotOf: slotOf,
                    exitOf: exitOf,
                    cardWidth: cw,
                    trumpSuit: v.trumpSuit,
                    nameOf: ctx.name,
                  ),
                );
              case Phase.doubleOpp:
              case Phase.doubleBidTeam:
                center = FittedBox(
                  fit: BoxFit.scaleDown,
                  child: ctx.myTurn
                      ? DoublePrompt(ctx: ctx)
                      : _InfoBox(text: waitingText(ctx)),
                );
              case Phase.trumpSelect:
              case Phase.matchEnd:
                center = FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _InfoBox(text: waitingText(ctx)),
                );
            }
            final myCall = v.phase == Phase.auction ? lastCallText(v, h) : null;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                if (v.phase == Phase.play)
                  Positioned(
                    top: plateH,
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Center(child: center),
                  ),
                if (v.phase == Phase.play) ...[
                  Align(
                    alignment: Alignment.topLeft,
                    child: WonPile(ctx: ctx, team: Seats.team(h)),
                  ),
                  Align(
                    alignment: Alignment.topRight,
                    child: WonPile(ctx: ctx, team: 1 - Seats.team(h)),
                  ),
                ],
                Align(
                  alignment: Alignment.topCenter,
                  child: SeatPlate(seat: partner, ctx: ctx, compact: landscape),
                ),
                Align(
                  alignment: Alignment(-1, sideY),
                  child: SeatPlate(seat: left, ctx: ctx, compact: landscape),
                ),
                Align(
                  alignment: Alignment(1, sideY),
                  child: SeatPlate(seat: right, ctx: ctx, compact: landscape),
                ),
                if (myCall != null)
                  Align(
                    alignment: Alignment.bottomLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'You',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        BidBubble(text: myCall),
                      ],
                    ),
                  ),
                if (v.bidder != null && v.phase != Phase.auction)
                  Align(
                    key: const ValueKey('trump-slot'),
                    alignment: Alignment.bottomRight,
                    child: TrumpSlot(
                      ctx: ctx,
                      cardWidth: slotW,
                      horizontal: landscape,
                    ),
                  ),
                if (v.phase != Phase.play)
                  Positioned(
                    top: plateH,
                    bottom: landscape ? 0 : slotW * 1.4 + 56,
                    left: 0,
                    right: 0,
                    child: Center(child: center),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0x40000000),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0x59D4A84B)),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 15),
      ),
    );
  }
}

/// The auction in the middle of the felt: the high bid and who is duelling.
class _AuctionBox extends StatelessWidget {
  const _AuctionBox({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final holder = v.auctionHolder;
    final challenger = v.auctionChallenger;
    final duel = holder != null && challenger != null
        ? '${ctx.name(holder)} vs ${ctx.name(challenger)}'
        : (v.turn == null ? '' : 'Waiting for ${ctx.name(v.turn!)}');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0x40000000),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x80D4A84B)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'BIDDING',
            style: TextStyle(
              color: Royal.textMuted,
              fontWeight: FontWeight.w800,
              fontSize: 12,
              letterSpacing: 1,
            ),
          ),
          Text(
            v.highBid == null
                ? 'No bids yet'
                : 'High bid ${v.highBid} · ${ctx.name(v.highBidder!)}',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 18,
            ),
          ),
          if (duel.isNotEmpty)
            Text(
              duel,
              style: const TextStyle(color: Royal.textSoft, fontSize: 14),
            ),
        ],
      ),
    );
  }
}
