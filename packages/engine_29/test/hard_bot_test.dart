// HardBot: simulator agreement with the engine, legality and determinism.
import 'package:engine_29/engine_29.dart';
import 'package:engine_29/src/hard_bot.dart' show debugCheckHardBotSim;
import 'package:test/test.dart';

void main() {
  test('HardBot simulator agrees with the engine on random play', () {
    var checked = 0;
    for (var seed = 1; seed <= 300; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      const bots = [RandomBot(), RandomBot(), RandomBot(), RandomBot()];
      for (var i = 0; i < 400 && s.phase != Phase.matchEnd; i++) {
        final action = botAction(s, bots[s.turn!]);
        final next = (Engine.apply(s, action) as Accepted).state;
        if (s.phase == Phase.play) {
          final err = debugCheckHardBotSim(s, action.move, next);
          expect(err, isNull, reason: 'seed $seed step $i: $err');
          checked++;
        }
        s = next;
      }
    }
    expect(checked, greaterThan(10000));
  });
}
