# Plan v3 fixes: full audit round (2026-12-03 evening)

User request: "check everything, fan out agents and fix each and everything (find, plan and fix even the minor things too)".

Baseline before fixes: engine 81/81 and app 47/47 tests pass; analysis is clean.

Audit reports (full detail with file:line evidence):
- [audit/engine-bots.md](audit/engine-bots.md): F1–F14
- [audit/app-logic.md](audit/app-logic.md): F1–F18, T1–T4
- [audit/ui.md](audit/ui.md): U1–U34
- `audit/device.md`: the live emulator audit, added when it finishes

**Every finding is in scope, nits included.** Game rules are never changed.

## Owners (one writer per file)
| Owner | Files | Items |
|---|---|---|
| ENGINE | `packages/engine_29/**` | engine-bots F1–F14 (fixer already running) |
| APP-LOGIC | `app/lib/src/game/**`, `app/lib/src/persistence/**`, `app/lib/main.dart`, `app/lib/src/app.dart`, `app/test/game_controller_test.dart`, `app/test/local_store_test.dart`, `app/test/difficulty_test.dart`, `app/test/trick_collection_test.dart`, `app/test/test_helpers.dart`, new app-logic tests | app-logic F1–F18, T2, T3, T4, and the provider half of T1 |
| UI | `app/lib/src/ui/**`, `app/test/widget_test.dart`, `app/test/trump_ui_test.dart`, new UI tests | ui U1–U34, the device findings, the test half of T1, and the UI half of the app-logic items below |

## Contracts between APP-LOGIC and UI (implement exactly these names)
1. **Error surfacing (app-logic F1, F10).**
   - APP-LOGIC adds `final String? error;` to `GameSession` (it survives `copyWith`; it's cleared by a successful move or by retry) and `Future<void> retry()` on `GameController`, which clears the error and re-pumps.
   - A failed HardBot isolate falls back to inline `MediumBot`. Otherwise the controller sets `error`, and `busy` is always cleared.
   - UI shows a banner when `session.error != null`: "Something went wrong: <error>" plus a **Retry** button that calls `retry()`. Portrait and landscape.
2. **Busy/guard (app-logic F7, F8).**
   - APP-LOGIC makes `acknowledgeHand()` and `newMatch()` set `busy: true` before their awaits, and ignore re-entry while busy.
   - UI disables **Continue** and **Play again** while `session.busy` is true (`result_panels.dart`).
3. **Resume at match end (app-logic F9).**
   - APP-LOGIC adds `bool get resumable => match != null && (inProgress || match!.awaitingHandAck);` on `GameSession`, and uses it for the initial route (`app.dart`).
   - UI's Home "Continue match" uses `resumable`.
4. **Settings writes (app-logic F15).** APP-LOGIC makes `setBotSpeed` and `replace` serialise and catch their errors internally. UI just calls them (no change needed beyond making sure nothing in UI awaits-and-throws).
5. **Fixed seeds for tests (app-logic T1).**
   - APP-LOGIC adds `final matchSeedProvider = Provider<int?>((_) => null);`. `newMatch` uses `seed ?? ref.read(matchSeedProvider) ?? <time>`.
   - UI rewrites the `widget_test.dart` whole-match tests:
     - loop over fixed seeds via that override, printing the seed on failure;
     - remove the `|| true` tautology;
     - assert `play()` returns null;
     - assert the loop finished before its step cap;
     - make the "can bid or pass" test assert something unconditionally.
6. **Reveal pause (app-logic F12).** APP-LOGIC scales `revealPauseProvider` with `BotSpeed`. UI needs no change.
7. **Trick-8 forced reveal (ui U7).** UI-only: hold the hand-result overlay until the reveal banner has shown (about 1.5 s) when `revealTrick == 8`. Do it in the UI layer, without changing the controller's saving. Also highlight the reveal line in the result.

## ENGINE (running): see audit/engine-bots.md
Main points:
- F1 doubling is too aggressive: model the bidder's trump realistically and re-tune.
- F2 too many reveal calls: add a reveal cost or margin and tune.
- Robustness fixes and tests, including a test that HardBot runs through an isolate.
- Optional `HandResult.revealForced` (F10). UI may use it if present (`r.revealForced`), else fall back.

## APP-LOGIC: fix all of audit/app-logic.md
F1 errors; F2 serialised writes plus unique tmp names; F3 token/identity check after awaits; F4 corrupt files never crash; F5 lifecycle pause/resume; F6 stats idempotent; F7/F8 guards; F9 resumable; F10 rejected bot move stops the loop; F11 think in parallel with the delay; F12 reveal pause scaled; F13 token check first; F14 remove or test `abandonMatch`; F15 settings writes; F16 doc/redundant check; F17/F18 document as accepted. Tests T2, T3, T4.

## UI: fix all of audit/ui.md (U1–U34) plus the device findings
Priorities:
1. **Hard requirement visibility:**
   - U3: the bidder's own trump is big and clear, with a caption naming the suit plus "🔒 Only you know" / "👁 Revealed to everyone";
   - U4: the top-bar chip has no shrinking and is 12–13px or more.
2. **Overlaps at 360 wide:**
   - U1: the BID badge versus the TRUMP title;
   - U2: the slot versus East's trick card;
   - U12: the 360x640 layout.
   - Add non-intersection widget tests.
3. **Controls:**
   - U5: the Reveal button gets its own 48dp row and is never FittedBox'd;
   - the U16–U19 tap targets.
4. **The rest:** U6–U11, U13–U34, and the device findings.

## Verification (after the fixers)
- Engine: `dart analyze` and `dart test`.
- App: `flutter analyze --no-pub` and `flutter test --no-pub` (twice).
- Build and install the APK. Run `app/build/deviceqa/final-checks.ps1` (update a check only if it is outdated because of an intended UI change).
- Screenshots of the key screens in portrait and landscape, including the smallest sizes, and a Hard-mode speed check on the device.
- Refix until clean, then update CHECKLIST.md and HANDOFF.md.
