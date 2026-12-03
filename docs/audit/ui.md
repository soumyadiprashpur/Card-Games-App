# UI audit (agent report, 2026-12-03). 14 states rendered at 360x740, 412x915, 740x360, 915x412, 740x336, 360x640
Prior device failures:
- Trick-8 "Only you know": NOT reproducible in widgets. The device screenshot shows an empty maroon body, so it was likely an app error or load timing. Re-check with adb logcat.
- Skip clip at 740x360: fixed.
- Landscape confirm clip: fixed.
- East crowding TRUMP at 360: NOT fixed (now the BID badge, see U1).

## High
- U1: East's "BID 16" badge and plate overlap the TRUMP title at 360x740 and 360x640. The side plates also cover the Us/Them won-pile labels.
  - Files: table_screen.dart:284-286, 348-359, 378-390; seat_plate.dart:169-191.
  - Fix: lay out the plates and slot from measured heights, or put the badge inline by the name; add a non-intersection test at 360x740 and 360x640.
- U2: the TRUMP slot overlaps East's trick card at 360 (trick x90-258 vs slot x206-330).
  - Files: table_screen.dart:270-280, 330-337, 378-390.
  - Fix: reserve the slot's column when sizing the trick, or use a bottom row of [trick | slot].
- U3 (HARD REQUIREMENT): the bidder's own trump is tiny and faded. Slot width 32 at 360x740, Opacity 0.6, the suit label FittedBox'd to about 7px; "Only you know" doesn't name the suit; revealed tiles are also tiny.
  - Files: table_screen.dart:276-280; trump_slot.dart:204-226.
  - Fix: slot width at least 44-48 in portrait; private state = dashed gold border plus lock (not opacity); caption with the suit name at 13px or more ("♠ Spades" / "🔒 Only you know"; after reveal "♠ Spades · by West, trick 3"); fixed text sizes.
- U4: the top-bar trump chip FittedBox-shrinks to about 9.5px at 360 (centre column about 118dp).
  - Files: trump_slot.dart:495-506; table_header.dart:115-129.
  - Fix: a full-width row for the chip, or "US"/"THEM" labels; no FittedBox; 12-13px minimum.
- U5: Reveal trump is FittedBox'd in the portrait button row (about 0.8 scale, about 35dp tall, 12px).
  - Files: table_actions.dart:268-287.
  - Fix: give the middle action its own full-width row of 48dp or more above [Last trick]...[Skip] (fixed position), or make Last trick icon-only under 380 wide; never FittedBox a primary button.

## Medium
- U6: the reveal banner (Alignment(0,-0.15)) covers the slot and its flip in portrait, and the trick plus East in landscape.
  - Files: trump_slot.dart:557-560.
  - Fix: anchor it near the top of the felt (about -0.55).
- U7: on trick 8, the forced-7th banner and flip are lost because the result overlay replaces the table.
  - Files: table_screen.dart:52-66; trump_slot.dart:534-545.
  - Fix: delay the result until the banner is done (about 1.5 s) when revealTrick==8, and highlight the reveal line in the result.
- U8: picker captions drop to 9-10px in landscape; Diamonds renders smaller (per-tile FittedBox).
  - Files: trump_picker.dart:92-128, 143-147.
  - Fix: one shared scale; shorter captions at 12px or more; 2 rows if w<60.
- U9: the landscape "Trick 1 of / 8" wraps in the 176dp side panel.
  - Files: table_actions.dart:103-111.
  - Fix: its own line, or "Trick 1/8" with maxLines 1.
- U10: the portrait header contract gets an ellipsis ("Partner bid 22 ×4 → 26").
  - Files: table_header.dart:67-77; table_text.dart:56-73.
  - Fix: a wider centre (see U4), or shorter text / 13px over 2 lines.
- U11: unplayable cards at opacity 0.45 are muddy (about 3:1 contrast).
  - Files: playing_card.dart:207.
  - Fix: about 0.6 opacity plus grey, or a scrim over the bottom half.
- U12: at 360x640 trick cards are about 30dp (rank about 9px) and the plates overlap the piles.
  - Files: table_screen.dart:268-275.
  - Fix: minimum card width about 40dp when portrait height <700; move the won piles.

## Low
- U13: capital "You" mid-sentence: "played by You", "Won by You", "by You", "Pair shown by You".
  - Files: table_text.dart:96; last_trick.dart:70, 85-86; result_panels.dart:73.
  - Fix: a seatRef() helper returning "you".
- U14: "won 1 tricks" in the semantics (last_trick.dart:149).
- U15: Rules screen suit symbols lack ︎ (info_screens.dart:27).
- U16: won-pile tap target about 30x33 (last_trick.dart:117, 147-186). Fix: at least 48.
- U17: landscape stepper buttons are 40dp (bid_controls.dart:30, 51). Fix: max(44, h-4).
- U18: dialog TextButtons are 40dp. Fix: textButtonTheme minimumSize Size(64, 44) (theme.dart:76-78).
- U19: the portrait play-button row SizedBox(46) clips 48dp tap targets (table_actions.dart:269-270).
- U20: the landscape prompts drop "trump" ("Play a Hearts card.", "No Clubs. Discard or reveal.") (table_actions.dart:44-46, 51).
- U21: the caption flips before the face does (trump_slot.dart:303-317, 366-379). Fix: swap at flip >= 0.5.
- U22: "Revealed to everyone" wraps in the portrait caption (trump_slot.dart:283-290, 418-419). Fix: shorten or widen to about 150.
- U23: a revealed 7th card shows both in the hand and in the slot (trump_slot.dart:181-184). Fix: suit tile plus "(7th card: J♥, in hand)".
- U24: in the portrait forced-7th state the hand row is empty (about 130dp) and the card sits in the small slot (hand_view.dart:100). Fix: show the 7th card in the hand row too, or enlarge the slot.
- U25: "Match point!" ignores doubled stakes and doesn't say which team (table_header.dart:17-18).

## Nits
- U26: "YOUR TURN" plus "Your turn: hold 17..." duplicated (table_actions.dart:17-20).
- U27: inconsistent prompt punctuation (table_actions.dart:31-57).
- U28: picker wording differs between portrait and landscape (trump_picker.dart:54-59).
- U29: ASCII "-" vs "−" (result_panels.dart:78).
- U30: chip wording for Joker: "No trump 👁" vs "👁 everyone" (trump_slot.dart:487-489).
- U31: card semantics say "J of hearts". Fix: "Jack of Hearts" (playing_card.dart:202).
- U32: seat semantics omit the card count, dealer and bidder (seat_plate.dart:226-229).
- U33: dead code: trump_picker.dart:117 unreachable branch; seat_plate.dart:161 ' + 7th'; table_actions.dart:63 'Hand over'.
- U34: duplicates and magic values:
  - playing_card _red/_black vs Royal colours;
  - trick_area.dart:164-171 hard-coded colours;
  - 0xFFCDBF9F in 3 files and 0x99E9C46A in 4;
  - slot mapping duplicated in table_screen:236-254 and last_trick:15-25;
  - _Felt magic numbers;
  - odd re-exports at trump_picker:11 and table_screen:22.
  - Fix: Royal.cardBorder/goldGlow, a shared seatSlot(), named constants.

## Verified OK
- D1 states and captions; chip states; banner text; confirm text; trump markers.
- The double prompt; "Waiting for…"; "1 card"; picker confirm.
- Hand 2x4 at about 77-90dp.
- No overflow exceptions at 6 sizes.
