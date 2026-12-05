/// Rules engine for No-Limit Texas Hold'em (sit-and-go, 2–10 seats).
/// See docs/POKER-RULES.md.
///
/// Every public name that could clash with `package:engine_29` carries a
/// `Poker` prefix, so the app and server can import both packages.
library;

export 'src/bots.dart';
export 'src/card.dart';
export 'src/config.dart';
export 'src/engine.dart';
export 'src/evaluator.dart'
    show HandCategory, HandRank, evaluate7, handValueOfIds, handValueOf2Plus;
export 'src/moves.dart';
export 'src/rng.dart';
export 'src/runner.dart';
export 'src/state.dart';
export 'src/view.dart';
