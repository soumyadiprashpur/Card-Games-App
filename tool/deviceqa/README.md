# Device QA kit (Android emulator acceptance checks)

PowerShell scripts that load saved positions into the debug "29" app on an
emulator and check the real UI through `uiautomator` dumps, screenshots and the
saved `match.json`. They run on Windows PowerShell 5.1 and later.

The kit lives at the repo root, outside `app/` and `packages/`, so
`flutter test` and `flutter analyze` in `app/` never pick it up.

| File | Purpose |
|---|---|
| `final-checks.ps1` | The full acceptance run (see below). |
| `device-helpers.ps1` | Shared helpers: adb lookup, fixture loading, UI dump/tap, backup/restore. |
| `v.ps1` | Helpers for manual sessions (dot-source it). |
| `drive.ps1` | Plays the current match forward (simple moves) until a result screen. |
| `measure.ps1` | Makes one human move and logs each saved bot move with timestamps (pacing). |
| `fixtures/qa-*.json` | Saved positions (the `match.json` format, `format: 2`). |
| `device-fixtures.dart` | Generator for most fixtures (see "Fixtures"). |

## What `final-checks.ps1` checks

1. **private-and-layout**: bidder's private trump (Spades) shows "Only you know",
   never "Revealed to all"; YOUR TURN, Last trick, Skip and the Follow prompt
   are visible. Card widths are measured in dp, in portrait, landscape and three
   small screens.
2. **picker-and-commit**: trump picker (Choose trump, 7th card, Joker, four suits)
   in portrait and landscape; picking Hearts and tapping "Make ... Hearts trump"
   saves `trumpChoice = hearts`.
3. **hidden-and-human-reveal**: a non-bidder sees "Trump: hidden" and no private
   caption. Reveal trump opens the confirm dialog ("Everyone will see it"), then
   the slot shows "Revealed to all", "by you", "trick<NBSP>1" and the
   must-play prompt. The state saves `trumpRevealed` and `mustPlayTrump`.
4. **hard-isolate-offline-and-resume**: with airplane mode on, Hard bots answer
   a bid. A force-stop and restart resumes at the same `stateVersion`.
5. **bot-reveal-timing**: a bot (West) calls for the trump. A 21 s screen
   recording is saved, the slot shows "Revealed to all", "by West",
   "trick<NBSP>6", and the reveal details are saved.
6. **joker-reveal**: revealing a Joker contract shows "No trump" and saves
   `trumpChoice = joker` with no suit.
7. **forced-seventh-trick-8**: playing the face-down 7th card at trick 8
   records the forced reveal in `lastHandResult`. The check then waits up to
   12 s for the result panel's **Continue** button (the hand is saved before
   the trick-collect animation ends) and checks that the next hand does not show
   behind the result.
8. **last-trick-and-skip**: the Last trick dialog opens. Skip scores hand 1.
9. **hold-and-difficulty-picker**: "Hold 17" in a bid duel. Home, then New match
   vs bots, shows only Easy and Hard (no Medium).

The checks match the current UI wording in `app/lib` (for example
`revealedToAllText` / `onlyYouKnowText` in `trump_slot.dart`, and the
`' ·\u00A0trick\u00A0N'` suffix in `table_text.dart`). When the wording
changes, update the strings in `final-checks.ps1`. Trick numbers follow a
no-break space (U+00A0), and the script builds those strings with `$NBSP`.

### Safety: your data and device settings

Before it changes anything, the run:
- saves the current `wm size` / `wm density` overrides, the rotation settings
  (`wm user-rotation`, `user_rotation`, `accelerometer_rotation`) and airplane
  mode;
- force-stops the app and pulls `files/match.json` and `files/stats.json`
  (binary-safe) into the output folder as `backup-*.json`. A file that does not
  exist is recorded as absent. If the backup fails, the run stops before any
  change (exit code 2).

At the end, in a `finally` block that also runs after errors or Ctrl+C, the run:
- restores the size and density overrides (or resets them), the rotation
  settings and airplane mode;
- pushes the backups back (or deletes files that did not exist before) and
  pulls them again to compare SHA-256 hashes. Any mismatch is reported as
  `FAIL restore`, and the backups stay in the output folder;
- relaunches the app.

## Prerequisites

- An emulator is running and shows up in `adb devices` (default serial
  `emulator-5554`, AVD `Pixel_API_36`, 1080x2400).
- The debug APK is installed (package `com.example.twentynine`). `run-as`
  needs a debug build:
  ```powershell
  cd app; flutter build apk --debug
  adb -s emulator-5554 install -r build\app\outputs\flutter-apk\app-debug.apk
  ```
  Open the app once so that its `files/` folder exists.
- adb is found in `$env:ANDROID_HOME`, then `$env:ANDROID_SDK_ROOT`, then
  `$env:LOCALAPPDATA\Android\Sdk`, then `C:\Users\soumy\AppData\Local\Android\Sdk`,
  then `adb` on PATH. Each SDK location is searched under `platform-tools\adb.exe`.

## How to run

Run from the repo root:
```powershell
powershell -ExecutionPolicy Bypass -File tool/deviceqa/final-checks.ps1
powershell -ExecutionPolicy Bypass -File tool/deviceqa/final-checks.ps1 -Out C:\temp\qa1 -Serial emulator-5556
powershell -ExecutionPolicy Bypass -File tool/deviceqa/final-checks.ps1 -Only joker-reveal,last-trick-and-skip
```
- `-Out`: the output folder. The default is `app/build/deviceqa-out/<yyyyMMdd-HHmmss>/`,
  which git ignores. It receives the screenshots (`*.png`), UI dumps (`*.xml`),
  the bot-reveal video (`final-bot-reveal.mp4`), `backup-*.json`,
  `restored-*.json`, `run.log` (transcript) and `summary.txt`.
- `-Serial`: the adb device. The default is `emulator-5554`. You can also set
  `$env:DEVICEQA_SERIAL`.
- `-Only`: run only the named checks. Backup and restore still run.
- Exit code: 0 if everything passed, 1 if any check or the restore failed,
  2 if the run stopped before making changes.
- A full run takes about 4 minutes. Each scenario waits 11 s after launch.

### Manual sessions, drive and measure

```powershell
. .\tool\deviceqa\v.ps1          # optional first: $Serial='...'; $Out='...'
Begin-Session                    # backs up match/stats + settings
Fixture qa-matchpoint            # load fixtures\qa-matchpoint.json and open the app
Labels                           # list visible text/content-desc with bounds
TapL 'Continue'; TapP 'Make*trump*'; Shot 'name'; Landscape; Small 'p'; Full
End-Session                      # restores data (hash-checked) and settings
```
`drive.ps1` and `measure.ps1` take `-Serial` and `-Out`. They do **not** back
up or restore anything, so use them between `Begin-Session` and
`End-Session`. They expect a full-size portrait screen, because hand cards are
found below y = 1550 px.

## Small screen sizes

Use `wm size` overrides at the emulator's density (420 dpi):
- `adb shell wm size 945x1680`: 360x640 dp (portrait), 640x360 dp in landscape.
- `adb shell wm size 882x1943`: 336x740 dp, used as **740x336 dp landscape**.
- `adb shell wm size reset`: full size again. `final-checks.ps1` always resets it.

## Fixtures

A fixture is a full `match.json`:
`{format: 2, state, log, acknowledgedHand, difficulty, humanSeat, statsRecorded}`.
`Load-Fixture <name>` force-stops the app, copies `fixtures/<name>.json` to
`files/match.json` through `/data/local/tmp` and `run-as`, then relaunches.

`device-fixtures.dart` generates 11 of the fixtures deterministically from the
engine: picker, private-spades, public-hearts, joker, forced-seventh,
hard-opening, hold-duel, hard-auction, easy-auction, skip and bot-reveal. Its
output matches the committed files byte for byte. Run it from the repo root
with the engine package's package config. Run `cd packages/engine_29; dart pub get`
once first if `.dart_tool` is missing:
```powershell
C:\src\flutter\bin\dart --packages=packages/engine_29/.dart_tool/package_config.json tool/deviceqa/device-fixtures.dart tool/deviceqa/fixtures
```
(`dart run` does not work here, because it looks for the package config next
to the script.) The script is not under any package's `test/` folder, so
`flutter test` never runs it.

`qa-matchpoint.json` (hand 1 play, scores 0-5) and `qa-audit2-double.json`
(double phase after Hearts) were made by hand by editing generated JSON. They
are used in manual sessions.

To add a fixture:
1. Prefer adding a `write(dir, 'qa-<name>', <position>)` line to `main()` in
   `device-fixtures.dart`. Use `auction`, `deal`, `search` and `act` to reach
   the position, then rerun the generator. You can also save a JSON file by
   hand. Keep `format: 2`, `humanSeat: 0`, `acknowledgedHand: 0` and
   `statsRecorded: false`.
2. Put the file in `fixtures/`. Never commit real player backups.
3. Add a `Check '<name>' { $u = Scenario 'qa-<name>' '<shot>'; Visible $u @(...) ... }`
   block to `final-checks.ps1`. Use `Wait-State` to wait for saved state and
   `Wait-Ui` to wait for UI text instead of fixed sleeps.

## Known issue: emulator gfxstream crash

The emulator sometimes crashes in the gfxstream / host GPU renderer during
heavy screencap, screenrecord or rotation loops. The window closes or adb
reports `device offline`. If that happens:
- cold-boot the AVD with software or SwiftShader rendering, for example
  `emulator -avd Pixel_API_36 -gpu swiftshader_indirect -no-snapshot-load`
  (or set Graphics: Software in the AVD settings);
- then check that the data came back. If the run died before its `finally`
  block, push `backup-match.json` / `backup-stats.json` from the output folder
  by hand:
  `adb push backup-match.json /data/local/tmp/x.json; adb shell run-as com.example.twentynine cp /data/local/tmp/x.json files/match.json`
  Also run `adb shell wm size reset`, `adb shell wm density reset` and
  `adb shell wm user-rotation free`.
