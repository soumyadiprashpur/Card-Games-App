# Gap review (2026-12-04, HEAD 3a874a0). Remaining work after the fix round
Overall: engine F1-F14 fixed (F4 device timing still open); app-logic F1-F18/T1-T4 fixed except F12 tests; contracts 1-7 done (some missing widget tests); UI mostly fixed.

## APP-LOGIC
2. F12 tests: replace the hard-coded 950 ms in trick_collection_test.dart:34 with values derived from the providers/constants.
3. N1: retry() (game_controller.dart:212) must call acknowledgeHand() when awaitingHandAck. Pass a real message, not the hint string (:193-197).
4. N2: _describe (:308-311) shows raw exception text. Return a friendly message and debugPrint the details.
5. N3: an error from a failed newMatch sticks to the old match's table. Add clearError() (:143-149).
6. N5: move settle/playWholeMatch into test_helpers.dart (controller_robustness_test.dart:13 imports them from another test file).
7. Optional: until() (robustness :103) should wait on ctrl.idle; add a test for the app.dart lifecycle/route → setPaused wiring; remove or document the write-only statsRecorded (N4).

## UI
8. U8: picker tiles each have their own FittedBox (trump_picker.dart:89). Use one shared scale and a 2-row layout when w<60.
9. U12: the trick-card minimum is 34 (felt_layout.dart:94). Make it ≥40 when portrait height <700; add a test.
10. U22: "Revealed to everyone" probably wraps at maxWidth 150 (trump_slot.dart:396-400, table_screen.dart:460). Shorten or measure it; add a one-line test.
11. U34 leftover magic colours: seat_plate.dart:94, trump_picker.dart:121, table_screen.dart:484/512 (0xD4A84B), bid_controls.dart:50.
12. N7: "East won · 3 pts" (trick_area.dart:378-380) vs "Won by East · 3 pts" (last_trick.dart:62). Use one wording.
13. N8: the portrait header duplicates _HandLine with a different font size (table_header.dart:159-169, 192-203).
14. N9: the TrumpSlot sits inside FittedBox(scaleDown) (trump_slot.dart:545), so text can go below the floor. Add tests at 360x640 and 740x336 (TRUMP ≥13 px, caption ≥12), or give the slot more height.
15. N10: FittedBox labels on the double-prompt buttons (bid_controls.dart:161, 172) and on the felt info/double boxes (table_screen.dart:375-409).
16. N12: the Home dialog says "match in progress will be lost" even for a finished match (home_screen.dart:20).
17. N6: unused helpers southSeventhPrivate/southAuction (ui_states.dart:123, 140).
18. Missing widget tests:
    - ErrorBanner + Retry;
    - Continue/Play again disabled while busy;
    - Home "Continue match" for a finished match whose result is unseen;
    - Reveal button ≥48 and not scaled;
    - side plates vs won piles at 360x640/360x740;
    - bid bubbles, header hand points, Skip present but disabled;
    - hand card width ≥76 at 360x740 and ≈90 at 412;
    - a matchPointText unit test.
    - Also trump_ui_test.dart:229 hard-codes 950 ms.
19. Optional: restrict the trick-8 hold to revealForced (table_screen.dart:54); add the missing textAlign (trump_slot.dart:359-363, 388, 424).

## ENGINE
1. F4: measure Hard timing on the device; lower the defaults if mean >150 ms or max >400 ms.

## DOCS
20. Update the HANDOFF §3/§4 counts; tick CHECKLIST.md:84 after verification.
