# HANDOFF: resume here (updated 2026-12-05)

> **New agent or session: read this whole file, then go to §5 "Resume steps" and continue from
> the first unchecked step.** Everything you need is here or in the files it links.

## ▶▶▶▶▶▶▶▶▶▶▶▶▶ NEWEST (2026-12-06): POKER COMPLETE (local)
- **Pushed:** "Card Games" picker; poker engine (2–10 seats) + Easy/Hard bots (bot audit fixed 4 Hard flaws); offline poker (6 players); online poker: server rooms + app UI (`/poker/friends`, lobby `/proom/:code`, table `/proom/:code/table`, host picks 2–10 seats, bots, setSeats); seats evenly spaced around the oval.
- **Audits done:** rules (no bugs, fuzzer cross-checked), bots (4 fixes), server (7 fixes incl. stuck table on bad bot move, timeout-save retry for both games, rematch-safe action ids).
- **Tests:** engine_29 93, poker_engine 128, server 244, app 823 (twice).
- **Running:** device QA (report only) of 29 + offline poker on the emulator.
- **Open:**
  - Manual poker online e2e on the emulator: the script is in the online-poker agent's notes; `tool/onlineqa/friend.dart` is 29-only (needs a poker friend client).
  - `ActiveRoom` doesn't store the game, so Rejoin at launch briefly shows the 29 rejoin screen.
  - "Your turn" text shows while a bot plays your seat.
  - Rare: a lost move resent after a rematch could apply (needs a match tag from the app or increasing versions).
  - Older items: Oracle deploy, app ID, Firebase sign-in.

## ▶▶▶▶▶▶▶▶▶▶▶ (older) 2026-12-05, later
- **HardBot reveal fix:** `revealMargin` 50 → 0 (new `defenderRevealMargin`, also 0). The bot already valued the reveal higher but the margin blocked it (e.g. a bidder holding only trump threw one away face down). Duplicate hands: +36 net over 4000 vs the old bot; missed ruffs in self-play down ~70%. `tool/hard_eval.dart`: new `hvs` mode (hands vs a baseline HardBot), a missed-ruff counter and MISS lines. No public 29 bot code exists to borrow (the Bhoos Smart Bots winners used ISMCTS, the same family as our sampling bot).
- **Table UI tweaks (user requests):** during bidding West/East sit at the left/right edges (partner top); smaller cards (hand max 72, trick max 68); the portrait hand is always one row: up to 8 cards overlap a little, with the points badge moved under the rank (`PlayingCard.leftIndex`) so it stays visible. The felt keeps the trick clear of the whole TRUMP slot box.
- **Friends mode is complete for local play.** The last polish round is pushed. Tests: engine 92, server **197**, app **541** (twice), all green.
  - The host-change notice is a themed banner above the table, so it doesn't cover the hand. In the lobby it's a themed SnackBar.
  - The lobby status wraps and no longer gets cut off. Offline seats read "Reconnecting"/"Away".
  - Online now shows the final hand's result ("Hand n · final hand") before the match result. Offline already did.
  - The host can rematch with an offline friend: `start{botForAbsent:true}` puts a bot in the seat until the friend comes back (server + client + confirm dialog).
  - Guest wording: "Tap I'm ready when you're set." `tool/onlineqa/s.ps1` cleans up an empty `files/online` folder.
- **Nothing is running.** Next, all waiting on the user:
  1. Oracle VM setup (`docs/friends/oracle-setup.md`), then deploy with Caddy + wss and repeat the 4-client tests there.
  2. The final app ID, then Firebase guest sign-in (it replaces `dev:<uid>`).
  3. Open design choice: what the app shows when it opens during an online game. Currently Home with "Rejoin room".
- Optional while waiting: invite App Links (needs a domain), emotes, privacy policy (P1 in `docs/PLAN-friends.md` §6).

## ▶▶▶▶▶▶▶▶▶▶ (older) 2026-12-05 morning
- **Pushed `baa513d`:** all fixes from the real emulator test, plus protocol additions.
  - Tests: engine 92, server **195**, app **493** (twice), all green.
  - The match result now shows before the lobby; own-turn countdown; relaunch goes to Home + Rejoin; flaky online tests fixed (10 straight passes, 4 under load).
- **Running:** UI for the new fields: host-change banner, "Ready 2/4", Skip votes, `turnLimit` ring, room closing time, reconnect attempt countdown or "Can't reach the server", rematch votes. Also docs: hand pause 15 s.
- **Next:**
  1. Verify and push.
  2. **Re-run the real emulator online match** with `tool/onlineqa/friend.dart` (see `docs/audit/online-e2e.md` for the scenario list) to confirm bugs 1–10 are fixed.
  3. Then Oracle deploy, when the user is ready (`docs/friends/oracle-setup.md`).
  4. Firebase sign-in once the app ID is chosen.

## ▶▶▶▶▶▶▶▶▶ (older) 2026-12-05 ~04:30 IST
- **First real online match on the emulator: mostly PASS.**
  - Report: `docs/audit/online-e2e.md`.
  - Tools: `tool/onlineqa/friend.dart` (headless friend client) and `s.ps1`.
  - The server hard-kill mid-match resumed from SQLite.
- **Running fixes (separate files):**
  - **Online/server agent** (owns `server/**` and `app/lib/src/online/**`): flaky online tests, protocol gaps (hostChanged, closesAt, ack counts, skip votes, turnLimitMs, reconnect attempts), resetting non-host ready at match end (bug 1, server side), a longer hand pause, per-seat connected=false while offline, the loopback per-IP limit.
  - **UI agent** (owns `app/lib/src/ui/**`, `online_table_source.dart`, `app.dart`, friends/table tests): match result shown before the lobby, "You is playing" text, own-turn countdown, relaunch goes to Home when an online room is active, Continue while bot-controlled, grey dots while reconnecting, name semantics, landscape room code, 5-card single row.
- **Then:** verify both suites twice, push, and re-run the online e2e with `tool/onlineqa`.
- **Open user decision:** app start behaviour during an online game. Currently Home plus a "Rejoin" button. The UI agent is making relaunch go to Home rather than the offline table.

## ▶▶▶▶▶▶▶▶ (older) 2026-12-04 night
- **Pushed `8d3ff1a`: play-with-friends screens and online table.** App **415/415** on three runs. Friends hub, lobby, RoomGuard routes, "Rejoin room" on Home, OnlineTableScope, banners, real names.
  - Design choice to confirm with the user: the app opens on Home with a "Rejoin room" button rather than auto-opening the room.
- **Running:**
  1. **First real end-to-end online test on the emulator** against the local server, with headless "friend" clients in the new `tool/onlineqa/`. Output in `app/build/onlineqa-*`.
  2. **Flaky online tests:** `online_room_test` reconnect resend, `friends_online_test`. Plus protocol gaps: hostChanged event, closesAt, ack counts, skip votes in the client, turnLimitMs, reconnect attempts, missed hand result after resync. Also the table README.
- **Next:**
  1. Fix what the emulator test finds.
  2. UI for the new protocol fields.
  3. Oracle deploy, when the user is ready.
  4. Firebase sign-in once the app ID is chosen.

## ▶▶▶▶▶▶▶ (older) 2026-12-04 evening
- **Pushed (all verified):**
  - `90ca8ee` A1: TableModel/MatchCommands. App 200, engine 92.
  - `61b8062` server wiring (SQLite + TimerPolicy + Sweeper), Skip/reclaim controls, Oracle deploy kit, `docs/friends/oracle-setup.md`.
  - `71ba5eb` flaky server tests fixed. **192/192**, 21 straight passes, 16 under CPU load.
  - `6e61cb2` online client core (`app/lib/src/online/`). App **308/308** twice.
  - Note: `app/pubspec.yaml` needs the `hooks: user_defines: sqlite3: source: system` block while `cardgame_server` is a dev_dependency.
- **Running (separate files):**
  - **A4 online table:** `app/lib/src/table/online_table_source.dart` (exports `onlineTableModelProvider`, `onlineMatchCommandsProvider`, `OnlineTableScope`), animated deadline ring, reconnecting banner, "I'm back" reclaim, real names everywhere (B7). Owns the rest of `app/lib/src/ui/**`.
  - **A2+A3 screens:** `app/lib/src/ui/friends/**` (name prompt, hub, join code, lobby, share), Home button, routes in `app.dart`, `main.dart` overrides.
- **Next:**
  1. Run the full suite twice and push.
  2. **Emulator test against the local server:** `cd server; STORE=sqlite SQLITE_PATH=./data/rooms.db AUTH_MODE=dev PORT=8080 dart run bin/server.dart`; the app's default URL is `ws://10.0.2.2:8080/ws`. Create a room on the emulator and join with a second client (e.g. the test harness), then play a full match.
  3. Then the Oracle deploy, when the user is ready (`docs/friends/oracle-setup.md`).
  4. Real sign-in (Firebase) is still dev-only: AUTH_MODE=dev. Firebase needs the final app ID.

## ▶▶▶▶▶▶ (older) 2026-12-04 afternoon
- **Pushed:**
  - `cc50cf7` UI: app **172/172**; device check 9/9 on the previous build.
  - `2f59b08` **server S1–S4 complete: 183/183**. S2: WebSocket transport and `buildServer()`. S3: TimerPolicy and Sweeper. S4: SqliteRoomStore and backup.sh.
- **Running in parallel (separate folders):**
  1. **Server integration** (owns `server/**`):
     - RoomControl `broadcastState` / `autoMove` (Skip) / `reclaimAtBoundary`;
     - wire SQLite, TimerPolicy and Sweeper into `buildServer`/bin;
     - shutdown safety for restarts;
     - an end-to-end socket test;
     - Oracle deploy files (`server/tool/deploy/`) and `docs/friends/oracle-setup.md`.
  2. **App A1** (owns `app/lib/src/ui|game|table`): a TableModel + MatchCommands abstraction with OfflineTableSource. All existing app tests must still pass.
  3. **App online core** (owns `app/lib/src/online/**`, `app/test/online/**`, pubspec): protocol client models (compatibility-tested against the server package), RoomSocket with reconnect, identity store, OnlineRoomController, and tests against the real server running in-process.
- **Next:**
  1. A2–A4: friends hub, lobby, online table (OnlineTableSource adapting the online controller to TableModel).
  2. Then emulator testing against the local server: `ws://10.0.2.2:8080/ws`.
  3. Then Oracle deploy once the user sets up the VM.

## ▶▶▶▶▶ (older) 2026-12-04 ~11:30 IST
- **Pushed:**
  - `a0c42e0`: UI refix. App 161/161 twice; privacy chip fix; 360×640 and 740×336 layouts.
  - `eaff98e`: **server S1 foundation.** Server 86/86, engine 89/89. Privacy scan: 0 leaks in 17,826 messages.
- **Running in parallel** (file ownership per `server/README.md`):
  - **S2:** WebSocket transport, `bin/server.dart`, `lib/src/net/**` incl. `server_app.dart` `buildServer(...)`, a 4-client harness and a Dockerfile.
  - **S3:** `room/timer_policy.dart` and `room/sweeper.dart`: turn timers, takeover, reclaim, host migration, Skip votes.
  - **S4:** `store/sqlite_store.dart` (`openSqliteStore(path)`), restart-resume, `tool/backup.sh`.
  - **Device check** of the UI refix with the repo kit `tool/deviceqa/`. It may fix the kit itself; `device-helpers.ps1` is modified by it.
- **After S2–S4, the orchestrator:**
  1. wire `SqliteRoomStore` and `TimerPolicy` into `buildServer` (when STORE=sqlite);
  2. run the full server suite;
  3. push;
  4. then start the app side A1 (TableModel abstraction; all app tests must still pass) and A2–A4 per `docs/friends/app.md` §9.

## ▶▶▶▶ (older) 2026-12-04 ~10:00 IST
- **The user approved building the friends server now** ("I will set up the server later; keeping it in mind, start building").
  - Hosting: Oracle Always Free VM, set up later by the user (see `docs/PLAN-friends.md` §0).
  - The server must stay host-agnostic: `STORE=memory|sqlite`, dev auth for local work.
- **Running:**
  - **Server S1 foundation:** a new `server/` package with protocol v1, RoomActor, RoomStore interface plus in-memory store, dev auth, bots, clock, and a privacy scan. It may add `SeatView.fromJson` etc. to the engine, with tests.
  - **UI refix:** app UI only. Privacy chip flash for non-bidders, 360×640 overlaps, 740×336 squeezes.
  - **QA kit keeper:** moves the emulator scripts to `tool/deviceqa/`.
- **After S1, in parallel:**
  - S2: WebSocket transport plus a 4-client harness;
  - S3: timers, takeover, reclaim, host migration;
  - S4: SqliteRoomStore plus a restart test.
  - Each follows the extension contracts in `server/README.md`.
- **App-side friends screens (A1–A4)** start after the UI refix is verified and pushed.
- **Not yet decided by the user:** the final app ID (needed only for Firebase/real sign-in).

## ▶▶▶ (older) 2026-12-04, after the v3b fixes
- **Verified and pushed:** `ad1c145`. Engine 87/87; app **146/146 twice**; analysis clean.
  - Includes all gap-review items (docs/audit/gap-review.md) and device findings 1-22 (docs/audit/device-verify.md).
  - Device timing (F4) is closed: Hard bot about 0.8-0.9 s per move including the 800 ms delay; decisions ≤140 ms.
- **Running:** a final device re-verification of the fixed screens (folder `app/build/deviceqa-final-*`). If it finds issues: fix them (UI owner files), re-run both suites, re-verify, then push.
- **After that:** update CHECKLIST.md (add the "Plan v3" section and tick it), then report to the user.
- **Friends mode:**
  - The plan is ready for user review: `docs/PLAN-friends.md` plus `docs/friends/*`.
  - The user rejected same-room Wi-Fi play and leans towards an **Oracle Always Free VM** (plan §0).
  - Waiting for the user's OK to start the server steps S1–S3 (local, free) and the final app ID.

## ▶▶ (older) 2026-12-04 ~00:10 IST
- **Verified and pushed:** commit `2031338` on GitHub. Engine `dart analyze` clean, **87/87**. App `flutter analyze` clean, **95/95**. Includes all the engine, app-logic and UI fix work so far.
- **Running (read-only):**
  - a gap reviewer checking every audit item (engine F1-14, app-logic F1-18/T1-4, UI U1-34, device) against the code;
  - a device verifier building and installing the APK and checking every screen in portrait and landscape at 360×640 and 740×336 plus Hard-mode speed. It backs up and restores the emulator's saves.
- **Next:**
  1. per-owner fixers on the confirmed gaps;
  2. re-verify (tests plus device);
  3. refix until clean;
  4. update CHECKLIST.md;
  5. push;
  6. report.
- **Gap review done (~00:30):** see `docs/audit/gap-review.md`.
  - Nearly all audit items are fixed.
  - Remaining: APP-LOGIC items 2-7 and UI items 8-19 (fixers running in parallel, separate files); ENGINE item 1 (Hard timing on the device, from the device verifier); docs item 20.
- **Also started (user asked, 2026-12-04): planning "play with friends" (online private rooms, Milestone 5).**
  - 3 planning agents write `docs/friends/server.md` (server architecture and protocol), `docs/friends/app.md` (lobby, invite and online table UX, client architecture) and `docs/friends/setup-cost-risks.md` (Firebase, GCP setup steps, costs, alternatives, Play policy, milestones).
  - Then merge them into `docs/PLAN-friends.md` **for user review before any implementation**.
  - Server code later goes in the new `server/` folder (safe to build in parallel). App-side friends screens wait until the current fix round is verified and pushed.
- Known open items from the device audit: East's card crowding the TRUMP title in portrait; a low-contrast spade in the forced-play prompt; the landscape trick counter wrapping.

## ▶ CURRENT STATE (2026-12-03 ~21:50 IST)
**Round in progress:** "check everything, fan out agents, find, plan and fix everything incl. minor things".

**Latest review checkpoint:** Another session left substantial local engine, app logic and UI changes. The current Git baseline is `162e5b8` (audit reports and plan). Treat the working tree as authoritative. Three agents are reviewing the existing changes by owner before making fixes. The earlier 81/47 test counts are the pre-audit baseline. The emulator is connected, but the existing APK must be rebuilt from the verified source before accepting it. `app/test/failures/` currently contains generated golden diffs; exclude those from any commit.

- The inherited logic and persistence code passed 45 focused tests. Its remaining findings include storage failure handling and concurrent-write coverage. The inherited UI tests report overflows in the trump chip and turn status on tight layouts.
- The UI owner fixed the confirmed overflows and passed 24 focused tests. These cover 360×640, 360×740, 740×336 and 740×360, including tappable trump choices, the bidder's private and public reveal states, and the forced 7th-card banner before the trick-8 result. A follow-up East-bidder fixture still caught a crowded TRUMP title in a compact layout. The UI owner is narrowing that fix before the final rebuild.
- App logic is frozen. All 53 focused tests passed and analysis is clean. The save-recovery changes preserve an original file when it cannot be moved safely. A failed stats write blocks hand acknowledgement or replacing the match until the event is durably recorded, which prevents losing or double-counting that result.
- The 22:00 candidate APK built and installed successfully. The live checks on that candidate run under `app/build/deviceqa-review-20261203-215341/`, with current emulator saves backed up in that folder. These are candidate results until the remaining UI fix is rebuilt and rechecked.
- The current engine rejects malformed seats, uses a deterministic fixture that explicitly chooses 7th card, and preserves known voids when sampling. `dart analyze` is clean, both full suites passed **87/87** (35 s and 29 s), and the transcript reached scoring. Default Hard won **18/20** against Medium over seat-swapped seeds 53300–53309 (12.6 ms mean and 116.9 ms max per non-forced decision, desktop JIT). The Easy-mode proxy won 15/20 (12.3 ms mean, 76.2 ms maximum). Reproduce with `dart run tool/hard_eval.dart matches 53300 53309`, appending `easy` for the proxy. Compared on those same seeds, reveal calls fell from 282 to 218 and doubles set the bidder 10/16 times. Android response time remains to be checked.
- Emulator `emulator-5554` was running the 18:48 build at the start of verification. A separate copy of the acceptance script and fixtures is available at `app/build/deviceqa-review-20261203-215341/` and adds 360×640 portrait and 740×336 landscape. Before running it, save the emulator's **current** `match.json` and `stats.json` into that folder as `backup-match.json` and `backup-stats.json`; do not restore an older session's backups. Then build and install the APK from the final source.

| Step | Status |
|---|---|
| Baseline | ✅ engine 81/81, app 47/47, analysis clean (18:45) |
| Audit | ✅ engine+bots 14 findings, app logic 22, UI 34. Reports in `docs/audit/`. ⏳ The live emulator audit is still running; its findings go into `docs/audit/device.md` and to the UI fixer. |
| Plan | ✅ `docs/PLAN-v3-fixes.md`: owners (ENGINE / APP-LOGIC / UI), one writer per file, and the API **contracts** between the APP-LOGIC and UI fixers (`GameSession.error`, `GameController.retry()`, busy guards, `GameSession.resumable`, `matchSeedProvider`, scaled `revealPauseProvider`) |
| Fix: ENGINE (`packages/engine_29/**`) | ✅ Final engine source, two full test runs, and default benchmark verified. Android device timing remains open. |
| Fix: APP-LOGIC (`app/lib/src/game|persistence`, `main.dart`, `app.dart`, controller/store tests, `test_helpers.dart`) | ✅ 53 focused tests and analysis passed. |
| Fix: UI (`app/lib/src/ui/**`, `widget_test.dart`, `trump_ui_test.dart`, new UI tests; new file `ui/felt_layout.dart`) | ⏳ Running |
| Verify (both suites twice, APK build + install, `app/build/deviceqa/final-checks.ps1`, screenshots of portrait + landscape incl. 360×640 and 740×336, Hard-mode speed on device) | ❌ After the fixers |
| Refix until clean → CHECKLIST.md + HANDOFF → report → **push to GitHub** | ❌ |

**GitHub policy (user, 2026-12-03):** "keep pushing the latest (fixed) files to GitHub".
- Push only verified states: analysis clean and the tests passing for the parts touched.
- Docs and plans can be pushed any time.
- Repo: https://github.com/soumyadiprashpur/Card-Games-App (`main`). Commit messages end with the Co-Authored-By line.

**If this session dies, resume like this:**
1. Run `git status`, then run both test suites.
2. For each owner in `docs/PLAN-v3-fixes.md`, check its items in the code (the audit files give file:line evidence) and finish what's missing.
3. Then verify per the plan's last section, and refix until clean.
4. Then update CHECKLIST.md and this file, and commit and push.

## Earlier checkpoint (2026-12-03 ~18:55 IST, start of this round)
- The user asked: "some changes are made outside this session, so check everything, fan out agents and fix each and everything (find, plan and fix even the minor things too)".
- **Baseline before this round:** engine `dart analyze` clean, **81/81 tests pass**; app `flutter analyze` clean, **47/47 tests pass**. Prior device checks (`app/build/deviceqa/final-checks.ps1`): 7 PASS, 2 FAIL (forced-seventh-trick-8 "Only you know" missing; Skip not visible).
- **Update ~19:30:**
  - **Done:** audits for engine (14 findings), app logic (22) and UI (34), saved in `docs/audit/`.
  - **Plan:** `docs/PLAN-v3-fixes.md`, with owners and API contracts between the app-logic and UI fixers.
  - **Running in parallel:** ENGINE fixer, APP-LOGIC fixer, UI fixer, and the live emulator auditor (its findings go to the UI fixer and into `docs/audit/device.md`).
  - **If the session dies:** check each owner's items against the code, then verify per the plan's last section.
- (earlier) 4 read-only auditors (engine+bots, app logic, UI code+renders, live emulator with `audit2-*.png` screenshots).
- **Next:**
  1. merge their findings into `docs/PLAN-v3-fixes.md`, grouped by owner: ENGINE = `packages/engine_29/**`; APP-LOGIC = `app/lib/src/game|persistence`, `main.dart`, `app.dart` and their tests; UI = `app/lib/src/ui/**` and the UI tests;
  2. run parallel fixers (one per owner);
  3. verify (both test suites, `final-checks.ps1`, screenshots in portrait and landscape);
  4. refix until clean;
  5. update CHECKLIST.md and this file;
  6. report to the user.
- If this session dies: if `docs/PLAN-v3-fixes.md` exists, continue from the fix step; otherwise re-run the audit.

## Earlier checkpoint (previous session)

- GitHub `main` was verified at `2c587d4d8a85c615bbfbf994df4426236cca0ad5`. The handoff in that commit is the earlier snapshot. This working copy has the newer UI and bot work. Check `git status --short` before editing to preserve changes already in progress.
- The current session split work across three agents. `hard_bot` owns `packages/engine_29/`, `table_ui` owns `app/lib/` and `app/test/`, and `device` owns emulator/build verification. Agent names are session-local. A fresh session should use the file and test evidence below, then resume §5.
- The engine now masks the hidden 7th-card choice in non-bidder views, including the card count and face-down flag, and HardBot samples the hidden choice. `HandResult.revealTrick` is optional in format-2 saves. The result UI is being verified.
- Engine verification passed: `dart analyze`, all 81 tests (25 s), and a HardBot transcript run. On 60 seat-swapped matches over held-out seeds 53000–53029, default Hard beat Medium 55 times and the Easy proxy (Hard partner + Medium standing in for the human) won 53 times against two Medium bots. Desktop Dart JIT averaged 10.8 ms per non-forced Hard decision, with a 177.8 ms maximum. See §4 for commands and settings.
- `Pixel_API_36` is reachable as `emulator-5554`, and all five reference images are present. If a sandbox redirects `%LOCALAPPDATA%`, use `C:\Users\soumy\AppData\Local\Android\Sdk` for ADB. Verify the final APK after both code streams finish. No commit or push was performed by this session.
- Latest user requirement: check the visual balance of the UI in detail. Inspect card and button sizes, font hierarchy, contrast and spacing in both orientations. Pay particular attention to the scores, turn indicator, trump and privacy labels, bid controls, and Last trick / Skip on the smallest layouts. Compare clarity with the references while retaining the maroon and gold design.
- Baseline emulator build (14:50 APK) confirmed the six-option picker and private trump in both orientations, and a real human reveal with the banner, revealer/trick, and suit-specific play instruction. The baseline had a low-contrast black suit symbol in the play prompt and small picker captions in landscape. These are inputs to the final visual pass. Screenshots and fixture saves are in the ignored `app/build/deviceqa/` folder. Final verification must use the rebuilt APK.
- App verification passed for the first v3 release candidate: `flutter analyze --no-pub`, all 47 Flutter tests, and a debug APK build. Full-match widgets passed at 360×740, 412×915, 740×360 and 915×412. The UI holds the turn and trick count through collection, animates trick 8 before showing the result, hides the next deal behind results, prevents overlapping input during Skip, and uses drawn suit art and readable suit names.
- Live screenshots then exposed three details that did not throw widget layout errors: Skip clipped at 740×360, East's card count crowded the TRUMP title at 360×740, and the landscape trump confirmation button was clipped at its bottom. The app agent is fixing those details. Rebuild, reinstall and verify these exact screens before closing §5. Prior screenshots under `app/build/deviceqa/final-*.png` may show the first candidate.

---

## 1. The project
This is an Android app for the Bengali trick-taking card game **29**, written in Flutter (Dart).
It currently has offline play against 3 bots. Online and ads come later.

| Path | What |
|---|---|
| `packages/engine_29/` | Pure-Dart rules engine (no Flutter): state, moves, legality, scoring, bots, tests |
| `app/` | Flutter app (Riverpod 3, go_router), royal maroon & gold theme |
| `PLAN.md` | Master product plan (milestones 0–8) |
| `CHECKLIST.md` | Progress checklist. Tick items only once verified. |
| `docs/RULES.md` | **Ruleset v2.0, the source of truth for rules.** Never change rules without the user. |
| `docs/PLAN-v3-ui-bots.md` | **The current work plan.** Sections A–D3, plus §F, the acceptance checklist |
| `docs/PLAN-v2-changes.md` | Previous round (done) |
| `HANDOFF.md` | This file. Keep it updated as you work. |

GitHub: https://github.com/soumyadiprashpur/Card-Games-App, branch `main`.
- Only one commit so far, a **work-in-progress snapshot** pushed at about 14:50 while agents were still editing.
- Commit and push only when the user asks. They will probably ask once this round is verified.

## 2. What the user asked for in this round
1. The **trump reveal** must be reworked; "the app should be easy to use and clearly all things
   should be visible". The user sent 5 reference screenshots of other 29 apps. Copy their
   *clarity* only, not their colours or art. What to take from them:
   - a TRUMP card on the table
   - big cards
   - Last-trick and Skip buttons
   - bid bubbles at each seat
   - visible points
2. **Hard requirement:** "if I set the trump then it should properly be visible what I have set,
   and also if the trump is revealed to everyone or it is only known to me."
3. **Bots:**
   - Only **Easy** and **Hard** (Medium is renamed Hard).
   - **Hard:** all 3 bots play as close to optimal as possible.
   - **Easy:** the partner is strong (HardBot) and the opponents are weaker (MediumBot).
4. **Process:** fan out agents → find issues → plan → fix → check → refix until clean.

Reference screenshots (temp folder, may vanish; if so ask the user to re-attach):
`C:\Users\soumy\AppData\Local\Temp\claude\aa7bb9498a63b38e\14a4341a-8506-4588-af77-aa73f787b337\images\1.jpg` … `5.jpg`

## 3. Status of this round
| Step | Status |
|---|---|
| Audit (3 agents) | ✅ Findings merged into `docs/PLAN-v3-ui-bots.md` D1/D2/D3 |
| **A** Engine records reveal | ✅ Done. `MatchState`/`SeatView`: `revealedBy`, `revealTrick`, `revealForced`. `HandResult`: `trumpSuit`, `trumpRevealed`, `revealedBy`. New JSON keys are optional; save format stays 2. Tests in `packages/engine_29/test/reveal_test.dart`. |
| **B** HardBot | ✅ Engine tests and paired benchmarks passed (see §4). Android response is checked separately. |
| **C** Difficulty and controller | ✅ Done (see §4) |
| **D1/D2** New table UI and TRUMP slot | ✅ `flutter analyze` clean and **47/47 app tests pass** on current code. Final APK built. |
| **D3** Emulator-audit extras | ✅ Implemented and tested at widget level. Final live sizing and timing checks are in progress. |
| Verify on emulator + compare to references + §F checklist | ❌ Not started |
| Refix + re-verify | ❌ |
| CHECKLIST.md update, install on emulator, report to user | ❌ |

## 4. Details you need

### HardBot (`packages/engine_29/lib/src/hard_bot.dart`)
- **Method:** PIMC Monte-Carlo. It samples deals consistent with its `SeatView` (hand counts, inferred voids, the hidden
  trump and the 7th card), plays each legal move out with a rollout policy (exact search near the end), and maximises
  the hand result. Bidding, the trump choice (all 6 options) and doubling are decided by simulation.
- **Constructor:** `const HardBot({playWorlds, exactCards, rolloutExactCards, bidWorlds, trumpWorlds,
  doubleWorlds, bidThreshold, overPartnerMargin, doubleThreshold, redoubleThreshold, sacrificeFloor,
  sacrificeMargin})`. All parameters have defaults; `const HardBot()` must keep working because the app uses it.
- **Tests:** `test/hard_bot_test.dart` checks that its simulator matches the engine over at least 10k checks, that it is deterministic and
  legal, and that it uses all trump options and calls reveals. HardBot is also in the info-leak test in
  `test/engine_test.dart`. The tests use a lighter `fastHard` config for speed.
- **Measuring tool:** `dart run tool/hard_eval.dart matches <fromSeed> <toSeed> [easy] [pw=.. ex=.. ...]`
  or `... hands <from> <to>`.
  - `matches` plays each seed twice with the teams swapped.
  - `easy` tests the Easy-mode team: HardBot plus a MediumBot standing in for the human.
  - Slow decisions over 400 ms are printed as `SLOW`.
- **Verified defaults:** 100 play worlds, 150 bid worlds, 200 trump worlds, 150 double worlds and 12-card exact searches. Run `dart run tool/hard_eval.dart matches 53000 53029` for Hard versus Medium or append `easy` for the proxy pairing. Each seed is played with both team assignments.
- **Results:** Hard won 55/60 against Medium and averaged 10.8 ms (177.8 ms max) over 16,652 non-forced decisions. The Easy proxy won 53/60 and its Hard partner averaged 12.6 ms (169.1 ms max) over 10,154 non-forced decisions. Timings are desktop Dart JIT.
- HardBot replays the adjusted target after marriage in its simulated contracts. The transcript tool uses HardBot, and `hard_bot_test.dart` has a faster held-out strength regression (36/40 wins in this run).

### App, section C (done)
- `app/lib/src/persistence/saved_match.dart` has `Difficulty { easy, hard }`.
  - `Difficulty.fromName('medium')` returns `hard`, for old saves.
  - `botFor(seat, humanSeat)`: Easy gives the partner `HardBot()` and the opponents `MediumBot()`; Hard gives all three `HardBot()`.
- `app/lib/src/game/providers.dart` has two new providers:
  - `botThinkerProvider`: runs HardBot through `Isolate.run`, other bots inline;
  - `revealPauseProvider`: 1200 ms.
- Skip plays the human's cards with HardBot.
- ⚠ **The Isolate risk.** HardBot and `MatchState` must be sendable to an isolate (no closures or native resources),
  or **Hard mode crashes on Android**. App tests don't catch this because they override the thinker with
  `fastThinker` in `app/test/test_helpers.dart`, which also swaps in MediumBot. **Test Hard mode on the emulator.**

### App, section D (done in code)
UI files in `app/lib/src/ui/`:
- `table_screen.dart`: layouts and the felt
- `trump_slot.dart`: the TRUMP card, its states, flip animation, reveal banner and confirm dialog
- `table_header.dart`, `seat_plate.dart`, `hand_view.dart`, `bid_controls.dart`, `table_actions.dart`
- `last_trick.dart`, `result_panels.dart`
- `table_text.dart`, `table_ctx.dart`
- also `trump_picker.dart`, `playing_card.dart`, `trick_area.dart`, `six_score.dart`

Tests:
- `test/trump_ui_test.dart` (13 tests): every TRUMP-slot state, plus the reveal flow, banner, Joker, forced 7th card and the
  Last-trick dialog, at 4 screen sizes
- `test/difficulty_test.dart` (4 tests)
- `widget_test.dart`: whole matches at 360×740, 412×915, 740×360 and 915×412. These use random seeds, so rare overflows can show up
  on only some runs.

## 5. Resume steps (do them in order and tick them here as you go)
Shell setup:
- PowerShell: `$env:Path += ';C:\src\flutter\bin'`
- Bash: `export PATH="$PATH:/c/src/flutter/bin"`

- [x] **1. Make sure everything is green**
  ```
  cd packages/engine_29 && dart analyze && dart test     # whole suite should finish in a few minutes
  cd app && flutter analyze && flutter test              # 43+ tests
  ```
  Fix anything red. Delete stray temp tests such as `app/test/zz_*`.
- [x] **2. Finish HardBot**
  - If the final measurement result isn't recorded, run a fresh one, for example
    `dart run tool/hard_eval.dart matches 50000 50029` (both seatings) and `... matches 50000 50029 easy`.
  - Pick defaults with clearly positive results vs Medium, **average ≤150 ms and worst case ~400 ms or less** (a phone is
    slower than desktop JIT, so prefer the lighter side if in doubt).
  - Record the numbers in §3/§4.
  - Make sure `tool/transcript.dart` uses HardBot and that the "Hard beats Medium" test exists and runs reasonably fast.
- [x] **3. Close the open D3 items** (app):
  - (a) Show "YOUR TURN" and advance the trick counter only after the trick-collect animation ends.
  - (b) While the hand result is waiting (`awaitingHandAck`), show the *finished* hand behind the overlay,
    not the next deal. One option: render from `state.lastHandResult` / the last trick, or hide the felt.
  - (c) Show a plain "+3" / "−5" next to the sixes in the header.
- [ ] **4. Verify on the emulator**, portrait and landscape:
  - Build and install:
    ```
    cd app; flutter build apk --debug
    $adb = "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe"
    & $adb install -r build\app\outputs\flutter-apk\app-debug.apk
    ```
  - The AVD is `Pixel_API_36` (device `emulator-5554`). If it's not running, start it with
    `& "$env:LOCALAPPDATA\Android\Sdk\emulator\emulator.exe" -avd Pixel_API_36`.
  - Screenshots: `& $adb exec-out screencap -p > shot.png`, then view them with the Read tool. Taps:
    `& $adb shell input tap X Y`. Use `& $adb shell uiautomator dump /sdcard/u.xml; & $adb shell cat /sdcard/u.xml` to find button bounds.
  - Landscape: `settings put system accelerometer_rotation 0` then `settings put system user_rotation 1`
    (via `adb shell`). **Afterwards restore** `accelerometer_rotation 1`.
  - Package: `com.example.twentynine`.
  - Check:
    - every box in `docs/PLAN-v3-ui-bots.md` §F;
    - **Hard mode works with no crash** (the Isolate risk) and bots respond within about a second;
    - Easy mode works;
    - a match that's in progress survives a restart.
- [ ] **5. Fix what verification finds and re-verify** until clean. A good approach is parallel agents with
  separate files and a single writer per file.
- [ ] **6. Wrap up:**
  - Update `CHECKLIST.md`: add a section "Plan v3: clear table, trump reveal, Easy/Hard bots" and tick the verified
    items. Update the app and engine test counts. Change "Medium" to "Hard" where relevant.
  - Leave the final build installed on the emulator.
  - Update this file.
  - Report to the user in plain language, with what changed and the Hard-vs-Medium numbers.
  - Offer to push to GitHub.

## 6. Gotchas
- Material comes from `package:material_ui/material_ui.dart`. Use `hide Card`, because it clashes with the engine's `Card`.
- Widget tests: override `trickPauseProvider`, `botDelayProvider` and `revealPauseProvider` to zero, and use
  `fastThinker` (see `app/test/test_helpers.dart`).
- Bots decide **only** from `SeatView` + legal moves + the given `Rng`. They must be deterministic and resume-safe; the info-leak test
  enforces this.
- Saves are atomic and written before a move is shown. Save format 2: new JSON keys must be read as optional.
- Suit symbols need `\uFE0E` (otherwise Android draws emoji). Dark ♠/♣ on maroon is unreadable: use ivory chips.
- `dart format` rewrites files, so re-read a file before editing it.
- sdkmanager package names use `/`, not `;`.
- Visual Studio is intentionally not installed (only needed for Windows desktop builds).
- `app/build` is about 2.2 GB of regenerable build output. `flutter clean` frees it; it's git-ignored.
- **User preferences:**
  - Work step by step: implement, verify, tick CHECKLIST, continue.
  - Plans go in files for review.
  - Keep explanations plain.
  - Use they/them for the user.
- **Still pending from the user:**
  - the final app ID (placeholder `com.example.twentynine`);
  - rules sign-off by real players (RULES.md §12 ⚠ items).

## 7. After this round
Options offered to the user:
- a release APK for testers plus a full airplane-mode match;
- Play closed testing (Milestone 2b: keystore, signing, upload);
- polish: sounds, tutorial, Bengali/Hindi;
- online private rooms (Milestone 5).

## 8. Session notes (this session only)
- The orchestrating session ran workflows `wf_90cb9535-377` (audit, done) and `wf_12a9883b-834` (implementation:
  the engine and table-ui agents are done; the hard-bot agent was still running at 14:55).
- Workflow resume works only within the same session, so a new session should simply continue from §5 using the files on disk.
- Agent transcripts are under `C:\Users\soumy\.claude\projects\c--Users-soumy-Desktop-CardGame\14a4341a-8506-4588-af77-aa73f787b337\subagents\workflows\`
  (useful only for archaeology).
