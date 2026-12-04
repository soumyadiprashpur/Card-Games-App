import 'dart:async';

import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';

/// What [seat] last said in the auction: "17", "HOLD 17" or "PASS".
String? lastCallText(SeatView v, int seat) {
  int? high;
  String? text;
  for (final a in v.auction) {
    if (a.isPass) {
      if (a.seat == seat) text = 'PASS';
      continue;
    }
    final hold = high != null && a.bid == high;
    if (a.seat == seat) text = hold ? 'HOLD ${a.bid}' : '${a.bid}';
    high = a.bid;
  }
  return text;
}

/// A large auction bubble ("17", "HOLD 17", "PASS").
class BidBubble extends StatelessWidget {
  const BidBubble({super.key, required this.text, this.big = true});
  final String text;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final pass = text == 'PASS';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: big ? 12 : 8, vertical: 2),
      decoration: BoxDecoration(
        color: pass ? const Color(0x66000000) : Royal.cream,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: pass ? Royal.textMuted : Royal.gold),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: pass ? Royal.textMuted : Royal.velvetDark,
          fontWeight: FontWeight.w900,
          fontSize: big ? 18 : 15,
        ),
      ),
    );
  }
}

/// Below this height a compact [SeatPlate] leaves out its role caption.
const compactPlateRoomy = 56.0;

/// A player's seat: avatar with a gold ring (glowing on turn), name tag,
/// dealer chip, bidder badge, card count and auction bubble.
class SeatPlate extends StatelessWidget {
  const SeatPlate({
    super.key,
    required this.seat,
    required this.ctx,
    this.compact = false,
  });

  final int seat;
  final TableCtx ctx;

  /// Avatar beside the name (landscape).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final onTurn = ctx.activeSeat == seat;
    final name = ctx.name(seat);
    final passed = v.phase == Phase.auction && v.passed[seat];
    final size = compact ? 34.0 : 42.0;
    final showCount = !(v.phase == Phase.auction && v.handCounts[seat] == 0);
    // Online only (all null/false offline, which draws exactly as before).
    final online = ctx.online?.seat(seat);
    final botFor = online != null && online.botControlled;
    final role = ctx.labels.role(seat);
    final deadline = onTurn && !botFor ? ctx.online?.turnDeadline : null;
    // While my own link is down, the others' status is unknown: never show
    // a stale green dot.
    final link = ctx.online?.connection;
    final linkUp =
        link == ConnectionStatus.online || link == ConnectionStatus.slow;

    // Room on the left for the card-count badge so it never sits off the
    // edge of the felt (the felt's padding covers its top).
    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: Royal.velvetMid,
            shape: BoxShape.circle,
            border: Border.all(
              color: onTurn ? Royal.gold : Royal.trim,
              width: onTurn ? 3 : 1.5,
            ),
            boxShadow: onTurn
                ? const [
                    BoxShadow(
                      color: Royal.goldGlowStrong,
                      blurRadius: 12,
                      spreadRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: Text(
            name.substring(0, 1),
            style: TextStyle(
              fontFamily: Royal.titleFamily,
              color: Royal.gold,
              fontWeight: FontWeight.w900,
              fontSize: size * 0.48,
            ),
          ),
        ),
        if (showCount)
          Positioned(
            left: -14,
            top: -6,
            child: Tooltip(
              message: cardsText(v.handCounts[seat]),
              child: Container(
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: Royal.velvetDark,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: Royal.trim),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.style, size: 11, color: Royal.textMuted),
                    const SizedBox(width: 2),
                    Text(
                      '${v.handCounts[seat]}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        height: 1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (v.dealer == seat)
          Positioned(
            right: -4,
            bottom: -2,
            child: Tooltip(
              message: 'Dealer',
              child: Container(
                width: 18,
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Royal.cream,
                  shape: BoxShape.circle,
                  border: Border.all(color: Royal.velvetDark),
                ),
                child: const Text(
                  'D',
                  style: TextStyle(
                    color: Royal.velvetDark,
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
        if (deadline != null)
          Positioned.fill(
            child: TurnDeadlineRing(
              deadline: deadline,
              limit: ctx.online?.turnLimit,
            ),
          ),
        if (online != null)
          Positioned(
            right: -2,
            top: -2,
            child: _SeatDot(
              connected: online.connected && !botFor,
              unknown: !linkUp,
            ),
          ),
      ],
    );

    final paddedAvatar = Padding(
      // Symmetric when stacked, so the avatar stays centred over the name.
      padding: EdgeInsets.only(left: 12, right: compact ? 0 : 12),
      child: avatar,
    );

    final tag = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        color: onTurn ? Royal.gold : const Color(0x80000000),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: onTurn
              ? Royal.velvetDark
              : (botFor ? Royal.textMuted : Colors.white),
          fontWeight: FontWeight.w800,
          fontSize: 14,
        ),
      ),
    );
    // Under a real name: who is playing it, or the seat's role.
    final caption = botFor ? 'Bot · for $name' : role;
    final captionText = caption == null
        ? null
        : Text(
            caption,
            key: ValueKey('plate-caption-$seat'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Royal.textSoft,
              fontWeight: FontWeight.w700,
              fontSize: 11,
            ),
          );

    Widget? extra;
    if (v.phase == Phase.auction) {
      final call = lastCallText(v, seat);
      if (call != null) extra = BidBubble(text: call, big: !compact);
    } else if (v.bidder == seat && v.bid != null) {
      extra = _BidBadge(bid: v.bid!);
    }

    final Widget body;
    if (compact) {
      body = LayoutBuilder(
        builder: (context, box) {
          // A very short felt (a short landscape phone under a banner):
          // the role tag ("Opp.") is dropped first; a bot's "Bot · for"
          // stays.
          final roomy = botFor || box.maxHeight >= compactPlateRoomy;
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              paddedAvatar,
              const SizedBox(width: 6),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tag,
                    if (roomy) ?captionText,
                    if (extra != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: extra,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          paddedAvatar,
          const SizedBox(height: 3),
          tag,
          ?captionText,
          if (extra != null)
            Padding(padding: const EdgeInsets.only(top: 2), child: extra),
        ],
      );
    }
    final facts = [
      name,
      ?caption,
      if (online != null && linkUp && !online.connected) 'disconnected',
      if (showCount) cardsText(v.handCounts[seat]),
      if (v.dealer == seat) 'dealer',
      if (v.phase != Phase.auction && v.bidder == seat && v.bid != null)
        'bid ${v.bid}',
      if (v.phase == Phase.auction) ?lastCallText(v, seat)?.toLowerCase(),
      if (passed) 'passed',
      if (onTurn) 'on turn',
    ];
    return Semantics(
      key: ValueKey('plate-$seat'),
      container: true,
      label: facts.join(', '),
      excludeSemantics: true,
      child: Opacity(opacity: passed ? 0.5 : 1, child: body),
    );
  }
}

/// The bidder's gold badge: gavel + "BID 16", or gavel + "16" where a
/// narrow plate has no room for the word (never cut to "BI…").
class _BidBadge extends StatelessWidget {
  const _BidBadge({required this.bid});
  final int bid;

  static const _style = TextStyle(
    color: Royal.velvetDark,
    fontWeight: FontWeight.w900,
    fontSize: 12,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final full = 'BID $bid';
      final tp = TextPainter(
        text: TextSpan(
          text: full,
          style: DefaultTextStyle.of(context).style.merge(_style),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      // Padding 6+6, the gavel 13 and its gap 2.
      final fits = tp.width + 27 <= box.maxWidth;
      tp.dispose();
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: Royal.gold,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.gavel, size: 13, color: Royal.velvetDark),
            const SizedBox(width: 2),
            Text(fits ? full : '$bid', maxLines: 1, style: _style),
          ],
        ),
      );
    },
  );
}

/// Online only: a small dot on the avatar, green while the player is
/// connected, grey while away or replaced by a bot (app.md §3.4). While my
/// own connection is down ([unknown]) it is a hollow grey ring.
class _SeatDot extends StatelessWidget {
  const _SeatDot({required this.connected, this.unknown = false});
  final bool connected;
  final bool unknown;

  @override
  Widget build(BuildContext context) => Container(
    key: ValueKey(
      unknown
          ? 'seat-dot-unknown'
          : (connected ? 'seat-dot-on' : 'seat-dot-off'),
    ),
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: unknown
          ? Royal.velvetDark
          : (connected ? const Color(0xFF4CC26A) : Royal.textMuted),
      border: Border.all(
        color: unknown ? Royal.textMuted : Royal.velvetDark,
        width: 1.5,
      ),
    ),
  );
}

/// Online only: a gold ring around the on-turn human's avatar that drains
/// until [deadline] (red for the last 5 s). Cosmetic: only the server
/// decides timeouts (app.md §3.3).
///
/// It animates on its own from the moment it is shown (or [deadline]
/// changes) and stops at the deadline. With animations disabled
/// (`MediaQuery.disableAnimations`) it updates once a second instead.
class TurnDeadlineRing extends StatefulWidget {
  const TurnDeadlineRing({
    super.key,
    required this.deadline,
    this.limit,
    this.showSeconds = false,
    this.strokeWidth = 3,
  });

  /// Shows the whole seconds left inside the ring (my own turn countdown);
  /// its key is then `my-turn-ring` instead of `turn-ring`.
  final bool showSeconds;

  final double strokeWidth;

  /// When the turn ends, on the local clock.
  final DateTime deadline;

  /// The full turn time, for the fraction left (a full ring if unknown).
  final Duration? limit;

  /// The ring turns red with this much time left.
  static const warnAt = Duration(seconds: 5);

  @override
  State<TurnDeadlineRing> createState() => _TurnDeadlineRingState();
}

class _TurnDeadlineRingState extends State<TurnDeadlineRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this)
    ..addListener(_tick);

  /// Time left when the countdown (re)started.
  Duration _start = Duration.zero;
  Timer? _seconds;
  int _stepsDone = 0;
  bool _reduced = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.disableAnimationsOf(context);
    if (!_started || reduced != _reduced) {
      _started = true;
      _reduced = reduced;
      _restart();
    }
  }

  @override
  void didUpdateWidget(TurnDeadlineRing old) {
    super.didUpdateWidget(old);
    if (old.deadline != widget.deadline) _restart();
  }

  void _restart() {
    _seconds?.cancel();
    _ctrl.stop();
    final left = widget.deadline.difference(DateTime.now());
    _start = left > Duration.zero ? left : Duration.zero;
    _stepsDone = 0;
    if (_start == Duration.zero) {
      _ctrl.value = 1;
      return;
    }
    if (_reduced) {
      // A static ring that steps once a second (app.md §7).
      _seconds = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _stepsDone++);
        if (_left == Duration.zero) t.cancel();
      });
    } else {
      _ctrl
        ..duration = _start
        ..forward(from: 0);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  /// Time left now.
  Duration get _left {
    if (_reduced) {
      final left = _start - Duration(seconds: _stepsDone);
      return left > Duration.zero ? left : Duration.zero;
    }
    return _start * (1 - _ctrl.value);
  }

  @override
  void dispose() {
    _seconds?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final total = widget.limit;
    final fraction = total == null || total <= Duration.zero
        ? 1.0
        : (left.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
    final secs = (left.inMilliseconds / 1000).ceil();
    final warn = left < TurnDeadlineRing.warnAt;
    final color = warn ? Colors.redAccent : Royal.gold;
    if (widget.showSeconds) {
      return IgnorePointer(
        child: Semantics(
          label: '$secs seconds left',
          excludeSemantics: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              CircularProgressIndicator(
                key: const ValueKey('my-turn-ring'),
                value: fraction,
                strokeWidth: widget.strokeWidth,
                color: color,
                backgroundColor: const Color(0x33FFFFFF),
              ),
              Center(
                child: Text(
                  '$secs',
                  key: const ValueKey('my-turn-seconds'),
                  maxLines: 1,
                  softWrap: false,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                    color: warn ? Colors.redAccent : Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 10,
                    height: 1,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return IgnorePointer(
      child: Semantics(
        label: secs <= 10 ? '$secs s left' : null,
        child: CircularProgressIndicator(
          key: const ValueKey('turn-ring'),
          value: fraction,
          strokeWidth: widget.strokeWidth,
          color: color,
          backgroundColor: Colors.transparent,
        ),
      ),
    );
  }
}
