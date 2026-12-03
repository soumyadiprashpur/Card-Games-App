import 'dart:async';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/game_controller.dart';
import 'bid_controls.dart';
import 'felt_layout.dart';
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

/// How long the finished table stays up after the last trick is collected
/// when trump was revealed in trick 8, so the reveal banner and the flip
/// are seen before the hand result covers them (audit U7).
const lastTrickRevealHold = Duration(milliseconds: 1500);

class TableScreen extends ConsumerStatefulWidget {
  const TableScreen({super.key});

  @override
  ConsumerState<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends ConsumerState<TableScreen> {
  /// The finished-hand table shown during [lastTrickRevealHold].
  MatchState? _held;
  Timer? _holdTimer;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _onSession(GameSession? prev, GameSession next) {
    final was = prev?.collectingState;
    final m = next.match;
    if (was == null || next.collectingState != null || m == null) return;
    final r = m.state.lastHandResult;
    if (!m.awaitingHandAck || r == null || r.handNumber != was.handNumber) {
      return;
    }
    if (!r.trumpRevealed || r.revealTrick != 8) return;
    _holdTimer?.cancel();
    setState(() => _held = was);
    _holdTimer = Timer(lastTrickRevealHold, () {
      if (mounted) setState(() => _held = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(gameProvider, _onSession);
    final session = ref.watch(gameProvider);
    final m = session.match;
    if (m == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              ErrorBanner(session: session),
              Expanded(
                child: Center(
                  child: FilledButton(
                    onPressed: () => context.go('/'),
                    child: const Text('Home'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final held = _held != null && m.awaitingHandAck ? _held : null;
    final shown = session.collectingState ?? held;
    final view = Engine.viewFor(shown ?? m.state, m.humanSeat);
    final ctx = TableCtx(
      m: m,
      view: view,
      busy: session.busy,
      collecting: shown != null,
    );
    final Widget body;
    if (shown == null && m.awaitingHandAck) {
      body = ResultOverlay(child: HandResultPanel(m: m));
    } else if (shown == null && m.state.phase == Phase.matchEnd) {
      body = ResultOverlay(child: MatchResultPanel(m: m));
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          final landscape = box.maxWidth > box.maxHeight * 1.15;
          return Stack(
            children: [
              landscape
                  ? _LandscapeTable(ctx: ctx, height: box.maxHeight)
                  : _PortraitTable(ctx: ctx, height: box.maxHeight),
              RevealBanner(
                view: view,
                human: m.humanSeat,
                alignment: landscape
                    ? const Alignment(-0.25, -0.62)
                    : const Alignment(0, -0.55),
              ),
            ],
          );
        },
      );
    }
    return Scaffold(
      backgroundColor: Royal.velvet,
      body: SafeArea(
        child: Column(
          children: [
            ErrorBanner(session: session),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// "Something went wrong" with a Retry button, while the controller reports
/// an error (a failed save or bot move).
class ErrorBanner extends ConsumerWidget {
  const ErrorBanner({super.key, required this.session});
  final GameSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = session.error;
    if (error == null) return const SizedBox.shrink();
    return Material(
      color: Royal.cream,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Royal.velvetDark),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Something went wrong: $error',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Royal.velvetDark,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Royal.velvetDark,
                foregroundColor: Royal.gold,
              ),
              onPressed: () => ref.read(gameProvider.notifier).retry(),
              child: const Text('Retry'),
            ),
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
          BoxShadow(color: Royal.goldGlow, blurRadius: 14, spreadRadius: 1),
        ]
      : null,
);

// ------------------------------------------------------------------ layouts

class _PortraitTable extends StatelessWidget {
  const _PortraitTable({required this.ctx, required this.height});
  final TableCtx ctx;
  final double height;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    // Short screens get smaller hand cards so the felt keeps room (U12).
    final maxCard = height < 700 ? 60.0 : (height < 780 ? 76.0 : 90.0);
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
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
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
              HandView(ctx: ctx, maxCardWidth: maxCard),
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
              if (!ctx.choosingTrump)
                Container(
                  width: 184,
                  decoration: const BoxDecoration(
                    color: Royal.velvetDark,
                    border: Border(
                      left: BorderSide(color: Royal.trim, width: 2),
                    ),
                  ),
                  padding: const EdgeInsets.all(8),
                  child: v.phase == Phase.play
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                child: StatusLine(ctx: ctx, compact: true),
                              ),
                            ),
                            const SizedBox(height: 4),
                            PlayButtonColumn(ctx: ctx),
                          ],
                        )
                      : SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              StatusLine(ctx: ctx, compact: true),
                              if (v.phase == Phase.auction && ctx.myTurn) ...[
                                const SizedBox(height: 8),
                                BidControls(
                                  key: ValueKey(v.stateVersion),
                                  ctx: ctx,
                                  compact: true,
                                ),
                              ],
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

/// The velvet table: the partner's plate at the top, the side plates with
/// the won-trick piles (left) and the TRUMP slot (right) beneath them, and
/// the trick (or the auction box) in the middle. [FeltLayout] places them
/// from their measured sizes so nothing overlaps.
class _Felt extends StatelessWidget {
  const _Felt({required this.ctx, required this.landscape});
  final TableCtx ctx;
  final bool landscape;

  @override
  Widget build(BuildContext context) {
    final h = ctx.human;
    final v = ctx.view;
    final play = v.phase == Phase.play;
    final hasSlot = v.bidder != null && v.phase != Phase.auction;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [Royal.feltLight, Royal.velvet],
          radius: 0.9,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: LayoutBuilder(
          builder: (context, box) {
            // A short portrait felt can't stack a plate above a tall TRUMP
            // slot: put the captions beside the card instead.
            final slotHorizontal = landscape || !play || box.maxHeight < 236;
            final slotW = slotHorizontal
                ? 44.0
                : (box.maxWidth < 380 ? 48.0 : 56.0);
            Widget center;
            switch (v.phase) {
              case Phase.auction:
                center = FittedBox(
                  fit: BoxFit.scaleDown,
                  child: _AuctionBox(ctx: ctx),
                );
              case Phase.play:
                // The layout gives the trick a square box of
                // trickSpan × card width.
                center = LayoutBuilder(
                  builder: (context, b) => TrickArea(
                    currentTrick: v.currentTrick,
                    collectingTrick:
                        ctx.collecting && v.completedTricks.isNotEmpty
                        ? v.completedTricks.last
                        : null,
                    slotOf: (seat) => seatSlot(seat, h),
                    exitOf: (seat) => seatExit(seat, h),
                    cardWidth: b.maxWidth / trickSpan,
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
            return FeltLayout(
              play: play,
              slotCardWidth: slotW,
              slotHorizontal: slotHorizontal,
              partner: SeatPlate(
                seat: Seats.partner(h),
                ctx: ctx,
                compact: true,
              ),
              left: SeatPlate(seat: (h + 3) % 4, ctx: ctx, compact: landscape),
              right: SeatPlate(
                seat: Seats.next(h),
                ctx: ctx,
                compact: landscape,
              ),
              piles: play
                  ? Flex(
                      direction: landscape ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        WonPile(ctx: ctx, team: Seats.team(h)),
                        WonPile(ctx: ctx, team: 1 - Seats.team(h)),
                      ],
                    )
                  : null,
              you: myCall == null
                  ? null
                  : Column(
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
              slot: hasSlot
                  ? TrumpSlot(
                      key: const ValueKey('trump-slot'),
                      ctx: ctx,
                      cardWidth: slotW,
                      horizontal: slotHorizontal,
                      maxWidth: landscape || !play ? 170 : 150,
                    )
                  : null,
              center: center,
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
