# 29 Card Game: Progress Checklist

Tracks progress against [PLAN.md](PLAN.md). Tick an item (`[x]`) when it's done and verified.

**Status (2026-12-05):**
- **Plan v3 is verified on the emulator.**
- **Play with friends works end to end on the emulator** against the local server. Tests: engine 92, server 197, app 541.
- **Waiting on you:** the Oracle VM (`docs/friends/oracle-setup.md`), the final app ID (needed for Firebase sign-in), and the choice of what the app shows when it opens during an online game.

(Earlier, 2026-12-03: rules v2.0 and the royal maroon & gold redesign were done.) Milestone 2 (offline APK) is nearly done: still open are a full airplane-mode match and sharing the APK with testers. Still waiting on you: the final application ID and rules sign-off by your players.

---

## Done
- [x] Choose the tech stack: Flutter (Android first) with a shared Dart rules engine
- [x] Choose the play modes: offline vs bots → private rooms → public matchmaking
- [x] Choose the money model: ads + cosmetic-only coins
- [x] Write and revise the plan through review rounds (revision 5.1, ruleset v1.3), saved as `PLAN.md`

---

## Milestone 0: Setup + rules sign-off
- [x] Install the Flutter SDK and add it to PATH (`C:\src\flutter`, bundled Dart SDK 3.14.0 working)
- [x] Install Android Studio, the Android SDK and an emulator: SDK at `%LOCALAPPDATA%\Android\Sdk` (platform 36, build-tools 36.1.0, NDK 28.2, emulator `Pixel_API_36` with WHPX acceleration). `ANDROID_HOME` and `JAVA_HOME` are set (JAVA_HOME points to Android Studio's JBR).
- [x] `flutter doctor` passes the Android checks. Its Visual Studio warning only matters for Windows desktop apps, so it's skipped on purpose.
- [x] The app runs on the emulator (`Pixel_API_36`, Android 36). Screenshots checked: Home, difficulty dialog, bidding, follow-suit highlighting, hidden trump card, resume after force-stop.
- [ ] Choose the permanent application ID. For now it uses the placeholder `com.example.twentynine`, chosen by you; the final ID must be picked before the first Play upload.
- [x] Create `docs/RULES.md` with ruleset v1.3
- [x] Write the worked example hands in `docs/RULES.md` (auction, doubling, play/reveal, trick winner, marriage, scoring). Full-hand replay H1 added in §10.8.
- [x] Rule clarification from you: the player on the bidder's right leads the first trick, so the bidder plays last in it (RULES.md §7.1, examples L1/L2)
- [ ] Confirm the ⚠ defaults with 2–3 regular players:
  - [ ] All four pass → thrown in, deal moves right
  - [ ] Bidder forced to reveal the face-down card
  - [ ] A reveal partway through a trick applies to the whole trick
- [ ] Rules signed off as final

## Milestone 1: Rules engine (`packages/engine_29`)
All 87 tests passed twice (29–35 s) and `dart analyze` reports no issues.
- [x] Package created (pure Dart, no Flutter)
- [x] Models: `Card`, `Suit`, `Rank`, `Deck`. Seeded shuffle uses mulberry32 and matches the JavaScript reference values.
- [x] `MatchState` holding all phases, `stateVersion`, the stored deck, `lastHandResult` and `mustPlayTrump`
- [x] Actions with `actionId` and `expectedVersion`
- [x] `apply()`, `legalActions()`, `viewFor()` (`SeatView`)
- [x] Auction, trump selection, doubling and redoubling
- [x] Play: follow suit, optional reveal, `CallReveal`, forced reveal, trick winner, first lead by the player on the bidder's right
- [x] Marriage, scoring, ±6 match end, moving to the next hand
- [x] JSON save/load for the state and the action log
- [x] Bots: RandomBot, Easy, Medium (see only their `SeatView`). Medium beats Easy in 66–68% of matches. Its bidding was tuned by simulation and checked on games it hadn't seen.
- [x] Golden tests (one per worked example, plus the full-hand replay H1)
- [x] Transition and legal-action tests
- [x] Information-leak test for bots (more than 1,000 positions; views and decisions unchanged when hidden cards are moved)
- [x] 10,000-game simulation test (1.36M moves, no invalid or stuck states) plus 500 Easy/Medium matches (774 thrown-in hands)
- [x] Resume test (25 matches with random save/reload give results identical to uninterrupted runs)
- [x] Transcript tool: `dart run tool/transcript.dart <seed> <dealer>`
- [ ] Re-run the golden tests after your players confirm the ⚠ defaults. Any rule they change needs an engine update.

## Milestone 2: Offline APK
App tests: 146 passing (`flutter test`, 2026-12-04); `flutter analyze` reports no issues.
- [x] Flutter `app/` project created (placeholder ID `com.example.twentynine`, home-screen name "29 Card Game")
- [x] Riverpod and go_router set up. **Change from the plan:** Isar is replaced by atomic JSON files (write to a temp file, then rename), because Isar is unmaintained and often breaks with new Android build tools. It gives the same guarantee that a move and its snapshot are saved together.
- [x] Opens straight into guest play (no login, no network); a match in progress opens directly on the table
- [x] Screens: Home, Play vs Bots (difficulty), Table, Hand Result, Match Result, Rules, Settings (bot speed), Stats
- [x] Table built from standard Flutter widgets, with simple animations (card scale-in, lifted playable cards, highlighted turn). Tested at 360 and 412 dp wide with no layout errors.
- [x] Each move and its snapshot saved together before the move shows as accepted (tested: screen state = disk state)
- [x] Resume after the app is killed, including on the Hand Result screen (`acknowledgedHand`). Tested: identical result after 5 kills; no bot moves while a result is showing.
- [x] Local stats only (no coins offline); recorded exactly once per match
- [ ] Full match tested on a device in airplane mode. Partly done: with airplane mode on, the app relaunched and resumed your match at hand 5 with play continuing; a full match start to finish has not yet been watched. On-device fixes so far: cards no longer greyed out during bidding, hand band full width, score text no longer cut off, trump suit shown by name.
- [ ] Debug APK shared with testers. The APK is built at `app/build/app/outputs/flutter-apk/app-debug.apk` (193 MB debug build; a release build will be much smaller).

## Rules v2.0 + UI rework (your corrections, 2026-12-03; plan: `docs/PLAN-v2-changes.md`)
- [x] RULES.md v2.0: bidding duel with hold, 6 trump options (secret suit, Joker, 7th card), trump never revealed, Skip rule, examples rewritten
- [x] Engine updated: duel auction, `TrumpChoice`, 7th-card face-down, Joker reveal, `Engine.canSkip`. 66 tests pass, including a check that a deliberately broken hold rule is caught and a regenerated full-hand replay H1 checked by hand. The 10k simulation exercises all 6 trump options.
- [x] Bots updated: hold bidding, choose among 6 options. Medium still beats Easy (258/400).
- [x] App kept working on the new engine with temporary UI (6 trump buttons, "Hold N", Joker/7th-card display; save format 2). 19 app tests pass.
- [x] Table mockup published, then restyled to the **Royal maroon & gold** theme you chose; approved ("implement this for now")
- [x] Flutter rework: portrait and landscape layouts (switching automatically), sixes scoreboard (red = plus, black = minus), 6-option trump picker (select, then confirm), bidding-duel box and Hold button, Skip (fast-forwards with real moves), trick cards that pause and then fly to the winner, maroon/gold theme throughout (Home, dialogs, results)
- [x] App tests: 26 passing, including full matches at 360/412 portrait and 740/915 landscape with no layout errors, picker, Hold only for the holder, sixes −6…+6, Skip
- [x] Emulator check in both orientations: bidding duel, doubling, follow-suit highlighting, trick collection animation captured mid-flight, resume after reinstall
- [x] In-app Rules screen updated for v2.0
- [ ] Polish ideas (optional): richer velvet texture or ornate card backs; title font bundled (uses the phone's serif face for now, so it works offline)

## Plan v3: Table clarity, trump reveal and Easy/Hard bots

See [the v3 acceptance checks](docs/PLAN-v3-ui-bots.md#f-verification-checklist) and [the handoff](HANDOFF.md).

- [x] All trump states verified on the emulator (2026-12-04): bidder-only ("🔒 Only you know" with the suit named), hidden from other seats, public reveal ("👁 Revealed to all", by whom and in which trick), Joker, and forced 7th card. Checked in portrait, landscape, 360×640 and 740×336.
- [x] Collection timing, including trick 8 (the banner shows before the result), and the finished-hand result screen.
- [x] Bid bubbles, hand points, scores beside the sixes, Last trick and Skip in both orientations.
- [x] Easy/Hard seat assignments (Easy: partner Hard, opponents Medium; Hard: all Hard) and loading old Medium saves as Hard. Covered by difficulty and controller tests.
- [x] Seat-swapped Hard-versus-Medium matches on held-out seeds, decision times, and the hidden-information tests:
  - The audited defaults won 18/20 against Medium on seeds 53300–53309.
  - Desktop: 12.6 ms average and 116.9 ms maximum per decision.
  - **On the emulator:** a bot move every 0.8–0.9 s, including the 800 ms delay.
- [x] Full audit → fix → verify round (`docs/audit/`, `docs/PLAN-v3-fixes.md`): engine 14, app logic 22 and UI 34 findings, a gap review, and two device rounds.
  - **Results:** engine **87/87**, app **146/146** (run twice), analysis clean.
  - **App-logic fixes:** errors show a Retry banner; saves are serialised; corrupt saves never crash; bots pause in the background; stats are recorded once.
  - **Pace:** about 1 s between tricks, down from 1.75 s.
- [x] Final APK installed and tested on the emulator: 9/9 scripted device checks pass; Hard mode has no crash; restart resumes.
- [ ] Last small-screen refixes (in progress):
  - the privacy chip flash for non-bidders;
  - the trick card vs the TRUMP card, and the double prompt, at 360×640;
  - small-landscape status line, bidding box, 7th-card banner and play hint;
  - picker spacing and faint score cards.

## Milestone 2b: Signed Play build + closed testing
- [ ] Google Play Developer account created
- [ ] Upload keystore created and backed up; Play App Signing enabled
- [ ] Release signing set up in Gradle
- [ ] Signed release app bundle uploaded to the closed track
- [ ] Signed build installed on an Android device through the closed-test opt-in link
- [ ] 12+ testers opted in for 14 days in a row (if required for your account)

## Milestone 3: Polish
- [ ] Sound effects, music, haptics
- [ ] Card back and table themes
- [ ] Interactive tutorial
- [ ] Hard bot (Monte-Carlo)
- [ ] Last-trick viewer and hints
- [ ] English, Bengali, Hindi
- [ ] Large-card and colour-blind modes

## Milestone 4: Accounts + cosmetics
- [ ] Firebase project set up
- [ ] Sign-in: guest, then link Google or phone
- [ ] Profiles and stats in Firestore
- [ ] Coin balance changed only on the server (Cloud Functions)
- [ ] Daily bonus
- [ ] Crashlytics and Analytics

## Milestone 5: Private rooms (online)
Hosting changed to an Oracle Always Free VM with SQLite (see `docs/PLAN-friends.md` §0).
- [x] Dart game server (`server/`) built on engine_29
- [x] 6-digit room codes with share text (App Links still to do, once there's a domain)
- [x] Server sends each player only their `SeatView`, legal actions and `stateVersion`
- [x] Each move committed in one atomic step (state + version + duplicate check), saved in SQLite
- [x] Repeated moves return the original result; out-of-date moves are rejected
- [x] Reconnect, bot takeover, seat reclaim, host migration, online Skip votes, rematch with a bot for an offline friend
- [x] App: friends hub, lobby, online table, banners; verified on the emulator (`docs/audit/online-e2e.md`)
- [x] Tests: player move and bot timeout at the same time, identical retry, privacy check
- [ ] Deployed on the Oracle VM (Caddy + wss) with automatic reconnect: **waiting for your VM**
- [ ] Firebase guest sign-in (dev sign-in for now): **waiting for the app ID**
- [ ] Four-client tests repeated on the deployed server with forced socket drops

## Milestone 6: Social + matchmaking
- [ ] Friends and invites (FCM)
- [ ] Leaderboards
- [ ] Emotes / quick chat
- [ ] Public matchmaking

## Milestone 7: Monetization
- [ ] AdMob: rewarded ads (verified on the server) and interstitials (frequency from Remote Config)
- [ ] Google Play Billing coin packs, with receipts checked on the server
- [ ] Remove Ads purchase
- [ ] Shop for cosmetics
- [ ] Verified: only online wins confirmed by the server earn spendable coins (offline wins never do)

## Milestone 8: Launch
- [ ] Privacy policy
- [ ] Play Data Safety form
- [ ] Store listing (screenshots, description)
- [ ] Production access approved and app released
