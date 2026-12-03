# Device verification of 2031338 (2026-12-04; emulator Pixel_API_36)
Evidence folder: app/build/deviceqa-verify-20261203-235859/ (git-ignored).

**Results:**
- Acceptance checks: 8 PASS, 1 false FAIL. The script times the forced-seventh check from the save, but the UI is still animating trick 8 when it checks.
- Hard requirement passes at all sizes: the bidder's trump is named, with "Only you know" / "Revealed to everyone" and the chip.
- No crashes.
- Hard bot moves 772–937 ms apart, which includes the 800 ms delay; decisions take ≤140 ms beyond it.
- Kill and restart resumes the identical state.
- **F4 (device timing) is closed.**

## Issues
1. HIGH, landscape 915x412/740x336: Pass is hidden below the fold in the bid rail; Hold is cut off.
   - Files: bid_controls, felt_layout, table_screen.
   - Fix: one compact row ([−] 17 [+] | Hold | Pass); drop the caption in short layouts.
2. HIGH, landscape: the Last trick dialog clips its cards and summary.
   - File: last_trick.dart.
   - Fix: a row of 4 small cards with the summary beside them, or scrollable content.
3. MED, 740x336: the status / "YOUR TURN" text sits hidden behind the Reveal button.
   - Files: table_actions, felt_layout.
   - Fix: reserve space for the status, or move Reveal into the Last/Skip row.
4. MED, 360x640: East's trick card overlaps the TRUMP slot; "Only you know" wraps.
   - Files: felt_layout, trump_slot, trick_area.
   - Fix: the trick rect must never intersect the slot.
5. MED, 360x640: the double prompt covers the TRUMP slot.
   - Files: bid_controls / felt_layout.
6. MED, 740x336: the double prompt overlaps the slot; its text is about 10 sp and its buttons are short.
   - Fix: put the double choice in the right action rail in landscape.
7. MED functional: the trump-picker selection is lost on rotation.
   - File: trump_picker.dart.
   - Fix: lift the state, or use a stable key.
8. LOW-MED: reveal banners cover trick cards and seats (never the slot).
   - Fix: anchor in an empty band, or at the top of the landscape rail; narrower or semi-transparent.
9. LOW-MED: dark ♠ on maroon/gold in the 7th-card banner, the "7th card Q♠" caption and the hand-result title.
   - Files: table_text, result_panels.
   - Fix: ivory chip or ivory glyph.
10. LOW: West's card-count badge is clipped at the left edge in portrait (seat_plate.dart).
11. LOW: the landscape header shows "Us 0 | US 0" / "THEM 0 | Them 0", which is confusing; "Hand 1 · Easy bo…" is truncated at 740x336.
    - Files: table_header, six_score.
12. LOW: landscape Home has buttons below the fold. Fix: two columns, or a smaller logo (home_screen.dart).
13. LOW: picker at 740x336: privacy hint dropped; the selected tile touches the title; Diamonds smaller (trump_picker.dart).
14. LOW: picker portrait: large empty band; the 7th/Joker tiles are smaller than the suits.
15. LOW: Joker reveal in landscape: the chip flips to public about 400 ms before the slot or banner (trump_slot/table_header).
16. LOW: the forced 7th card shows both in the hand row and in the slot (hand_view, trump_slot). Fix: show it in one place, or label it.
17. LOW: the selected Settings segment has low contrast. Fix: gold fill with dark text (info_screens.dart).
18. LOW: Rules in landscape has very long lines. Fix: max width about 720 (info_screens.dart).
19. LOW: captions wrap in landscape ("Revealed to everyone", "Only East knows", an orphaned "8") (trump_slot.dart).
20. LOW: portrait action buttons nearly touch the hand cards. Fix: 8 dp spacing (table_actions, hand_view).
21. LOW: inactive sixes and the "×0 Us/Them" pile labels have low contrast (six_score, table_screen).
22. LOW: trick-to-trick pace is about 1.75 s, because the bot delay waits for the collection. Fix: overlap them (game_controller.dart, APP-LOGIC).
23. INFO: the debug cold start takes 5-6 s; re-measure on a release build.
24. INFO: final-checks.ps1 needs PS7 or the patched helpers; the forced-seventh check should wait for the Continue UI.
