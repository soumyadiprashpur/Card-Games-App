/// "Create a poker room": the number of players (2–10, default 6) and the
/// bots for empty seats.
library;

import 'package:material_ui/material_ui.dart';

import '../../online/protocol.dart';
import '../friends/friends_hub.dart' show BotChoiceTile;
import '../theme.dart';

/// What the host picked.
typedef PokerRoomChoice = ({BotDifficulty bots, int seats});

/// Shows the sheet. Null when dismissed.
Future<PokerRoomChoice?> showPokerCreateSheet(BuildContext context) =>
    showModalBottomSheet<PokerRoomChoice>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Royal.velvetDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        side: BorderSide(color: Royal.trim, width: 2),
      ),
      builder: (_) => const _PokerCreateSheet(),
    );

class _PokerCreateSheet extends StatefulWidget {
  const _PokerCreateSheet();

  @override
  State<_PokerCreateSheet> createState() => _PokerCreateSheetState();
}

class _PokerCreateSheetState extends State<_PokerCreateSheet> {
  BotDifficulty _bots = BotDifficulty.easy;
  int _seats = defaultPokerSeats;

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 500;
    final seats = PokerSeatStepper(
      seats: _seats,
      onChanged: (n) => setState(() => _seats = n),
    );
    final bots = [
      for (final d in BotDifficulty.values)
        BotChoiceTile(
          difficulty: d,
          selected: _bots == d,
          onTap: () => setState(() => _bots = d),
        ),
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: short ? 640 : 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'New poker room',
                  style: Royal.title(20),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                if (short)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: seats),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: bots,
                        ),
                      ),
                    ],
                  )
                else ...[
                  seats,
                  const SizedBox(height: 8),
                  const Text(
                    'Bots for empty seats',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  ...bots,
                ],
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('poker-create-confirm'),
                  onPressed: () =>
                      Navigator.of(context).pop((bots: _bots, seats: _seats)),
                  child: const Text('Create room'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Players  [−] 6 [+]" with the range 2–10. [onChanged] null: read-only.
class PokerSeatStepper extends StatelessWidget {
  const PokerSeatStepper({
    super.key,
    required this.seats,
    required this.onChanged,
    this.min = minPokerSeats,
    this.max = maxPokerSeats,
    this.compact = false,
  });

  final int seats;
  final ValueChanged<int>? onChanged;
  final int min;
  final int max;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final change = onChanged;
    return Semantics(
      container: true,
      label: '$seats players',
      child: Row(
        children: [
          Expanded(
            child: Text(
              'Players',
              style: TextStyle(
                fontSize: compact ? 15 : 16,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          IconButton.outlined(
            key: const ValueKey('poker-seats-minus'),
            tooltip: 'Fewer players',
            visualDensity: compact ? VisualDensity.compact : null,
            color: Royal.gold,
            onPressed: change == null || seats <= min
                ? null
                : () => change(seats - 1),
            icon: const Icon(Icons.remove),
          ),
          SizedBox(
            width: 40,
            child: Text(
              '$seats',
              key: const ValueKey('poker-seats-value'),
              textAlign: TextAlign.center,
              style: Royal.title(compact ? 20 : 24),
            ),
          ),
          IconButton.outlined(
            key: const ValueKey('poker-seats-plus'),
            tooltip: 'More players',
            visualDensity: compact ? VisualDensity.compact : null,
            color: Royal.gold,
            onPressed: change == null || seats >= max
                ? null
                : () => change(seats + 1),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }
}
