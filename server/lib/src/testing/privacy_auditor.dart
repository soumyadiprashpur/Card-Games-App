/// Inspects outbound messages for hidden-information leaks (server.md §8.1,
/// §9.2). Hook it into every `RecordingOutbox.onSend`; it must be called at
/// send time, when the actor's room still holds the state the message was
/// built from (the actor fans out synchronously right after each commit).
library;

import 'dart:convert';

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart';

import '../protocol/events.dart';
import '../protocol/server_messages.dart';
import '../room/room_actor.dart';
import '../room/room_model.dart';

class PrivacyAuditor {
  final List<String> violations = [];
  int messagesChecked = 0;
  int statesChecked = 0;

  /// States checked while some other seat held a hidden 7th card, or while
  /// trump was hidden from the recipient (shows the scan covered them).
  int hiddenSeventhChecks = 0;
  int hiddenTrumpChecks = 0;

  /// Poker: `pokerState` messages checked, and checks made while another
  /// seat held hole cards the recipient must not see.
  int pokerStatesChecked = 0;
  int hiddenHoleCardChecks = 0;

  static const _forbiddenKeys = {
    'hands',
    'deck',
    'matchSeed',
    'faceDown',
    'token',
    'hostUid',
    'bannedUids',
    'dedupe',
    'nextEntrant',
    'holeCards',
  };

  static final RegExp _pokerCard = RegExp(r'^[2-9TJQKA][SHDC]$');

  static Set<String> _pokerCardsIn(Object? v) {
    final out = <String>{};
    _walk(v, (_, x) {
      if (x is String && _pokerCard.hasMatch(x)) out.add(x);
    });
    return out;
  }

  void _fail(String m) {
    if (violations.length < 50) violations.add(m);
  }

  static bool _isCard(String s) {
    if (s.length < 2 || s.length > 3) return false;
    try {
      Card.parse(s);
      return true;
    } on FormatException {
      return false;
    }
  }

  static void _walk(Object? v, void Function(String? key, Object? value) f,
      [String? key]) {
    f(key, v);
    if (v is Map) {
      v.forEach((k, x) => _walk(x, f, k as String));
    } else if (v is List) {
      for (final x in v) {
        _walk(x, f, key);
      }
    }
  }

  static Set<String> _cardsIn(Object? v) {
    final out = <String>{};
    _walk(v, (_, x) {
      if (x is String && _isCard(x)) out.add(x);
    });
    return out;
  }

  /// Checks one message sent to [recipientUid] by [actor].
  void check(RoomActor actor, String recipientUid, ServerMsg msg,
      Map<String, Object?> wire) {
    messagesChecked++;
    final room = actor.room;
    final otherUids = {
      for (final s in room.seats)
        if (s.uid != null && s.uid != recipientUid) s.uid!
    };
    _walk(wire, (k, v) {
      if (k != null && _forbiddenKeys.contains(k)) {
        _fail('${msg.t} to $recipientUid has forbidden key "$k"');
      }
      if (k == 'uid' && msg is! Welcome) {
        _fail('${msg.t} to $recipientUid carries a uid');
      }
      if (v is String && otherUids.contains(v)) {
        _fail('${msg.t} to $recipientUid contains another player\'s uid');
      }
    });
    if (actor is PokerRoomActor) {
      if (msg is StateMsg) {
        _fail('29 state sent to $recipientUid in a poker room');
      } else if (msg is PokerStateMsg) {
        _checkPokerState(actor, room, recipientUid, msg, wire);
      } else if (msg is! Welcome) {
        final cards = {..._cardsIn(wire), ..._pokerCardsIn(wire)};
        if (cards.isNotEmpty) {
          _fail('${msg.t} to $recipientUid has cards $cards');
        }
      }
      return;
    }
    if (msg is PokerStateMsg) {
      _fail('pokerState sent to $recipientUid in a 29 room');
    } else if (msg is StateMsg) {
      _checkState(actor, room, recipientUid, msg, wire);
    } else if (msg is! Welcome) {
      final cards = _cardsIn(wire);
      if (cards.isNotEmpty) _fail('${msg.t} to $recipientUid has cards $cards');
    }
  }

  /// A `pokerState`: exactly the recipient's own `PokerSeatView`; no card
  /// but its own hole cards, the board and cards shown in hand results;
  /// legal actions only on its own turn while human-controlled.
  void _checkPokerState(PokerRoomActor actor, Room room, String uid,
      PokerStateMsg msg, Map<String, Object?> wire) {
    pokerStatesChecked++;
    statesChecked++;
    final seat = room.seatOf(uid);
    final s = room.poker?.state;
    if (seat == null || s == null) {
      _fail('pokerState sent to $uid who has no seat/match');
      return;
    }
    final view = (wire['view'] as Map).cast<String, Object?>();
    if (view['seat'] != seat) {
      _fail('pokerState to seat $seat has view of ${view['seat']}');
    }
    if (msg.stateVersion != s.stateVersion) {
      _fail('pokerState version ${msg.stateVersion} != ${s.stateVersion}');
    }
    final expected = PokerEngine.viewFor(s, seat).toJson();
    if (!_deepEq(jsonRoundTrip(view), jsonRoundTrip(expected))) {
      _fail('poker view for seat $seat differs from viewFor');
    }
    final results = [
      if (s.lastHandResult != null) s.lastHandResult!,
      ...s.recentHandResults,
    ];
    final allowed = <String>{
      for (final c in s.holeCards[seat]) c.code,
      for (final c in s.board) c.code,
      for (final r in results) ...[
        for (final c in r.board) c.code,
        for (final h in r.shown)
          for (final c in h.cards) c.code,
      ],
    };
    final leaked = _pokerCardsIn(wire).difference(allowed);
    if (leaked.isNotEmpty) _fail('pokerState to seat $seat leaks $leaked');
    // Folded hands are never shown: not in a hand won by a fold, and not
    // for a seat that had folded before (or with) the hand-ending action.
    final prev = actor.lastPrevPokerState;
    final act = actor.lastPokerAction;
    for (final r in results) {
      if (r.endedByFold && r.shown.isNotEmpty) {
        _fail('hand ${r.handNumber} ended by a fold but shows cards');
      }
      if (prev == null || r.handNumber != prev.handNumber) continue;
      for (final h in r.shown) {
        final foldedNow = act != null &&
            act.seat == h.seat &&
            act.move is FoldMove &&
            act.expectedVersion == prev.stateVersion;
        if (prev.folded[h.seat] || foldedNow) {
          _fail('hand ${r.handNumber} shows folded seat ${h.seat}');
        }
      }
    }
    for (var o = 0; o < s.config.seats; o++) {
      if (o == seat || s.holeCards[o].isEmpty) continue;
      if (s.holeCards[o].any((c) => !allowed.contains(c.code))) {
        hiddenHoleCardChecks++;
      }
    }
    final mine = room.seats[seat];
    final legalWire = (wire['legal'] as Map).cast<String, Object?>();
    final mayAct = room.status == RoomStatus.playing &&
        mine.control == SeatControl.human &&
        s.turn == seat;
    final legalExpected = mayAct
        ? PokerEngine.legalActions(s, seat).toJson()
        : PokerLegalActions.none.toJson();
    if (!_deepEq(jsonRoundTrip(legalWire), jsonRoundTrip(legalExpected))) {
      _fail('poker legal for seat $seat is wrong (mayAct: $mayAct)');
    }
  }

  static Object? jsonRoundTrip(Object? v) => _decode(_encode(v));
  static String _encode(Object? v) => const JsonEncoder().convert(v);
  static Object? _decode(String s) => const JsonDecoder().convert(s);

  /// Checks a message sent when the recipient is in no room (welcome,
  /// left, roomClosed, errors outside a room): it must carry no cards and
  /// no uid other than the recipient's own in `welcome`.
  void checkDetached(
      String recipientUid, ServerMsg msg, Map<String, Object?> wire) {
    messagesChecked++;
    if (msg is StateMsg) _fail('state sent to $recipientUid outside a room');
    _walk(wire, (k, v) {
      if (k != null && _forbiddenKeys.contains(k)) {
        _fail('${msg.t} to $recipientUid has forbidden key "$k"');
      }
      if (k == 'uid' && (msg is! Welcome || v != recipientUid)) {
        _fail('${msg.t} to $recipientUid carries a uid');
      }
    });
    if (msg is! Welcome && _cardsIn(wire).isNotEmpty) {
      _fail('${msg.t} to $recipientUid has cards');
    }
  }

  void _checkState(RoomActor actor, Room room, String uid, StateMsg msg,
      Map<String, Object?> wire) {
    statesChecked++;
    final seat = room.seatOf(uid);
    final s = room.match?.state;
    if (seat == null || s == null) {
      _fail('state sent to $uid who has no seat/match');
      return;
    }
    final view = (wire['view'] as Map).cast<String, Object?>();
    if (view['seat'] != seat) {
      _fail('state to seat $seat has view of ${view['seat']}');
    }
    if (msg.stateVersion != s.stateVersion) {
      _fail('state version ${msg.stateVersion} != room ${s.stateVersion}');
    }
    // The view must be exactly this seat's SeatView.
    final expected = Engine.viewFor(s, seat).toJson();
    if (!_deepEq(view, expected)) {
      _fail('view for seat $seat differs from viewFor');
    }

    final isBidder = s.bidder == seat;
    final played = <String>{
      for (final t in s.completedTricks)
        for (final p in t.cards) p.card.code,
      for (final p in s.currentTrick) p.card.code,
    };
    final allowed = <String>{
      for (final c in s.hands[seat]) c.code,
      if (isBidder && s.faceDown != null) s.faceDown!.code,
      ...played,
      if (s.revealedTrumpCard != null) s.revealedTrumpCard!.code,
    };
    final viewNoResult = Map.of(view)..remove('lastHandResult');
    final leaked = _cardsIn(viewNoResult).difference(allowed);
    if (leaked.isNotEmpty) _fail('view for seat $seat leaks cards $leaked');
    final hr = view['lastHandResult'];
    if (_cardsIn(hr).isNotEmpty) _fail('lastHandResult carries cards');

    final hidden = !isBidder && !s.trumpRevealed && s.bidder != null;
    if (hidden && s.trumpChoice != null) {
      hiddenTrumpChecks++;
      if (view['trumpChoice'] != null || view['trumpSuit'] != null) {
        _fail('trump visible to non-bidder seat $seat before reveal');
      }
      if (view['myFaceDownCard'] != null || view['hasFaceDownCard'] == true) {
        _fail('face-down info visible to non-bidder seat $seat');
      }
      final events = [for (final e in msg.events) e.toJson()..remove('result')];
      var found = false;
      _walk([viewNoResult, events], (_, v) {
        if (v == s.trumpChoice!.name) found = true;
      });
      if (found) _fail('trump choice name sent to non-bidder seat $seat');
    }
    if (!isBidder && s.faceDown != null) {
      hiddenSeventhChecks++;
      if (_cardsIn(wire).contains(s.faceDown!.code)) {
        _fail('hidden 7th card ${s.faceDown} sent to seat $seat');
      }
    }

    // Events: whitelisted shapes; cards only the ones just played/revealed.
    final a = actor.lastAction;
    final eventsJson = [for (final e in msg.events) e.toJson()];
    final handEnded = msg.events.any((e) => e.kind == EventKind.handEnded);
    final eventCards =
        _cardsIn([for (final e in eventsJson) Map.of(e)..remove('result')]);
    if (handEnded) {
      // Only the cards just played (one action, or a batched Skip trick).
      final justPlayed = <String>{
        for (final x in [...actor.lastBroadcastActions, if (a != null) a])
          if (x.move is PlayCardMove) (x.move as PlayCardMove).card.code
      };
      final bad = eventCards.difference(justPlayed);
      if (bad.isNotEmpty) _fail('hand-end events carry cards $bad');
    } else {
      final bad = eventCards.difference(allowed);
      if (bad.isNotEmpty) _fail('events leak cards $bad to seat $seat');
    }
    for (final e in msg.events) {
      if (e.kind == EventKind.trumpChosen &&
          (e.fields.keys.toSet().difference({'seat'}).isNotEmpty)) {
        _fail('trumpChosen carries ${e.fields.keys}');
      }
      // A batched (Skip) state carries the events of several versions,
      // never of a version after the state's own.
      if (e.v > msg.stateVersion) {
        _fail('event version ${e.v} > ${msg.stateVersion}');
      }
      if (msg.events.length == 1 && e.v != msg.stateVersion) {
        _fail('event version ${e.v} != ${msg.stateVersion}');
      }
    }

    // Legal moves only for the seat on turn, only from its own cards.
    if (msg.legal.isNotEmpty) {
      if (s.turn != seat) _fail('legal moves sent to seat $seat off turn');
      for (final m in msg.legal) {
        if (m is PlayCardMove && !allowed.contains(m.card.code)) {
          _fail('legal move with foreign card ${m.card}');
        }
      }
    }
  }

  static bool _deepEq(Object? a, Object? b) {
    if (a is Map && b is Map) {
      if (a.length != b.length) return false;
      for (final k in a.keys) {
        if (!b.containsKey(k) || !_deepEq(a[k], b[k])) return false;
      }
      return true;
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!_deepEq(a[i], b[i])) return false;
      }
      return true;
    }
    if (a is Map || b is Map || a is List || b is List) return false;
    return a == b;
  }
}
