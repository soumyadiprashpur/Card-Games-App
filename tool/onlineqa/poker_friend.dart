// Headless poker "friend" for end-to-end online tests against a running
// server (the poker counterpart of friend.dart, which plays 29).
//
// Run from the repo root with the server package's package config:
//   C:\src\flutter\bin\dart --packages=server/.dart_tool/package_config.json \
//     tool/onlineqa/poker_friend.dart --uid p1 --name Asha --code ABCD12
//
// Connection / room:
//   --url ws://127.0.0.1:8080/ws   server
//   --uid <id>                     dev uid (token dev:<uid>)
//   --name <name>                  display name
//   --code <code>                  room code to join (omit to resume an open
//                                  room, or with --create)
//   --seat <n>                     preferred seat when joining / creating
//   --create                       create a poker room and host it
//   --seats <2-10>                 with --create: seat count (default 6)
//   --resize <2-10>                with --create: send setSeats once in the
//                                  lobby (after the room exists)
//   --bots easy|hard               with --create: send setBots (the bots that
//                                  fill empty seats at start; default hard)
//   --min-humans <n>               with --create: start only once n humans
//                                  sit and every other human is ready
//                                  (default 1)
//   --start-after <s>              with --create: wait this long in the
//                                  lobby before starting (default 2)
//   --bot-for-absent               with --create: start{botForAbsent:true}
//   --no-start                     with --create: never send start
//   --no-ready                     never send ready (lobby tests)
//
// Play:
//   --brain easy|hard|random|calling   the poker_engine bot used to choose
//                                  moves from this seat's own view
//                                  (default easy)
//   --iterations <n>               HardPokerBot Monte Carlo samples
//                                  (default 300)
//   --delay <ms>                   think time before each move (default 800)
//   --ack-delay <ms>               wait before handAck (default 0)
//   --no-ack                       never send handAck (pause runs out)
//   --seed <n>                     bot random seed (default: random)
//
// Misbehaviour:
//   --idle                         never act (every turn times out: check /
//                                  fold, then away + bot after two)
//   --idle-hands <a-b>             idle only in hands a..b (e.g. 3-5); after
//                                  that it sends reclaimSeat if it is away
//   --no-reclaim                   never send reclaimSeat
//   --drop-at-hand <n[,m..]>       close the socket when hand n starts and
//                                  reconnect with hello{roomId} after
//                                  --drop-for seconds (default 3; > 60 lets
//                                  the server hand the seat to a bot)
//   --crash-at-hand <n>            exit(3) at once when hand n starts (no
//                                  close frame; rerun with the same --uid to
//                                  rejoin)
//   --leave-at-hand <n>            send leave when hand n starts, then exit
//   --leave-after <s>              send leave s seconds after joining, exit
//
// Match end:
//   --matches <n>                  matches to play before exiting (default 1)
//   --rematch yes|no|leave         after a match that is not the last:
//                                  yes = vote ready (host starts again),
//                                  no = stay in the lobby without voting,
//                                  leave = send leave and exit (default yes)
//   --linger <s>                   stay connected this long after the last
//                                  match before closing (default 2)
//   --verbose                      log every pokerState
//
// Privacy: every frame is checked. Card codes may appear only in
// view.myHoleCards (at most 2), view.board, and the board / shown cards of
// finished hands; no deck / seed / hands keys; `legal` only on this seat's
// turn. A violation is logged as PRIVACY VIOLATION and the exit code is 2.
//
// Exit codes: 0 done (matches played, left, kicked or room closed),
// 1 gave up (90 min) or could not join / create, 2 privacy violation,
// 3 --crash-at-hand.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:web_socket_channel/io.dart';

// ---- options --------------------------------------------------------------
late String url, uid, name;
String? code;
int? seatPref;
bool create = false, noStart = false, ready = true, botForAbsent = false;
int createSeats = 6;
int? resizeTo;
BotDifficulty bots = BotDifficulty.hard;
int minHumans = 1;
int startAfterS = 2;
String brainName = 'easy';
int iterations = 300;
int delayMs = 800;
int ackDelayMs = 0;
bool sendAcks = true;
bool idle = false;
int? idleFrom, idleTo;
bool reclaim = true;
final dropAt = <int>{};
int dropForS = 3;
int? crashAt, leaveAtHand, leaveAfterS;
int matches = 1;
String rematch = 'yes';
int lingerS = 2;
bool verbose = false;
late int seed;
late PokerBot brain;

// ---- session state --------------------------------------------------------
String? roomId;
IOWebSocketChannel? ch;
bool joined = false;
bool done = false;
bool leaving = false;
bool failed = false; // could not get into a room
int privacyViolations = 0;
RoomInfo? room;
PokerStateMsg? last;
int lastActed = -1;
int scheduledVer = -1;
int actionNo = 0;
final tag = Random().nextInt(1 << 30).toRadixString(36);
final acked = <String>{};
final dropped = <String>{};
final loggedResults = <String>{};
final playedMatches = <int>{}; // matchNos seen in progress
final endedMatches = <int>{}; // matchNos seen ending
int startedFor = -1; // matchNo for which start was sent
int votedFor = -1; // matchNo for which ready was sent (this connection)
bool resized = false, botsSet = false;
bool leaveScheduled = false;
int reclaimSentHand = -1;
int seenHand = -1, seenMatch = -1;
int seenHistory = 0;
int seenBoard = 0;
String lastControl = '';
Duration reconnectDelay = const Duration(seconds: 1);

void log(String s) => stdout.writeln(
  '${DateTime.now().toIso8601String().substring(11, 23)} [$name] $s',
);

void send(ClientMsg m) {
  try {
    ch?.sink.add(jsonEncode(m.toJson()));
  } catch (_) {}
}

Never usage(String msg) {
  stderr.writeln('poker_friend: $msg (see the header of poker_friend.dart)');
  exit(64);
}

Future<void> main(List<String> args) async {
  final a = <String, String>{};
  const flags = {
    'create', 'no-start', 'no-ready', 'bot-for-absent', 'no-ack', 'idle', //
    'no-reclaim', 'verbose', 'privacy-selftest',
  };
  for (var i = 0; i < args.length; i++) {
    final k = args[i];
    if (!k.startsWith('--')) usage('unexpected argument $k');
    final key = k.substring(2);
    if (flags.contains(key)) {
      a[key] = 'true';
    } else if (i + 1 < args.length) {
      a[key] = args[++i];
    } else {
      usage('missing value for $k');
    }
  }
  int? optInt(String k) {
    final v = a[k];
    if (v == null) return null;
    return int.tryParse(v) ?? usage('bad --$k $v');
  }

  url = a['url'] ?? 'ws://127.0.0.1:8080/ws';
  uid = a['uid'] ?? 'pfriend1';
  name = a['name'] ?? 'Friend';
  code = a['code'];
  seatPref = optInt('seat');
  create = a['create'] != null;
  noStart = a['no-start'] != null;
  ready = a['no-ready'] == null;
  botForAbsent = a['bot-for-absent'] != null;
  createSeats = optInt('seats') ?? 6;
  resizeTo = optInt('resize');
  bots = switch (a['bots'] ?? 'hard') {
    'easy' => BotDifficulty.easy,
    'hard' => BotDifficulty.hard,
    final v => usage('bad --bots $v'),
  };
  minHumans = optInt('min-humans') ?? 1;
  startAfterS = optInt('start-after') ?? 2;
  brainName = a['brain'] ?? 'easy';
  iterations = optInt('iterations') ?? 300;
  brain = switch (brainName) {
    'easy' => const EasyPokerBot(),
    'hard' => HardPokerBot(iterations: iterations),
    'random' => const RandomPokerBot(),
    'calling' => const CallingStationPokerBot(),
    final v => usage('bad --brain $v'),
  };
  delayMs = optInt('delay') ?? 800;
  ackDelayMs = optInt('ack-delay') ?? 0;
  sendAcks = a['no-ack'] == null;
  idle = a['idle'] != null;
  final ih = a['idle-hands'];
  if (ih != null) {
    final m =
        RegExp(r'^(\d+)-(\d+)$').firstMatch(ih) ??
        usage('bad --idle-hands $ih');
    idleFrom = int.parse(m[1]!);
    idleTo = int.parse(m[2]!);
  }
  reclaim = a['no-reclaim'] == null;
  for (final p in (a['drop-at-hand'] ?? '').split(',')) {
    if (p.trim().isEmpty) continue;
    dropAt.add(int.tryParse(p.trim()) ?? usage('bad --drop-at-hand $p'));
  }
  dropForS = optInt('drop-for') ?? 3;
  crashAt = optInt('crash-at-hand');
  leaveAtHand = optInt('leave-at-hand');
  leaveAfterS = optInt('leave-after');
  matches = optInt('matches') ?? 1;
  rematch = a['rematch'] ?? 'yes';
  if (!const {'yes', 'no', 'leave'}.contains(rematch)) {
    usage('bad --rematch $rematch');
  }
  lingerS = optInt('linger') ?? 2;
  verbose = a['verbose'] != null;
  seed = optInt('seed') ?? Random().nextInt(1 << 30);
  if (a['privacy-selftest'] != null) privacySelfTest();
  log(
    'poker friend uid=$uid brain=$brainName seed=$seed'
    '${create ? ' create seats=$createSeats bots=${bots.name}' : ''}'
    '${code != null ? ' code=$code' : ''}',
  );

  final dl = DateTime.now().add(const Duration(minutes: 90));
  while (!done && DateTime.now().isBefore(dl)) {
    try {
      await runOnce();
    } catch (e) {
      log('connect failed: $e');
    }
    if (!done) {
      await Future<void>.delayed(reconnectDelay);
      reconnectDelay = const Duration(seconds: 1);
    }
  }
  if (privacyViolations > 0) {
    log('FAILED: $privacyViolations privacy violation(s)');
    exit(2);
  }
  log(failed ? 'FAILED: no room' : (done ? 'DONE' : 'gave up'));
  exit(done && !failed ? 0 : 1);
}

Future<void> runOnce() async {
  final c = IOWebSocketChannel.connect(Uri.parse(url));
  await c.ready;
  ch = c;
  log('connected (roomId=$roomId)');
  send(
    Hello(
      rid: 'h',
      protocol: 1,
      token: 'dev:$uid',
      appVersion: '1.0.0',
      name: name,
      roomId: roomId,
      games: const ['29', 'poker'],
    ),
  );
  final closed = Completer<void>();
  final hb = Timer.periodic(const Duration(seconds: 10), (_) {
    if (identical(ch, c)) send(Ping(ts: DateTime.now().millisecondsSinceEpoch));
  });
  c.stream.listen(
    (data) {
      final Map<String, Object?> j;
      try {
        j = (jsonDecode(data as String) as Map).cast<String, Object?>();
      } catch (e) {
        log('bad frame $e');
        return;
      }
      checkPrivacy(j);
      ServerMsg? m;
      try {
        m = ServerMsg.fromJson(j);
      } catch (e) {
        log('parse error $e on $data');
        return;
      }
      if (m != null && identical(ch, c)) onMsg(c, m);
    },
    onDone: () {
      log('socket closed (${c.closeCode} ${c.closeReason})');
      if (!closed.isCompleted) closed.complete();
    },
    onError: (Object e) {
      if (!closed.isCompleted) closed.complete();
    },
  );
  await closed.future;
  hb.cancel();
  if (identical(ch, c)) ch = null;
}

/// Closes the current socket; the main loop reconnects after [after].
void dropSocket(Duration after, String why) {
  log('DROP ($why): reconnect in ${after.inSeconds}s');
  reconnectDelay = after;
  final c = ch;
  ch = null;
  c?.sink.close();
}

void finish(String why, {Duration linger = Duration.zero}) {
  if (done) return;
  done = true;
  log('finishing: $why');
  Future<void>.delayed(linger, () => ch?.sink.close());
}

void leaveRoom(String why) {
  if (leaving) return;
  leaving = true;
  log('leaving room ($why)');
  send(const Leave(rid: 'l'));
  Future<void>.delayed(const Duration(seconds: 1), () => finish('left'));
}

int get myMatch => room?.matchNo ?? 0;
bool get roomPlaying => room?.status == 'playing';

void onMsg(IOWebSocketChannel c, ServerMsg m) {
  switch (m) {
    case Welcome():
      log('welcome uid=${m.uid} name=${m.name} openRoom=${m.roomId}');
      votedFor = -1;
      if (roomId == null && m.roomId != null) {
        roomId = m.roomId; // resume: reconnect with hello{roomId}
        c.sink.close();
      } else if (roomId == null && create && !joined) {
        send(
          CreateRoom(
            rid: 'c',
            botDifficulty: bots,
            game: GameKind.poker,
            seats: createSeats,
            seat: seatPref,
          ),
        );
      } else if (roomId == null && code != null && !joined) {
        send(JoinRoom(rid: 'j', code: code!, seat: seatPref));
      } else if (roomId == null && !joined) {
        log('nothing to do: give --code or --create');
        failed = true;
        finish('no room');
      }
    case RoomMsg():
      onRoom(m.info);
    case PokerStateMsg():
      onState(m);
    case StateMsg():
      log('got a 29 state in what should be a poker room');
    case ActionResult():
      if (!m.accepted) {
        log('action rejected ${m.code?.wire} dup=${m.duplicate}');
        lastActed = -1;
        scheduledVer = -1;
        final s = last;
        if (s != null) maybeAct(s);
      }
    case HostChanged():
      log('hostChanged -> ${m.name} (${m.reason})');
    case ErrorMsg():
      log('error ${m.code.wire}: ${m.message} roomId=${m.roomId}');
      if (m.code.wire == 'rate_limited') {
        // The dropped frame may have been our move: retry in a second.
        Future<void>.delayed(const Duration(seconds: 1), () {
          final s = last;
          if (s == null || s.stateVersion != lastActed) return;
          lastActed = -1;
          scheduledVer = -1;
          maybeAct(s);
        });
      } else if (m.code.wire == 'already_in_room' && m.roomId != null) {
        roomId = m.roomId;
        c.sink.close();
      } else if (!joined &&
          const {
            'room_not_found',
            'room_full',
            'room_in_progress',
            'upgrade_required',
          }.contains(m.code.wire)) {
        failed = true;
        finish('cannot join');
      }
    case ServerRestarting():
      log('serverRestarting retry=${m.retryAfterMs}');
    case RoomClosed():
      log('roomClosed ${m.reason}');
      finish('room closed');
      c.sink.close();
    case Kicked():
      log('kicked');
      finish('kicked');
      c.sink.close();
    case Left():
      log('left');
    default:
      break;
  }
}

void onRoom(RoomInfo i) {
  final wasPlaying = roomPlaying;
  room = i;
  roomId = i.roomId;
  joined = true;
  if (i.game != 'poker') {
    log('WARNING: room game is ${i.game}, not poker');
  }
  final seats = i.seats
      .map(
        (s) =>
            '${s.seat}:${s.kind}${s.name == null ? '' : '(${s.name})'}'
            '${s.ready ? '+R' : ''}${s.connected ? '' : '-off'}'
            '${s.control == 'bot' && s.kind == 'human' ? '-BOT' : ''}'
            '${s.away ? '-away' : ''}${(s.wins ?? 0) > 0 ? ' w${s.wins}' : ''}',
      )
      .join(' ');
  log(
    'room ${i.code} game=${i.game} status=${i.status} match=${i.matchNo} '
    'seats=${i.seatCount} you=${i.youSeat} '
    'host=${i.hostPlayerId == i.youPlayerId ? 'me' : i.hostPlayerId} $seats',
  );
  if (wasPlaying && i.status == 'lobby') log('back in the lobby');

  if (leaveAfterS != null && !leaveScheduled) {
    leaveScheduled = true;
    Future<void>.delayed(
      Duration(seconds: leaveAfterS!),
      () => leaveRoom('--leave-after'),
    );
  }
  if (leaving || done) return;
  final me = i.youSeat == null ? null : i.seats[i.youSeat!];
  final host = i.hostPlayerId != null && i.hostPlayerId == i.youPlayerId;

  if (i.status == 'lobby') {
    // Post-match lobby: decide about the rematch.
    final afterMatch = i.matchNo > 0 && endedMatches.contains(i.matchNo);
    if (afterMatch && endedMatches.length >= matches) return; // finishing
    if (afterMatch && rematch == 'leave') {
      leaveRoom('--rematch leave');
      return;
    }
    final mayVote = !afterMatch || rematch == 'yes';
    if (ready && mayVote && me != null && !me.ready && votedFor != i.matchNo) {
      votedFor = i.matchNo;
      log(afterMatch ? 'rematch vote: ready' : 'ready');
      send(const Ready(rid: 'r', ready: true));
    }
    if (host && create) {
      if (!botsSet) {
        botsSet = true;
        send(SetBots(rid: 'b', botDifficulty: bots));
      }
      if (resizeTo != null && !resized) {
        resized = true;
        log('setSeats $resizeTo');
        send(SetSeats(rid: 'z', seats: resizeTo!));
        return;
      }
      final humans = i.seats.where((s) => s.kind == 'human').toList();
      final othersReady = humans.every(
        (s) => s.seat == i.youSeat || s.ready || (botForAbsent && !s.connected),
      );
      if (!noStart &&
          mayVote &&
          startedFor != i.matchNo &&
          humans.length >= minHumans &&
          othersReady) {
        startedFor = i.matchNo;
        final forMatch = i.matchNo;
        log('starting in ${startAfterS}s');
        Future<void>.delayed(Duration(seconds: startAfterS), () {
          final r = room;
          if (r == null || r.status != 'lobby' || r.matchNo != forMatch) return;
          log('start (botForAbsent=$botForAbsent)');
          send(Start(rid: 's', botForAbsent: botForAbsent));
        });
      }
    }
  } else if (i.status == 'playing' && me != null) {
    maybeReclaim(me.control == 'bot' || me.away);
  }
}

bool idleNow(int hand) =>
    idle || (idleFrom != null && hand >= idleFrom! && hand <= idleTo!);

void maybeReclaim(bool botControlled) {
  final s = last;
  final hand = s?.view.handNumber ?? 0;
  if (!reclaim || !botControlled || idleNow(hand) || ch == null) return;
  if (reclaimSentHand == hand) return;
  reclaimSentHand = hand;
  log('reclaimSeat (hand $hand)');
  send(const ReclaimSeat(rid: 'rc'));
}

String cards(List<PokerCard> cs) => cs.map((c) => c.code).join(' ');

void onState(PokerStateMsg s) {
  final v = s.view;
  final prev = last;
  if (prev != null && s.stateVersion < prev.stateVersion) {
    lastActed = -1; // a new match: versions restart at 0
    scheduledVer = -1;
  }
  last = s;
  final match = myMatch;
  if (v.phase != PokerPhase.matchEnd) playedMatches.add(match);

  // Our own seat's control (bot takeover / away / back).
  final mine = s.seats.where((x) => x.seat == v.seat).firstOrNull;
  final control = mine == null
      ? ''
      : '${mine.control}${mine.away ? '+away' : ''}${mine.connected ? '' : '-off'}';
  if (control != lastControl) {
    if (lastControl.isNotEmpty)
      log('my seat control: $lastControl -> $control');
    lastControl = control;
  }

  // New hand.
  if (v.handNumber != seenHand || match != seenMatch) {
    seenHand = v.handNumber;
    seenMatch = match;
    seenHistory = 0;
    seenBoard = 0;
    if (v.phase != PokerPhase.matchEnd) {
      log(
        'hand ${v.handNumber} (match $match) button=${v.button} '
        'blinds ${v.smallBlind}/${v.bigBlind} me=seat ${v.seat} '
        'cards=[${cards(v.myHoleCards)}]${v.busted[v.seat] ? ' BUSTED' : ''} '
        'stacks=${v.stacks}',
      );
    }
    if (onHandStart(v.handNumber)) return;
  }
  // Others' actions this hand.
  if (v.history.length < seenHistory) seenHistory = 0;
  for (final h in v.history.skip(seenHistory)) {
    if (h.kind == PokerActionKind.smallBlind ||
        h.kind == PokerActionKind.bigBlind) {
      continue;
    }
    log(
      '  seat ${h.seat}${h.seat == v.seat ? '(me)' : ''} ${h.kind.name}'
      '${h.amountTo > 0 && h.kind != PokerActionKind.fold && h.kind != PokerActionKind.check ? ' to ${h.amountTo}' : ''}'
      '${h.allIn ? ' ALL-IN' : ''} [${h.street.name}]',
    );
  }
  seenHistory = v.history.length;
  if (v.board.length > seenBoard) {
    log('  board ${cards(v.board)}');
    seenBoard = v.board.length;
  }
  for (final r in v.recentHandResults) {
    if (!loggedResults.add('$match:${r.handNumber}')) continue; // resends
    final pots = r.pots
        .map(
          (p) =>
              '${p.amount}->${p.winners}'
              '${p.handDescription == null ? '' : ' (${p.handDescription})'}',
        )
        .join(', ');
    final shown = r.shown
        .map((h) => 'seat ${h.seat}: ${cards(h.cards)}')
        .join('; ');
    log(
      'handResult ${r.handNumber}${r.endedByFold ? ' by fold' : ''} '
      'board=[${cards(r.board)}] pots: $pots'
      '${shown.isEmpty ? '' : ' shown: $shown'} stacks=${r.stacksAfter}'
      '${r.bustedSeats.isEmpty ? '' : ' busted=${r.bustedSeats}'}',
    );
  }
  if (verbose) {
    log(
      'pokerState v=${s.stateVersion} phase=${v.phase.name} turn=${s.turnSeat} '
      'legal=${s.legal.isEmpty ? '-' : s.legal.moves.length} '
      'pause=${s.pauseUntil != null} ack=${s.handAck?.toJson()} '
      'seats=${s.seats.map((x) => '${x.seat}:${x.control}${x.connected ? '' : '-off'}${x.away ? '-away' : ''}').join(',')}',
    );
  }

  // Hand ack while the result pause runs.
  final ha = s.handAck;
  if (sendAcks &&
      ha != null &&
      ha.needed.contains(v.seat) &&
      !ha.acked.contains(v.seat) &&
      acked.add('$match:${ha.hand}')) {
    Future<void>.delayed(Duration(milliseconds: ackDelayMs), () {
      log('handAck ${ha.hand}');
      send(HandAck(handNumber: ha.hand));
    });
  }

  // Match end.
  if (v.phase == PokerPhase.matchEnd) {
    if (playedMatches.contains(match) && endedMatches.add(match)) {
      log(
        'matchEnded winner=seat ${v.winner}'
        '${v.winner == v.seat ? ' (me)' : ''} bustOrder=${v.bustOrder} '
        '(${endedMatches.length}/$matches)',
      );
      if (endedMatches.length >= matches) {
        finish('played $matches match(es)', linger: Duration(seconds: lingerS));
      }
    }
    return;
  }

  if (mine != null) maybeReclaim(mine.control == 'bot' || mine.away);
  maybeAct(s);
}

/// Scripted misbehaviour at the start of a hand. True when it took over.
bool onHandStart(int hand) {
  final key = '$myMatch:$hand';
  if (crashAt == hand && !dropped.contains(key)) {
    log('CRASH at hand $hand (exit 3, no close frame)');
    exit(3);
  }
  if (leaveAtHand == hand) {
    leaveRoom('--leave-at-hand $hand');
    return true;
  }
  if (dropAt.contains(hand) && dropped.add(key)) {
    dropSocket(Duration(seconds: dropForS), 'hand $hand');
    return true;
  }
  return false;
}

void maybeAct(PokerStateMsg s) {
  if (done || leaving || ch == null) return;
  final l = s.legal;
  if (l.isEmpty || s.stateVersion <= lastActed) return;
  if (s.stateVersion == scheduledVer) return;
  final v = s.view;
  if (idleNow(v.handNumber)) {
    if (scheduledVer != s.stateVersion) {
      scheduledVer = s.stateVersion;
      final left = s.turnDeadline == null
          ? '?'
          : '${((s.turnDeadline! - s.serverNow) / 1000).toStringAsFixed(0)}s';
      log('my turn v=${s.stateVersion}: IDLE (deadline in $left)');
    }
    return;
  }
  scheduledVer = s.stateVersion;
  lastActed = s.stateVersion;
  final ver = s.stateVersion;
  PokerMove move;
  try {
    move = brain.choose(v, l, PokerRng.derive([seed, myMatch, ver, v.seat]));
  } catch (e) {
    log('brain failed ($e): check/fold');
    move = l.canCheck ? const CheckMove() : const FoldMove();
  }
  final id = '$uid-$tag-${(actionNo++).toString().padLeft(6, '0')}'.replaceAll(
    RegExp(r'[^A-Za-z0-9-]'),
    '-',
  );
  Future<void>.delayed(Duration(milliseconds: delayMs), () {
    if (lastActed != ver || last?.stateVersion != ver) return;
    log(
      'move v=$ver ${jsonEncode(move.toJson())} '
      '(toCall ${l.callAmount}, pot ${v.potTotal})',
    );
    send(
      PokerActionMsg(
        rid: 'a$actionNo',
        actionId: id,
        expectedVersion: ver,
        move: move,
      ),
    );
  });
}

// ---- privacy checks ---------------------------------------------------------

/// `--privacy-selftest`: feeds the checker a clean frame and frames with
/// planted leaks; exits 0 when it flags exactly the leaks.
Never privacySelfTest() {
  Map<String, Object?> frame({
    List<String> hole = const ['AS', 'KD'],
    Object? extraView,
    int turnSeat = 1,
  }) => {
    't': 'pokerState',
    'roomId': 'r',
    'stateVersion': 5,
    'view': {
      'seat': 0,
      'handNumber': 2,
      'phase': 'flop',
      'busted': [false, false, false],
      'myHoleCards': hole,
      'board': ['2C', '7H', 'TD'],
      'recentHandResults': [
        {
          'handNumber': 1,
          'board': ['3C', '4C', '5C', '6C', '8D'],
          'shown': [
            {
              'seat': 1,
              'cards': ['QS', 'QH'],
              'rank': 1,
            },
          ],
        },
      ],
      if (extraView != null) 'extra': extraView,
    },
    'legal': {'canFold': true, 'callAmount': 20},
    'turnSeat': turnSeat,
    'seats': const [],
  };
  final cases = <String, Map<String, Object?>>{
    'clean': frame(turnSeat: 0),
    'other hole cards': frame(
      turnSeat: 0,
      extraView: {
        'others': ['9S', '9D'],
      },
    ),
    'deck key': frame(turnSeat: 0, extraView: {'deck': const []}),
    'three hole cards': frame(turnSeat: 0, hole: ['AS', 'KD', '2S']),
    'legal off turn': frame(),
  };
  var ok = true;
  cases.forEach((label, f) {
    final before = privacyViolations;
    checkPrivacy(f);
    final flagged = privacyViolations > before;
    final want = label != 'clean';
    log(
      'selftest $label: ${flagged ? 'flagged' : 'clean'}'
      '${flagged == want ? '' : '  <-- WRONG'}',
    );
    ok &= flagged == want;
  });
  log(ok ? 'privacy selftest OK' : 'privacy selftest FAILED');
  exit(ok ? 0 : 1);
}

final cardRe = RegExp(r'^(?:10|[2-9TJQKA])[SHDC]$');
const forbiddenKeys = {
  'hands', 'deck', 'seed', 'matchSeed', 'faceDown', 'token', 'holeCards', //
  'stub',
};
const textKeys = {
  'name', 'previousName', 'message', 'playerId', 'previousPlayerId', 'uid', //
  'roomId', 'code', 'rid', 're', 'handDescription', 'actionId',
};

void violation(String what) {
  privacyViolations++;
  log('PRIVACY VIOLATION: $what');
}

/// Finds card codes and forbidden keys under [v], skipping [allowed] paths.
void scan(Object? v, String path, bool Function(String path) allowed) {
  if (allowed(path)) return;
  if (v is Map) {
    for (final e in v.entries) {
      final k = '${e.key}';
      if (forbiddenKeys.contains(k)) violation('key "$k" at $path');
      if (textKeys.contains(k)) continue;
      scan(e.value, '$path.$k', allowed);
    }
  } else if (v is List) {
    for (var i = 0; i < v.length; i++) {
      scan(v[i], '$path[]', allowed);
    }
  } else if (v is String && cardRe.hasMatch(v)) {
    violation('card $v at $path');
  }
}

const allowedCardPaths = {
  '.view.myHoleCards',
  '.view.board',
  '.view.lastHandResult.board',
  '.view.lastHandResult.shown[].cards',
  '.view.recentHandResults[].board',
  '.view.recentHandResults[].shown[].cards',
};

void checkPrivacy(Map<String, Object?> j) {
  final t = j['t'];
  scan(j, '', (p) => t == 'pokerState' && allowedCardPaths.contains(p));
  if (t != 'pokerState') return;
  final view = (j['view'] as Map?)?.cast<String, Object?>();
  if (view == null) {
    violation('pokerState without view');
    return;
  }
  final seat = view['seat'] as int?;
  final mySeat = room?.youSeat;
  if (mySeat != null && seat != mySeat) {
    violation('view for seat $seat, but I sit in seat $mySeat');
  }
  final hole = (view['myHoleCards'] as List?) ?? const [];
  if (hole.length > 2) violation('${hole.length} hole cards');
  final hand = view['handNumber'] as int? ?? 0;
  final phase = view['phase'] as String?;
  final over = const {'showdown', 'handEnd', 'matchEnd'}.contains(phase);
  final busted = (view['busted'] as List?)?.cast<bool>();
  // A seat that busts in the final hand still holds that hand's (own) cards
  // at handEnd / matchEnd; a seat busted earlier is never dealt in.
  if (seat != null &&
      busted != null &&
      busted[seat] &&
      hole.isNotEmpty &&
      !over) {
    violation('hole cards while busted');
  }
  final board = ((view['board'] as List?) ?? const []).toSet();
  if (hole.any(board.contains)) violation('a hole card is also on the board');
  for (final r in (view['recentHandResults'] as List?) ?? const []) {
    final rh = (r as Map)['handNumber'] as int;
    if (rh > hand || (rh == hand && !over)) {
      violation('shown cards of hand $rh while hand $hand ($phase) runs');
    }
  }
  final legal = (j['legal'] as Map?)?.cast<String, Object?>();
  final legalEmpty =
      legal == null ||
      (legal['canFold'] != true &&
          legal['canCheck'] != true &&
          (legal['callAmount'] as int? ?? 0) == 0 &&
          legal['raise'] == null &&
          legal['canAllIn'] != true);
  if (!legalEmpty && j['turnSeat'] != seat) {
    violation('legal moves while turnSeat=${j['turnSeat']}');
  }
}
