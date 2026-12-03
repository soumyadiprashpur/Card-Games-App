import 'card.dart';
import 'state.dart' show TrumpChoice;

/// What a player wants to do, without who/when (see [GameAction]).
/// Moves compare by value, so a submitted move can be checked against
/// `Engine.legalActions`.
sealed class Move {
  const Move();

  String get type;
  Map<String, Object?> toJson() => {'type': type};

  static Move fromJson(Map<String, Object?> j) {
    final type = j['type'];
    return switch (type) {
      'bid' => BidMove(j['value'] as int),
      'pass' => const PassMove(),
      'chooseTrump' =>
        ChooseTrumpMove(TrumpChoice.values.byName(j['choice'] as String)),
      'double' => const DoubleMove(),
      'noDouble' => const NoDoubleMove(),
      'redouble' => const RedoubleMove(),
      'noRedouble' => const NoRedoubleMove(),
      'playCard' => PlayCardMove(Card.parse(j['card'] as String)),
      'callReveal' => const CallRevealMove(),
      'claimPair' => const ClaimPairMove(),
      _ => throw FormatException('Unknown move type: $type'),
    };
  }

  @override
  bool operator ==(Object other) =>
      other is Move &&
      other.runtimeType == runtimeType &&
      _payload == other._payload;

  Object? get _payload => null;

  @override
  int get hashCode => Object.hash(type, _payload);

  @override
  String toString() => _payload == null ? type : '$type($_payload)';
}

class BidMove extends Move {
  const BidMove(this.value);
  final int value;
  @override
  String get type => 'bid';
  @override
  Object? get _payload => value;
  @override
  Map<String, Object?> toJson() => {'type': type, 'value': value};
}

class PassMove extends Move {
  const PassMove();
  @override
  String get type => 'pass';
}

/// The bidder's secret trump choice: one of 6 options (RULES.md §5).
class ChooseTrumpMove extends Move {
  const ChooseTrumpMove(this.choice);
  final TrumpChoice choice;
  @override
  String get type => 'chooseTrump';
  @override
  Object? get _payload => choice;
  @override
  Map<String, Object?> toJson() => {'type': type, 'choice': choice.name};
}

class DoubleMove extends Move {
  const DoubleMove();
  @override
  String get type => 'double';
}

class NoDoubleMove extends Move {
  const NoDoubleMove();
  @override
  String get type => 'noDouble';
}

class RedoubleMove extends Move {
  const RedoubleMove();
  @override
  String get type => 'redouble';
}

class NoRedoubleMove extends Move {
  const NoRedoubleMove();
  @override
  String get type => 'noRedouble';
}

/// Plays a card. Playing the bidder's face-down 7th card is a forced reveal
/// (RULES.md §7.5).
class PlayCardMove extends Move {
  const PlayCardMove(this.card);
  final Card card;
  @override
  String get type => 'playCard';
  @override
  Object? get _payload => card;
  @override
  Map<String, Object?> toJson() => {'type': type, 'card': card.code};
}

/// Optional reveal (RULES.md §7.3–§7.4). Does not end the caller's turn.
class CallRevealMove extends Move {
  const CallRevealMove();
  @override
  String get type => 'callReveal';
}

/// Marriage claim (RULES.md §8). Does not end the player's turn.
class ClaimPairMove extends Move {
  const ClaimPairMove();
  @override
  String get type => 'claimPair';
}

/// A move submitted by a seat, with a unique [actionId] (to recognise
/// retries) and the [expectedVersion] of the state it was made against.
class GameAction {
  const GameAction({
    required this.seat,
    required this.move,
    required this.actionId,
    required this.expectedVersion,
  });

  final int seat;
  final Move move;
  final String actionId;
  final int expectedVersion;

  Map<String, Object?> toJson() => {
        'seat': seat,
        'move': move.toJson(),
        'actionId': actionId,
        'expectedVersion': expectedVersion,
      };

  factory GameAction.fromJson(Map<String, Object?> j) => GameAction(
        seat: j['seat'] as int,
        move: Move.fromJson((j['move'] as Map).cast<String, Object?>()),
        actionId: j['actionId'] as String,
        expectedVersion: j['expectedVersion'] as int,
      );

  @override
  String toString() => 'GameAction(seat $seat, $move, v$expectedVersion)';
}
