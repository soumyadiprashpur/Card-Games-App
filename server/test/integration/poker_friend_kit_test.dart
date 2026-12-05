// Self-test for the online QA kit's headless poker friend
// (tool/onlineqa/poker_friend.dart): a real server on port 0 and three
// friend processes (one hosting with setSeats, one dropping its socket and
// reconnecting, one idling through two turn timeouts and reclaiming its
// seat) play two 3-seat poker matches (a rematch vote in between) to the
// end. Also runs the friend's privacy-checker self-test.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

import '../net/support.dart';

const ServerConfig kitConfig = ServerConfig(
  botDelay: Duration(milliseconds: 2),
  botJitter: Duration.zero,
  trickHold: Duration(milliseconds: 1),
  revealPause: Duration(milliseconds: 1),
  handPause: Duration(milliseconds: 50),
  pokerHandPause: Duration(milliseconds: 300),
  turnTimeout: Duration(milliseconds: 1500),
);

class Friend {
  Friend(this.label, this.process) {
    for (final s in [process.stdout, process.stderr]) {
      s.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        lines.add(l);
        if (verbose) stdout.writeln('[$label] $l');
        for (final w in _waiters.toList()) {
          if (w.$1.hasMatch(l)) {
            _waiters.remove(w);
            w.$2.complete(w.$1.firstMatch(l)!);
          }
        }
      });
    }
  }

  static bool verbose = Platform.environment['KIT_VERBOSE'] == '1';
  final String label;
  final Process process;
  final List<String> lines = [];
  final _waiters = <(RegExp, Completer<RegExpMatch>)>[];

  Future<RegExpMatch> waitFor(RegExp re) {
    for (final l in lines) {
      final m = re.firstMatch(l);
      if (m != null) return Future.value(m);
    }
    final c = Completer<RegExpMatch>();
    _waiters.add((re, c));
    return c.future;
  }

  bool saw(String s) => lines.any((l) => l.contains(s));
}

void main() {
  final serverDir = Directory.current.path;
  final script = '$serverDir/../tool/onlineqa/poker_friend.dart';
  final packages = '$serverDir/.dart_tool/package_config.json';

  test('3 headless poker friends play a match and a rematch to the end',
      () async {
    expect(File(script).existsSync(), isTrue, reason: script);
    final ts = await TestServer.start(
      config: kitConfig,
      limits: fastClientLimits,
      bots: InlineBotRunner(botFor: fastTestBot, pokerBotFor: fastTestPokerBot),
      seed: 29,
    );
    addTearDown(ts.stop);
    final friends = <Friend>[];
    addTearDown(() {
      for (final f in friends) {
        f.process.kill();
      }
    });

    Future<Friend> spawn(String label, List<String> args) async {
      final p = await Process.start(Platform.resolvedExecutable, [
        '--packages=$packages',
        script,
        '--url',
        ts.wsUri.toString(),
        '--delay',
        '0',
        '--linger',
        '0',
        '--matches',
        '2',
        ...args,
      ]);
      final f = Friend(label, p);
      friends.add(f);
      return f;
    }

    // Host: creates 4 seats, shrinks to 3 (setSeats), starts with 3 humans.
    final host = await spawn('host', [
      '--uid', 'kit-host', '--name', 'Hosta', '--create', '--seats', '4', //
      '--resize', '3', '--min-humans', '3', '--start-after', '0',
      '--brain', 'hard', '--iterations', '60', '--seed', '1',
    ]);
    final code = (await host
            .waitFor(RegExp(r'room (\S+) game=poker'))
            .timeout(const Duration(seconds: 60)))
        .group(1)!;
    // Dropper: closes its socket at hand 2 and reconnects after 1 s.
    final dropper = await spawn('drop', [
      '--uid', 'kit-drop', '--name', 'Dropa', '--code', code, //
      '--brain', 'easy', '--seed', '2', '--drop-at-hand', '2', '--drop-for',
      '1',
    ]);
    // Idler: lets its turns time out in hands 3-4 (check/fold, away + bot
    // after two), then reclaims its seat.
    final idler = await spawn('idle', [
      '--uid', 'kit-idle', '--name', 'Idla', '--code', code, //
      '--brain', 'calling', '--seed', '3', '--idle-hands', '3-4',
    ]);

    final codes =
        await Future.wait([for (final f in friends) f.process.exitCode])
            .timeout(const Duration(minutes: 8));
    expect(codes, [0, 0, 0],
        reason:
            [for (final f in friends) ...f.lines.reversed.take(30)].join('\n'));

    for (final f in friends) {
      expect(f.saw('PRIVACY VIOLATION'), isFalse, reason: f.label);
      expect(f.lines.where((l) => l.contains('matchEnded winner=seat')),
          hasLength(2),
          reason: f.label);
      expect(f.saw('rematch vote: ready'), isTrue, reason: f.label);
      expect(f.saw('handAck '), isTrue, reason: f.label);
      expect(f.saw('move v='), isTrue, reason: f.label);
    }
    expect(host.saw('setSeats 3'), isTrue);
    expect(host.lines.any((l) => RegExp(r'game=poker .* seats=3 ').hasMatch(l)),
        isTrue);
    expect(dropper.saw('DROP (hand 2)'), isTrue);
    expect(dropper.lines.where((l) => l.contains('] connected')).length,
        greaterThanOrEqualTo(2));
    expect(idler.saw(': IDLE'), isTrue);
    expect(idler.saw('-> bot+away'), isTrue);
    expect(idler.saw('reclaimSeat'), isTrue);
    // Everyone reports the same winner.
    final winners = {
      for (final f in friends)
        RegExp(r'matchEnded winner=seat (\d+)')
            .firstMatch(f.lines.firstWhere((l) => l.contains('matchEnded')))!
            .group(1)
    };
    expect(winners, hasLength(1));
    expect(host.saw('start (botForAbsent=false)'), isTrue);
    expect(host.lines.where((l) => l.contains('] start (')), hasLength(2));
    expect(ts.auditor.violations, isEmpty);
    expect(ts.auditor.pokerStatesChecked, greaterThan(50));
  }, timeout: const Timeout(Duration(minutes: 10)));

  test("the friend's privacy checker flags planted leaks", () async {
    final r = await Process.run(Platform.resolvedExecutable,
        ['--packages=$packages', script, '--privacy-selftest']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    expect('${r.stdout}', contains('privacy selftest OK'));
  });
}
