# Plan: "29" Card Game — Professional Android App (Flutter)

> **Update (2026-12-03): the rules are now v2.0.** After trying the app, you changed the rules and the design:
> - bidding is a **duel with a hold**
> - the bidder chooses trump from **6 options** (♠ ♥ ♦ ♣, Joker, 7th card) as a secret choice
> - there's a **Skip** rule
> - the score is shown with **two sixes per team**
> - the app has a **royal maroon & gold** design in portrait and landscape
>
> Where this plan describes the old auction (in turn, a pass is final) or the old hidden trump (one of the bidder's 4 cards placed face down), `docs/RULES.md` v2.0 replaces it. The change plan is in `docs/PLAN-v2-changes.md`. Everything else below still applies.

## Context
You want to build a professional-quality Android app for the card game **29**. The project folder `c:\Users\soumy\Desktop\CardGame` contains only this plan so far. The app should later grow into a platform for more card games, so the rules engine is designed so other games can be added.

This is revision 5, after a fourth review. It adds two final rule clarifications:
- a forced reveal takes priority over the optional reveal
- `mustPlayTrump` clears after the caller's next card

It also rewords the simulation and thrown-in hand checks.

Two small additions came from the final review (5.1):
- an explicit rule for who wins a trick
- a privacy test reworded to cover private hand cards, so the revealed trump card can be public, and the face-down card before the reveal visible only to the bidder

Revision 4 made these corrections:
- defines exactly what calling for a reveal does to the current turn
- keeps the last hand's result in the saved state, so the Hand Result screen still appears after a restart
- fixes match length at ±6 everywhere
- aligns the online duplicate-move and privacy tests with the protocol

**Decisions so far:** Flutter (Android first) · one shared Dart rules engine for the app and the server · offline first · modes: offline vs bots → private rooms → public matchmaking · ads + **cosmetic** coins · the launch ruleset below.

---

## 1. Launch ruleset: "29 Classic" (v1.3)
This will be saved as `docs/RULES.md` and is the single source of truth for the engine, the bots, the tutorial and online play. **Step 0 is to check it with 2–3 people who regularly play your version.** Items marked ⚠ are defaults I chose that still need their confirmation.

**Setup**
- 4 players in fixed teams; partners sit opposite each other. 32 cards: 7, 8, 9, 10, J, Q, K, A in each suit.
- Card order (high to low): J, 9, A, 10, K, Q, 8, 7. Points: J=3, 9=2, A=1, 10=1, all others 0. Total = 28. There is no last-trick bonus.
- **Direction is anticlockwise** for dealing, bidding, doubling and play.

**Deal and auction**
- The dealer deals 4 cards to each player.
- The player on the dealer's right bids first, and turns go anticlockwise. On your turn you either **bid** higher than the current bid (16–28; the first bid must be at least 16) or **pass**.
- **A pass is final, including a pass made before anyone has bid.** Players who have passed are skipped for the rest of the auction.
- **The auction ends** when there is a bid and the other three players have all passed. The highest bidder wins the contract. For example, Pass → Bid 16 → Pass → Pass gives the contract to the 16 bidder. A bid of 28 also ends the auction straight away.
- **All four pass:** the hand is thrown in with no score, and the next hand starts (see Hand transitions). ⚠

**Hidden trump**
- The contract winner picks one card from their own 4 cards and places it face down. Its suit is trump. It is one of the 32 cards in play, so the bidder plays with 7 cards in hand plus this face-down card.
- Until trump is revealed, the bidder may not play the face-down card. The forced-reveal rule below is the only exception.

**Doubling** (after trump is chosen, before the second deal)
1. The two opponents are asked in anticlockwise order, starting with the one on the bidder's right. Each chooses **Double** or **No double**. As soon as one doubles, the other is not asked. If both say No double, the multiplier is ×1 and the second deal follows.
2. If doubled, the bidding team answers: first the **bidder**, then the **bidder's partner**. Each chooses **Redouble** or **No redouble**. The first Redouble sets ×4. If both say No redouble, the multiplier stays ×2.

**Second deal and play**
- The dealer deals 4 more cards to each player. The player on the **bidder's** right (`next(bidder)`) leads the first trick, so the bidder who set the trump plays last in the first trick. Whoever wins a trick leads the next one.
- Players must follow the led suit if they can.
- **Who wins a trick:** the highest card of the led suit wins, unless an active trump was played. Trump is active once revealed, under the mid-trick rule below. If an active trump was played, the highest trump wins. A card that is neither of the led suit nor an active trump can never win, even an off-suit Jack: hearts led, 7♥ beats J♠ played as a discard.
- **Optional reveal:** a player who can't follow suit may either discard any card or call for trump to be revealed.
- **Calling for a reveal** (`CallReveal`) is a separate action that does not use up the caller's turn:
  1. Trump is revealed. The bidder shows the face-down card and puts it back into their hand.
  2. **The caller stays on turn.** Their next card **must be a trump if they now hold one.** If the caller is the bidder, this includes the face-down card that just went back into their hand. If the caller has no trump, they may play any card.
  3. A non-trump card played by a caller who holds a trump is rejected.
  4. **This restriction (`mustPlayTrump`) applies only to the caller's next card.** It clears as soon as that card is accepted and has no effect on later tricks.
  - Only the player on turn may call. They may call only if they can't follow suit and trump is still hidden.
- **Forced reveal:** if the bidder must play and the face-down card is their only legal card, they must reveal it and play it. This applies whether they are leading or following. Two cases trigger it:
  - their only card of the led suit is the face-down card, or
  - the face-down card is the only card they have left.
- **A forced reveal takes priority over the optional reveal.** Example: spades are led and the bidder's only spade is the face-down card. The bidder's **only** legal action is to reveal and play that spade. They may not discard another card, and `CallReveal` is not offered, because they can follow suit with the face-down card.
- **Trump is therefore always revealed by trick 8 at the latest.** No hand can get stuck, and a hand never ends with trump still hidden.
- Before trump is revealed, the trump suit has no special power. Once revealed, trumps beat all other suits. ⚠ A reveal partway through a trick applies to the whole trick, including trump-suit cards already played to it.

**Marriage (pair)**
- A player holding both the K and Q of trump in hand may claim the pair on their own turn at any time after trump is revealed, once per hand.
- If the bidding team claims it, their target drops by 4. If the opponents claim it, the target rises by 4. The target always stays between 16 and 28.

**Scoring and match end**
- If the bidding team's card points are at or above the (adjusted) target, they score +1 × multiplier. Otherwise they score −1 × multiplier. The opponents' score does not change.
- A team wins the match as soon as its score reaches +6 or more, and loses as soon as it reaches −6 or less. A jump from +5 to +7 also ends the match. **The ±6 finish is fixed. The first APK has no match-length setting.**

**Hand transitions**
- After a scored hand that does not end the match, or after a thrown-in hand, the **deal passes to the player on the current dealer's right**. A new deck is shuffled and the next hand begins at the first deal. ⚠ The thrown-in case also passes the deal.
- The engine keeps a **`lastHandResult`** in the state: hand number, contract, bidder, multiplier, adjusted target, card points for each team, whether a marriage was claimed and by whom, score change, new scores, or "thrown in". It stays in the state after the next deal starts, until the following hand ends.
- Once the match has ended (`matchEnd`), no more actions are accepted.

**Deferred (off at launch):** single-hand call, redeal of hands with no points, the ditto/equal-bid auction, the "7th card" trump variant.

**Worked examples:** `docs/RULES.md` will include one fully dealt hand for each case below. **Each becomes a fixed (golden) test.**
- **Auction:** all four pass → thrown in and deal passes; Pass → 16 → Pass → Pass → contract to the 16 bidder; a normal contested auction; a bid of 28 ending it immediately.
- **Doubling:** both opponents say No double; the first opponent doubles; the second opponent doubles; bidder redoubles; bidder declines and partner redoubles; both decline (stays ×2).
- **Play:** **an off-suit Jack losing to a lower card of the led suit** (trump hidden or not trump); a trick won by a low active trump over high cards of the led suit; optional discard vs calling for reveal; the caller forced to play trump; **a non-trump card from a caller who holds trump is rejected**; **the bidder calls, and the face-down card returned to their hand is their only trump, so they must play it**; a caller with no trump after the reveal plays any card; bidder forced to reveal when following suit (**no discard and no `CallReveal` offered**); **`mustPlayTrump` cleared after the caller's card, so the caller is free on the next trick**; **bidder forced to reveal while leading the 8th trick with only the face-down card left**; a reveal partway through a trick.
- **Marriage and limits:** marriage for the bidding team; marriage for the opponents; the 16 and 28 target limits.
- **Scoring and match end:** a +5→+7 match end; moving on to the next hand after a scored hand, with the correct `lastHandResult` kept.

---

## 2. Repository structure
```
CardGame/
├── PLAN.md
├── docs/RULES.md            # launch ruleset + worked examples
├── packages/engine_29/      # pure Dart engine, no Flutter imports
├── app/                     # Flutter Android app
└── server/                  # Dart game server (added in Milestone 5)
```

## 3. Engine: `packages/engine_29`
- **Models:** `Card`, `Suit`, `Rank`, `Deck`.
- **State:** an immutable `MatchState` with these phases:
  - `deal1 → auction → trumpSelect → doubleOpp → doubleBidTeam → deal2 → play → handEnd`, after which play returns to `deal1` or goes to `matchEnd`.
  - A thrown-in auction goes `auction → handEnd(thrownIn) → deal1`.
  - The state stores `matchSeed`, `handNumber`, the **actual shuffled deck for the current hand**, the dealer seat, `lastHandResult`, a `mustPlayTrump` flag set after `CallReveal`, and `stateVersion`, which increases by 1 for every accepted action.
- **Shuffling:** the shuffle for hand *n* comes from `(matchSeed, n)`. The resulting deck is still stored in the state, so a saved game never has to replay random number generation to get it back.
- **Actions:** `Bid`, `Pass`, `ChooseTrump`, `Double`, `NoDouble`, `Redouble`, `NoRedouble`, `PlayCard`, `CallReveal`, `ClaimPair`. A forced reveal happens inside `PlayCard` on the face-down card. Each action carries a unique `actionId` and the `expectedVersion` it was made against. Dealing and moving to the next hand are automatic steps inside the engine, so there are no player actions for them.
- **Core API:**
  - `apply(state, action)` returns either the new state or a rejection reason.
  - `legalActions(state, seat)` lists what that seat may do now. It is never empty for the seat whose turn it is.
  - `viewFor(state, seat)` returns a `SeatView` with only what that seat may know: its own hand, played cards, the bids, the doubling choices, whether trump has been revealed, and the trump suit only if this seat is the bidder or trump has been revealed. Once revealed, the trump card itself is public to every seat, even while it is still unplayed in the bidder's hand.
- **Serialization:** `MatchState` and the action log can both be encoded to and decoded from JSON.
- **Bots** get only `(SeatView, legalActions, Random)` and never the full state. A bot's `Random` comes from `(matchSeed, stateVersion, seat)`, so every bot decision can be reproduced exactly after a resume.
  - `RandomBot`: picks uniformly at random. Used only for simulation tests.
  - **Easy:** makes sensible legal moves.
  - **Medium:** bids from estimated hand strength, keeps track of played cards, plays with its partner in mind.
  - **Hard (M3):** samples possible hidden hands that fit the view and picks moves by Monte-Carlo simulation.

## 4. App: `app/`
- **Packages:** Riverpod (state), go_router (navigation), Isar (local storage). The first table is built from standard Flutter widgets with implicit animations.
- **First launch** opens straight into guest play, with no login and no network needed.
- **Deterministic save and resume:**
  - In a single local transaction, the app appends the move to the action log and writes the resulting `MatchState` snapshot. **Only after that transaction commits** does the UI show the move as accepted.
  - Bot turns are scheduled from the saved state, and each bot move is saved the same way.
  - When the app restarts, it loads the latest snapshot and continues from there.
- **Screens:** Home → Play vs Bots (bot difficulty only; the match is always to ±6) → Table → Hand result → Match result. Also Rules, Settings and Stats.
- **Hand Result after a restart:**
  - The saved record holds the `MatchState`, which includes `lastHandResult`, plus `acknowledgedHand`.
  - When `lastHandResult.handNumber > acknowledgedHand`, the app shows the Hand Result screen and **schedules no bot turn**.
  - Tapping Continue saves `acknowledgedHand`. Only then does the next bot turn run.
  - If the app is closed on this screen, the same screen comes back when it reopens.
- **Offline results** count toward **local stats only** (wins, streaks, records). Offline play never earns spendable coins.
- **Later polish (M3):** sound and haptics, themes, interactive tutorial built from the RULES.md examples, last-trick viewer, hints, Bengali/Hindi/English, large-card and colour-blind modes.

## 5. Online (Milestones 5–6)
- **Private rooms first** (6-digit code; invite link through Android share). Public matchmaking comes later.
- **The server is the authority:** a Dart server (`shelf` + WebSockets) that imports `engine_29`.
  - **Privacy:** the full `MatchState` and the raw action log stay on the server. A client only ever receives its own `SeatView`, its `legalActions` and the `stateVersion`.
  - **Atomic commit:** applying a move writes three things in **one** compare-and-set transaction: the new state, the new version, and the result recorded for that `actionId` (used to recognise repeats). This uses a Redis Lua script/MULTI, or a Firestore transaction, and only succeeds if the stored version still equals `expectedVersion`. So two server instances, or a player and a bot timeout, can never both be accepted against the same version.
  - **Duplicates and stale moves:** a repeated `actionId` (an identical retry) is **not an error and is not applied again**. The server returns the original stored outcome, accepted or rejected, along with the current `SeatView`. A move with an out-of-date `expectedVersion` is rejected, and the client is sent its current `SeatView`.
  - **Reconnecting:** the client signs in again with its Firebase ID token and receives its `SeatView` and `stateVersion`.
  - **Seat takeover:** after a turn timeout (e.g. 30 s) or a disconnect lasting more than about 60 s, a bot plays that seat. Bot moves go through the same atomic commit. The original player takes the seat back at the next trick boundary by reconnecting with the same uid.
  - **Hosting:** Cloud Run, with a long request timeout. Room state is not kept in server memory, so a client whose socket drops can automatically reconnect and resync on a different instance.
- **Firebase:** Auth (guest → link Google/phone), Firestore (profiles, stats, friends, cosmetic inventory), Cloud Functions (coin balance changes, purchase/ad checks), FCM (room invites), Crashlytics, Analytics, Remote Config.

## 6. Monetization (cosmetic only at launch)
- **Earning coins** happens only through server-side records:
  - wins in online matches that the server has verified
  - the daily bonus, recorded by a Cloud Function
  - rewarded ads, confirmed through AdMob's server-side verification
  - purchases through Google Play Billing, with the receipt checked on the server

  Offline wins never earn coins, so the server never has to trust a result reported by the phone.
- **Spending coins:** only on card backs, table themes and avatars.
- **No coin entry fees, winner pots or house cut** at launch. These wait for a later review covering Google Play's gambling and prize policies, its virtual-currency billing rules, and the laws in each country you launch in.
- **AdMob:** rewarded ads, plus interstitial ads between matches with their frequency set in Remote Config. A one-time "Remove Ads" purchase.

## 7. Roadmap
| # | Milestone | Done when |
|---|-----------|-----------|
| 0 | **Setup + rules sign-off** | Flutter and Android Studio installed. `flutter doctor` passes the Android checks. The sample app runs on a device. `docs/RULES.md` confirmed by 2–3 regular players. **Permanent application ID chosen** (e.g. `com.<yourname>.twentynine`). It can't be changed after the first Play upload. |
| 1 | **Engine** | Starts only after `docs/RULES.md` v1.3 (including the reveal rule, `lastHandResult` and the fixed ±6) has been confirmed by regular players. Done when `engine_29` is complete and all golden, transition and simulation tests pass. |
| 2 | **Offline APK** | A complete match against Easy/Medium bots works in airplane mode, with guest start and deterministic save/resume. A **debug APK** is shared directly with testers. |
| 2b | **Signed Play build + closed testing** | Play Console account created. Upload keystore made and backed up, with Play App Signing enabled. Release signing configured in Gradle. **Signed release app bundle (`flutter build appbundle --release`)** uploaded to the closed track. If the account is an eligible new personal account, at least **12 testers stay opted in for 14 days in a row**, which is required before applying for production access. |
| 3 | **Polish** | Sound, themes, tutorial, localization, Hard bot, stats. |
| 4 | **Accounts + cosmetics** | Firebase auth, profiles, server-side coins, daily bonus, Crashlytics. |
| 5 | **Private rooms** | Online games through a room code, with atomic commits, reconnects, bot takeover and seat reclaim. |
| 6 | **Social + matchmaking** | Friends, invites, leaderboards, emotes, then public matchmaking. |
| 7 | **Monetization** | AdMob (with server-side verification for rewarded ads), Play Billing, Remove Ads, shop. |
| 8 | **Launch** | Privacy policy, Data Safety form, production release. |

## 8. Verification
- **Golden tests:** one test per worked example in `docs/RULES.md`, each checking the exact state and score.
- **Transition tests:**
  - every way the auction can end, including a pass before the first bid
  - every doubling path
  - a thrown-in hand (all four pass) moving to the next deal: **neither team's score changes** and the dealer moves right
  - a scored hand moving to the next deal
  - `matchEnd` rejecting all actions
- **Legal-action tests:** in every phase, check exactly which actions are allowed and which are rejected. The seat whose turn it is must always have at least one legal action, including the bidder with only the face-down card left. After `CallReveal`, the same seat is still on turn and only trumps are legal if it holds one. A stale `expectedVersion` is rejected.
- **Information-leak test:** given the same `SeatView` and RNG seed, a bot's decision must not change when the opponents' hidden cards are shuffled.
- **Simulation:** 10,000 seeded games between bots.
  - Every hand: no invalid or stuck states.
  - **Hands that finish all 8 tricks:** card points add up to exactly 28, and trump has been revealed.
  - **Thrown-in hands:** scores unchanged, dealer moved right.
  - Every match ends.
- **Resume test:** kill a match at random action numbers, then reload the snapshot and play on. The final state must be **identical** to a run with no restart, including bot moves.
- **App:** `flutter test`, then on a real device in airplane mode: full match, kill the app from recent apps, reopen, the match continues from the same position. **Also close the app while the Hand Result screen is showing.** On reopening, the same result must appear, and no bot move may happen until Continue is tapped.
- **Online (M5):**
  - 4 clients against the local server, with disconnects, duplicate sends, and bot takeover and reclaim
  - **a player's move and a bot timeout arriving at the same time for the same version; exactly one is accepted**
  - **an identical retry** (same `actionId`) returns the original outcome, and `stateVersion` and the action log are unchanged, so the move is not applied twice
  - **privacy check (private hand cards):** no message to a client contains another seat's **private hand cards**, meaning cards still held and not shown to the table. Before the reveal, a non-bidder never receives the trump suit or the face-down card's identity. **These are public and allowed:** played cards, and the trump card once revealed, even while it is still unplayed in the bidder's hand. **Only the bidder may see** the face-down card before the reveal. It is private to the bidder, not public.
  - the same scenarios repeated on Cloud Run with forced socket drops
- **Release (M2b):** the signed app bundle installs from the closed-track opt-in link.

## 9. Next step after approval
1. Update `CardGame/PLAN.md` with this plan and create `docs/RULES.md` with the v1.3 ruleset and worked examples.
2. Milestone 0: walk you through installing Flutter and Android Studio, getting `flutter doctor` to pass, and choosing the application ID.
