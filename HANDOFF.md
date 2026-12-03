# HANDOFF: where the work stands (2026-12-03, ~14:45 IST)

Read this first if you are a new agent or session picking up the work.

## 1. Project in one paragraph
This is an Android app for the Bengali card game **29**, built with Flutter.
- `packages/engine_29/` is a pure-Dart rules engine plus bots.
- `app/` is the Flutter app: offline play against bots, with a royal maroon & gold theme.

Key documents:
- **PLAN.md** is the master plan.
- **CHECKLIST.md** tracks progress.
- **docs/RULES.md** holds ruleset v2.0. It is the source of truth for the rules; don't change rules without the user.
- **docs/PLAN-v3-ui-bots.md** is the **current work plan**. Its section F is the acceptance checklist.

## 2. What the user asked for (current round)
1. Rework the trump reveal. "The app should be easy to use and clearly all things should be visible." The user gave 5 reference screenshots of other 29 apps. Copy them for clarity only: a TRUMP card on the table, big cards, Last trick, Skip, bid bubbles, points.
2. "If I set the trump, it should be clearly visible what I set, and **whether it is revealed to everyone or only known to me**." This is a hard requirement.
3. Bots:
   - Only **Easy** and **Hard** (Medium is renamed Hard).
   - **Hard:** all bots play as close to optimal as possible.
   - **Easy:** the partner is strong (HardBot) and the two opponents are weaker (today's MediumBot).
4. Process: fan out agents → find issues → plan → fix → check → refix.

## 3. Status
| Step | State |
|---|---|
| Audit (3 agents: code vs references, trump flow, live emulator) | ✅ done. Findings merged into docs/PLAN-v3-ui-bots.md (sections D1, D2, D3) |
| A. Engine records reveal (`revealedBy`, `revealTrick`, `revealForced` on MatchState/SeatView/JSON; `HandResult.trumpSuit/trumpRevealed/revealedBy`) | ✅ done, tests added |
| B. HardBot (PIMC Monte-Carlo) in `packages/engine_29/lib/src/hard_bot.dart` | ⏳ was running (agent "hard-bot"): tuning. Latest: over 2,400 hands vs MediumBot, **+946 points net (+0.39/hand)**, avg 40 ms, max 449 ms per decision; a lighter setting gives +850 with max 96 ms. Not yet finalized. |
| C+D. App: Difficulty easy/hard, per-seat bots, Isolate, reveal pause, TRUMP slot, new table UI | ⏳ was running (agent "table-ui"): UI built, was running `flutter test`, cleaning temp tests, then `flutter build apk --debug` |
| D3 extra emulator-audit items (two seats glowing, result dialog over next hand, ♠/♣ contrast, "You vs —", match-point warning, "1 cards", doubling default) | ❌ not started. Section D3 was added to the plan after the UI agent began, so expect gaps here. |
| Verify round (tests + emulator screenshots + compare against plan §F and the references) | ❌ not started |
| Refix + re-verify | ❌ |
| Update CHECKLIST.md, install on emulator | ❌ |

The workflow that was running: run id `wf_12a9883b-834`. Its script and journal are under
`C:\Users\soumy\.claude\projects\c--Users-soumy-Desktop-CardGame\14a4341a-8506-4588-af77-aa73f787b337\`
(`workflows/scripts/implement-29-v3-wf_12a9883b-834.js`, `subagents/workflows/wf_12a9883b-834/journal.jsonl`).
If the agents were cut off, **the files on disk are the truth**: they may be half-finished, so start by running the tests.

## 4. Next steps (in order)
1. **Check the code builds and tests pass:**
   ```
   # PowerShell: $env:Path += ';C:\src\flutter\bin'   |  Bash: export PATH="$PATH:/c/src/flutter/bin"
   cd packages/engine_29; dart analyze; dart test          # engine (was 66+ tests)
   cd app; flutter analyze; flutter test                   # app (was 26+ tests)
   ```
   Fix anything red. Delete leftover temp tests such as `app/test/zz_*`.
2. **Finish HardBot:**
   - Pick a setting with clearly positive net vs MediumBot, decisions averaging ≤150 ms and at most ~400 ms.
   - Make sure HardBot is in the info-leak test (`packages/engine_29/test/engine_test.dart`) and that a "Hard beats Medium" test exists and finishes in reasonable time.
   - `tool/transcript.dart` should use HardBot.
3. **Finish the app:**
   - Check every item in plan **D1** (TRUMP slot states table, especially the bidder's "🔒 Only you know" / "👁 Revealed to everyone"), **D2**, **C**, then implement **D3**.
   - Easy mode: partner = `HardBot`, opponents = `MediumBot`. Hard mode: all `HardBot`. Old saves with `"medium"` load as hard.
4. **Verify on the emulator:**
   - Build and install:
     ```
     cd app; flutter build apk --debug
     & "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" install -r build\app\outputs\flutter-apk\app-debug.apk
     ```
   - The emulator AVD is `Pixel_API_36` (device `emulator-5554`). Start it with `& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd Pixel_API_36` if it isn't running.
   - Screenshots: `adb exec-out screencap -p > shot.png`. Taps: `adb shell input tap X Y`. Use `adb shell uiautomator dump` to find button bounds.
   - Landscape: `adb shell settings put system accelerometer_rotation 0; adb shell settings put system user_rotation 1`. **Restore afterwards** with `accelerometer_rotation 1`.
   - Check every box in plan **§F**, portrait and landscape. Compare with the references in
     `C:\Users\soumy\AppData\Local\Temp\claude\aa7bb9498a63b38e\14a4341a-8506-4588-af77-aa73f787b337\images\1.jpg … 5.jpg`. That's a temp folder; if it's gone, ask the user to re-attach the images.
   - Earlier audit screenshots are in `...\scratchpad\audit\`.
5. **Fix what verification finds**, then re-verify.
6. **Update CHECKLIST.md:** add a "Plan v3: UI + trump reveal + Hard bot" section and tick verified items. Then tell the user, with screenshots or details.

## 5. Gotchas
- Material comes from `package:material_ui/material_ui.dart`. Use `hide Card`, because it clashes with the engine's `Card`.
- In widget tests, override `trickPauseProvider`, `botDelayProvider` and `revealPauseProvider` to zero, and run the Hard bot synchronously (no Isolate).
- Bots must decide **only** from `SeatView` + legal moves + the given `Rng` (deterministic, resume-safe). The info-leak test enforces this.
- Saves are written atomically and before a move is shown. Save format 2: new JSON keys must be read as optional.
- Suit symbols need `\uFE0E`, or Android draws emoji.
- `dart format` changes files on disk, so re-read a file before editing it.
- The user prefers step-by-step work: implement, verify, tick CHECKLIST.md, continue. Plans go in files for the user to review.
- No git repo yet. Don't commit unless asked.
- Final app ID is still the placeholder `com.example.twentynine`. Also pending on the user: rules sign-off by real players (RULES.md §12).

## 6. After this round (waiting on the user)
Options already offered:
- a release APK for testers plus a full airplane-mode match;
- Play closed testing (Milestone 2b);
- polish: sounds, tutorial, Bengali/Hindi;
- online private rooms (Milestone 5).
