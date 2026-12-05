/// What a player wants to do, without who/when (see [PokerAction]).
/// Moves compare by value. Amounts are street totals ("raise to").
sealed class PokerMove {
  const PokerMove();

  String get type;
  Map<String, Object?> toJson() => {'type': type};

  static PokerMove fromJson(Map<String, Object?> j) {
    final type = j['type'];
    return switch (type) {
      'fold' => const FoldMove(),
      'check' => const CheckMove(),
      'call' => const CallMove(),
      'bet' => BetMove(j['amountTo'] as int),
      'raise' => RaiseMove(j['amountTo'] as int),
      'allIn' => const AllInMove(),
      _ => throw FormatException('Unknown poker move type: $type'),
    };
  }

  Object? get _payload => null;

  @override
  bool operator ==(Object other) =>
      other is PokerMove &&
      other.runtimeType == runtimeType &&
      _payload == other._payload;

  @override
  int get hashCode => Object.hash(type, _payload);

  @override
  String toString() => _payload == null ? type : '$type($_payload)';
}

class FoldMove extends PokerMove {
  const FoldMove();
  @override
  String get type => 'fold';
}

class CheckMove extends PokerMove {
  const CheckMove();
  @override
  String get type => 'check';
}

/// Matches the current bet (or puts in everything if that is less).
class CallMove extends PokerMove {
  const CallMove();
  @override
  String get type => 'call';
}

/// First bet on a street after the flop. [amountTo] is the seat's total
/// for this street after the bet.
class BetMove extends PokerMove {
  const BetMove(this.amountTo);
  final int amountTo;
  @override
  String get type => 'bet';
  @override
  Object? get _payload => amountTo;
  @override
  Map<String, Object?> toJson() => {'type': type, 'amountTo': amountTo};
}

/// Raise when there is already a bet (preflop the big blind counts as a
/// bet). [amountTo] is the seat's total for this street after the raise.
class RaiseMove extends PokerMove {
  const RaiseMove(this.amountTo);
  final int amountTo;
  @override
  String get type => 'raise';
  @override
  Object? get _payload => amountTo;
  @override
  Map<String, Object?> toJson() => {'type': type, 'amountTo': amountTo};
}

/// Puts in every remaining chip: a call, bet or raise as the amount works out.
class AllInMove extends PokerMove {
  const AllInMove();
  @override
  String get type => 'allIn';
}

/// A move submitted by a seat. [actionId] (to recognise retries) and
/// [expectedVersion] (to reject moves made against an old state) are
/// optional; when [expectedVersion] is given it must equal the state's
/// `stateVersion`.
class PokerAction {
  const PokerAction({
    required this.seat,
    required this.move,
    this.actionId,
    this.expectedVersion,
  });

  final int seat;
  final PokerMove move;
  final String? actionId;
  final int? expectedVersion;

  Map<String, Object?> toJson() => {
        'seat': seat,
        'move': move.toJson(),
        if (actionId != null) 'actionId': actionId,
        if (expectedVersion != null) 'expectedVersion': expectedVersion,
      };

  factory PokerAction.fromJson(Map<String, Object?> j) => PokerAction(
        seat: j['seat'] as int,
        move: PokerMove.fromJson((j['move'] as Map).cast<String, Object?>()),
        actionId: j['actionId'] as String?,
        expectedVersion: j['expectedVersion'] as int?,
      );

  @override
  String toString() => 'PokerAction(seat $seat, $move'
      '${expectedVersion == null ? '' : ', v$expectedVersion'})';
}
