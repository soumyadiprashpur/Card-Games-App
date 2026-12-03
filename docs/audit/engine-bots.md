# Engine and bots audit (agent report, 2026-12-03)
Baseline: dart analyze is clean, 81/81 tests pass.
- Probes: scratchpad/probe/bin/.
- Transcripts for seeds 1-8: scratchpad/transcripts.txt.

Verified correct:
- all rules in engine.dart (duel/hold, throw-in, 6 options, 7th card batch, forced reveal priority, CallReveal and mustPlayTrump, mid-trick reveal, marriage, scoring, ±6, dealer and first lead, canSkip);
- view hiding (counts include the hidden 7th card);
- isolate sending (400 actions match inline);
- optional JSON keys;
- the simulator matches the engine.

F1 medium: hard_bot.dart doubling is too aggressive.
- 39 doubles, only 16 set (59% of doubled contracts made); redoubles 3/6.
- _bidderChance (:208-222) uses _modelChoice (longest suit 80%, :835-865), but HardBot picks trump by simulation.
- Fix: model the bidder's trump as the best option over the sampled deal (as _auction does for "mine", :127-136) and/or raise doubleThreshold. Re-tune vs Hard opponents. Add a "doubled set %" statistic to tool/hard_eval.dart.

F2 medium: hard_bot.dart _play reveal calls happen too often.
- The play-out treats a reveal as free, and callVal sums the best follow-up per trump group (:276-284), so it is always ≥ bestVal.
- 238 calls in 12 matches: 46% of callers then played a non-trump; 27 with partner already winning; 14/79 when the led suit was the trump itself; 7 on 0-point tricks with no trump held.
- Examples: seed 5 trick 1, seed 3 trick 3.
- Fix: a reveal penalty or margin, callVal > bestVal + margin (tunable, maybe scaled by tricks left); tune with hard_eval.

F3 low: engine.dart:195-198: Engine.apply throws RangeError for a seat outside 0..3.
Fix: return Rejected(notYourTurn) first; add a test.

F4 low: the timing claim in HANDOFF is optimistic.
- Fresh run matches 70000-70004: avg 25.8 ms, max 230.6 ms (play avg 32), 9/10 wins.
- Fix: record a range; measure on the device; reduce worlds if the phone exceeds 400 ms.

F5 low: no test that HardBot/MatchState can go through Isolate.run.
Fix: an async test in hard_bot_test.dart comparing the isolate result with inline.

F6 low: scrambleHidden never swaps a 7th-card choice with a suit choice in the middle of a hand.
Fix: extend the scramble and compare views and HardBot moves at every play state. Also mask revealedBy/revealTrick/revealForced unless trumpRevealed (view.dart:85-87).

F7 low: _sampleWorlds/_dealSlots are untested.
Fix: a debug hook checking hand counts, voids, the face-down/revealed card, that the 7th card is not from the first deal, and that all 32 cards appear once.

F8 low: hard_bot.dart:1146 has an unstable sort with ties.
Fix: break ties by index.

F9 low: HardBot uses 64-bit int tricks (1<<32 at :296, masks), so it isn't web-safe.
Fix: document it as VM/AOT-only, or use a separate flag.

F10 low: HandResult lacks revealForced.
Fix: an optional field plus JSON; set it in _scoreHand (engine.dart:437-453).

F11 nit: HANDOFF says the tests check "uses all trump options"; the test only expects ≥3.
Fix: reword, or assert all 6.

F12 nit: the exactCards doc says "cards in the hand" but it counts cards across all hands.
- Also, _Evaluator._stack is 48 long.
- Fix: assert rolloutExactCards <= exactCards.

F13 nit: newMatch doesn't range-check firstDealer.

F14 nit: the resume test doesn't cover HardBot.
Fix: one seed with a fast HardBot.

Strategy notes:
- Play looks sound.
- Bidding is conservative (16-19 only; 64% made; 57 hands beat the target by 6 or more points), so bids could be slightly higher.
- Thrown-in rate: 7/248.
