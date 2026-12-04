/// Public events carried in `state.events` (server.md §4.6). Built only by
/// the whitelist in `room/events.dart`; this file is just the wire type.
library;

/// Event kinds. Match events come from `publicEvents`; seat events
/// (`seatBot`, `seatReclaimed`, ...) are emitted by the room (S3).
abstract final class EventKind {
  static const bid = 'bid';
  static const pass = 'pass';
  static const trumpChosen = 'trumpChosen';
  static const double_ = 'double';
  static const noDouble = 'noDouble';
  static const redouble = 'redouble';
  static const noRedouble = 'noRedouble';
  static const cardPlayed = 'cardPlayed';
  static const trickWon = 'trickWon';
  static const trumpRevealed = 'trumpRevealed';
  static const pairClaimed = 'pairClaimed';
  static const handEnded = 'handEnded';
  static const matchEnded = 'matchEnded';
  static const seatBot = 'seatBot';
  static const seatReclaimed = 'seatReclaimed';
  static const playerLeft = 'playerLeft';
  static const hostChanged = 'hostChanged';
  static const disconnected = 'disconnected';
  static const reconnected = 'reconnected';
}

class PublicEvent {
  const PublicEvent(this.v, this.kind, [this.fields = const {}]);

  /// The state version this event produced.
  final int v;
  final String kind;

  /// Kind-specific fields (JSON values only).
  final Map<String, Object?> fields;

  Map<String, Object?> toJson() => {'v': v, 'kind': kind, ...fields};

  factory PublicEvent.fromJson(Map<String, Object?> j) => PublicEvent(
        j['v'] as int,
        j['kind'] as String,
        Map.of(j)
          ..remove('v')
          ..remove('kind'),
      );

  @override
  String toString() => 'PublicEvent(${toJson()})';
}
