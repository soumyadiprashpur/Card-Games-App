# App-logic audit (agent report, 2026-12-03)
Tests: flutter analyze is clean, 47/47 pass on two runs. The whole-match tests use random seeds and their run times vary widely.
Isolate check: Isolate.run(botAction(state, HardBot())) ran 400 moves fine, max 257 ms (desktop). Scratch scripts: scratchpad/iso/.
Verified correct: the botFor mapping, medium→hard migration, Skip uses HardBot, bot speed reaches the pump, save before show, resume on awaitingHandAck, collection holds turn/trick, _collectionState winner matches the engine, a thrown-in hand is not a contract.

F1 high: _pump and _commit have no try/catch.
- A thinker error (RemoteError) or a bot bug stops the pump silently.
- A saveMatch throw leaves busy=true forever (game_controller.dart:157-159).
- _recordStats errors escape from play.
- skipToHandEnd's finally re-pumps into the same failure.
Fix: try/catch around each pump iteration and _commit; finally clears busy; add GameSession.error with a Retry banner; fall back to MediumBot inline if the isolate fails.

F2 medium: FileLocalStore uses one fixed <name>.tmp and doesn't serialise writes.
- Concurrent saveStats calls fail 200/200 on Windows (errno 32); POSIX can interleave the contents.
- Triggers: a double-tapped Continue (acknowledgeHand doesn't set busy), Play again (no guard), quick bot-speed taps, newMatch during a bot save.
Fix: chain writes per name in FileLocalStore and use a unique tmp name per write.

F3 medium: _commit doesn't check the pump token or match identity after its await.
- A bot move still saving can overwrite a new match (or an abandoned one) in memory.
- During Skip, busy:true is restored and never cleared.
Fix: pass a token to _commit; after each await, return if token != _pumpToken or !identical(state.match, m); newMatch/abandonMatch set busy and wait for an in-flight commit.

F4 medium: _read only catches FormatException.
- Crash on every launch for: a match file of [] or null (TypeError outside the try at local_store.dart:124), invalid UTF-8 (FileSystemException), stats {"matchesPlayed":"3"}, settings [1].
- main() loads with no try (main.dart:13-16).
- Renaming to .bad fails on Windows if a .bad file already exists.
Fix: catch Object; move aside as .bad (delete any old .bad first); fromJson in try with defaults; try with fallback in main.

F5 med/low: no app-lifecycle handling; bots keep playing in the background and while Home is open.
Fix: AppLifecycleListener; on paused/hidden bump the token; on resume, _pump. Optionally pause when the route isn't /table.

F6 low: statsRecorded is saved in the match before the stats file is written, so a kill in between loses the stats; contract stats have no marker.
Fix: an idempotency key in LocalStats; write stats first, or finish any pending recording at build().

F7 low: acknowledgeHand has no busy guard, so a double tap runs it twice.
Fix: set busy before the await.

F8 low: newMatch has no re-entry guard (double-tapping Play again).
Fix: an in-flight flag; disable the button.

F9 low: a kill at match end while awaitingHandAck means the router opens Home (inProgress is false), so the final result is never seen.
Fix: resume to /table if awaitingHandAck || inProgress.

F10 low: _pump ignores a _commit error, so a rejected bot move loops forever.
Fix: stop or report through the F1 error path.

F11 low: the think starts after the bot delay (they add up); one isolate per move.
Fix: run the think and the delay concurrently (Future.wait); optionally a long-lived worker.

F12 nit: the reveal pause is a fixed 1200 ms and ignores BotSpeed; trick_collection_test hard-codes 950 ms.
Fix: scale with BotSpeed; use the provider value in the test.

F13 nit: the pump reads state before the token/mounted check (game_controller.dart:262-263).

F14 nit: abandonMatch is unused (dead code) and has the F3 race.

F15 nit: setBotSpeed and replace set state before persisting; their futures aren't awaited.

F16 nit: redundant busy check in skipToHandEnd; the GameSession.busy doc is inaccurate.

F17 nit: the full log is rewritten on every move (O(n²)). Acceptable.

F18 nit: no directory fsync after the rename. Acceptable.

T1 medium: widget_test whole-match tests can't be reproduced (DateTime seed).
- expect(sawPicker || true) is a tautology (:200).
- The "can bid or pass" test (:21-46) may assert nothing.
- ctrl.play results are ignored (:196).
- The 4000-step loop may end before the match does.
Fix: a matchSeedProvider override, fixed seeds and asserts.

T2 medium: the real Hard/isolate path is never tested in the app (fastThinker swaps it).
Fix: a thinkInBackground unit test with a light HardBot; a recording thinker to assert Skip uses HardBot for South and the Easy/Hard bots per seat.

T3 low: missing tests:
- the reveal pause;
- the speed → delay mapping;
- exact contract stats counts;
- corrupt non-map JSON, bad UTF-8, corrupt stats/settings;
- concurrent writes;
- thinker/save errors;
- newMatch during a commit or Skip;
- a kill at match end;
- collection on a forced 7th card in trick 8 and on the match-ending trick.

T4 nit: settle spins on zero-length delays (game_controller_test.dart:20-36); use fakeAsync or an idle signal.
