# 29 Classic — Ruleset v2.0

This document is the **single source of truth** for the engine (`packages/engine_29`), the bots, the tutorial and online play. If the code and this document disagree, the code is wrong. Every example in §11 becomes a fixed (golden) test.

Items marked **⚠** are defaults that still need confirmation from regular players (see §12).

**Changes from v1.3 (requested 2026-12-03):** the auction is a **duel with a hold right** (§4); trump is chosen from **6 options** (♠ ♥ ♦ ♣, Joker, 7th card) as a **secret choice** (§5); a **Skip** rule (§10).

---

## 1. Notation

| Thing | Notation |
|---|---|
| Suits | ♠ Spades (S), ♥ Hearts (H), ♦ Diamonds (D), ♣ Clubs (C) |
| Ranks, high → low | J, 9, A, 10, K, Q, 8, 7 |
| A card | rank + suit, e.g. `J♠`, `10♥` (in code: `JS`, `10H`) |
| Seats | `S`, `E`, `N`, `W` (South, East, North, West) |
| Teams | **NS** (North + South) and **EW** (East + West) |

**Seat order is anticlockwise:** `S → E → N → W → S`. In code, seats are `0=S, 1=E, 2=N, 3=W` and `next(seat) = (seat + 1) % 4`. "The player on X's right" is always `next(X)`. Partners are `X` and `(X + 2) % 4`.

## 2. Cards and points

- 32 cards: J, 9, A, 10, K, Q, 8, 7 in each of the four suits.
- **Card points:** J = 3, 9 = 2, A = 1, 10 = 1, K/Q/8/7 = 0.
- Total points in the deck = 4 × (3 + 2 + 1 + 1) = **28**. There is no bonus for the last trick.
- **Rank within a suit (high → low):** J, 9, A, 10, K, Q, 8, 7.

## 3. Dealing

- The dealer of hand 1 is chosen when the match is created (offline: chosen at random from the match seed). After every hand the deal passes to `next(dealer)` (§9).
- The deck for each hand is shuffled from `(matchSeed, handNumber)` and the **shuffled deck is stored** in the match state.
- **First deal:** deck cards 0–15. Starting with `next(dealer)` and going anticlockwise, each player receives 4 consecutive cards (`next(dealer)` gets cards 0–3, the next seat 4–7, and so on).
- **Second deal:** deck cards 16–31, distributed in the same way. A player's **5th–8th cards** are their second batch; the **7th card** is the 3rd card of that batch.

## 4. Auction (duel with hold)

Seats enter the auction one at a time in **auction order**: starting with `next(dealer)` and going anticlockwise. Only **two players bid at a time**: the **holder** and the **challenger**.

1. **Start.** The first seat in auction order is the holder; the second is the challenger.
2. **Opening.** The holder opens with a bid of **16–28**, or passes.
   - If the holder passes before any bid has been made, they are out; the challenger becomes the holder (and must open), and the next seat in order becomes the challenger.
3. **Challenger's turn** (the holder's bid is standing): the challenger must **bid higher** than the current bid, or **pass**.
4. **Holder's turn** (the challenger has outbid them): the holder may **hold** — bid the **same** number (shown as "Hold 17") — or bid higher, or **pass**.
5. **A pass is final.** Whoever passes is out for the rest of the auction.
   - If the challenger passes, the holder stays holder and the **next seat in order** enters as the new challenger.
   - If the holder passes, the challenger becomes the holder (**the duel winner holds**) and the next seat in order enters as the new challenger.
6. **The auction ends** when a player holds a bid and no seats are left to enter: that player wins the contract at the current bid.
7. **All four pass:** the hand is **thrown in**: no score, cards are discarded, and the next hand begins (§9). ⚠
8. A challenger facing a bid of **28** can only pass (they cannot bid higher). A bid of 28 does not end the auction by itself, because the holder may hold 28.

Example (dealer W, so the order is S, E, N, W): S 16 → E 17 → S holds 17 → E 18 → S passes → E (holder) vs N → …

The contract winner is the **bidder**. The bidder and their partner are the **bidding team**; the other two are the **opponents**.

## 5. Choosing trump (6 options, secret)

After the auction, the bidder secretly chooses **one of six options**. All six are always offered, whatever the bidder holds:

| Option | Meaning |
|---|---|
| **♠ Spades, ♥ Hearts, ♦ Diamonds, ♣ Clubs** | That suit is trump. A secret choice — **no card is set aside**. |
| **Joker** | **No trump** for this hand — but this, too, stays **hidden** until someone calls for a reveal. |
| **7th card** | The suit of the bidder's **7th card** (§3) is trump. The bidder sees it after the second deal, but that card is **set aside face down** and may not be played until trump is revealed (§7.5). |

- **Before the reveal, only the bidder knows the choice.** Nobody else, including the bidder's partner, knows which option was chosen.
- With **7th card**, the bidder does not know the trump suit until the second deal.
- The bidder holds all 8 cards in hand, except with **7th card**, where they hold 7 cards plus the face-down 7th card.

## 6. Doubling

Doubling happens after the trump is chosen and before the second deal.

1. **Opponents' turn.** The two opponents are asked in anticlockwise order, starting with the one on the bidder's right (`next(bidder)`), then the other (`(bidder + 3) % 4`). Each chooses **Double** or **No double**.
   - As soon as one opponent doubles, the other is not asked.
   - If both say No double, the multiplier is **×1** and the second deal follows.
2. **Bidding team's turn** (only if doubled). First the **bidder**, then the **bidder's partner**, each choose **Redouble** or **No redouble**.
   - The first Redouble sets the multiplier to **×4** and ends doubling.
   - If both say No redouble, the multiplier stays **×2**.

## 7. Play

### 7.1 Leading and following
- After the second deal, **the player on the bidder's right, `next(bidder)`, leads the first trick**. Play goes anticlockwise, so **the bidder plays last in the first trick**. The winner of each trick leads the next.
- There are 8 tricks. Each trick has one card from each player, played anticlockwise.
- **Players must follow the led suit if they can.** A player who cannot follow suit may play any card, subject to §7.3–§7.5.
- With **7th card**, "can follow suit" counts the bidder's face-down card (see §7.5).

### 7.2 Who wins a trick
- Trump is **active** once it has been revealed **and is a suit** (a revealed Joker means there is no trump). A reveal partway through a trick makes trump active for **the whole trick**, including trump-suit cards already played to it. ⚠
- If one or more **active trumps** are in the trick, the **highest trump wins**.
- Otherwise the **highest card of the led suit wins**.
- A card that is neither of the led suit nor an active trump **can never win**, whatever its rank. Example: hearts led, `7♥` beats `J♠` played as a discard (unless spades are active trumps).
- The trick's card points go to the winner's team.

### 7.3 Optional reveal
A player on turn who **cannot follow suit** while trump is **still hidden** may either:
- **discard** any legal card (trump stays hidden), or
- **call for a reveal** (`CallReveal`).

`CallReveal` is not available when leading, when the player can follow suit, or after trump has been revealed. The bidder may also call.

### 7.4 What `CallReveal` does
`CallReveal` is a separate action. It does **not** use up the caller's turn.

1. The bidder's choice is shown to everyone: the trump suit, or **"No trump"** for Joker. With **7th card**, the face-down card is shown and goes back into the bidder's hand; it stays **public** while unplayed.
2. **The caller stays on turn.** Their next card **must be a trump if they now hold one** (with 7th card this includes the bidder's returned card).
3. If the caller holds no trump — always the case with Joker — they may play any card.
4. A non-trump card from a caller who holds a trump is **rejected**.
5. This restriction (`mustPlayTrump`) applies **only to the caller's next card** and clears as soon as that card is accepted.

### 7.5 Forced reveal (7th card only)
With **7th card**, if the bidder must play and the **face-down card is their only legal card**, they must reveal it and play it — whether leading or following. This happens when:
- the bidder's only card of the led suit is the face-down card; or
- the face-down card is the only card the bidder has left.

**A forced reveal takes priority over the optional reveal:** if spades are led and the bidder's only spade is the face-down card, the only legal action is to reveal and play it (no discard, no `CallReveal`).

With 7th card, trump is therefore always revealed by trick 8.

### 7.6 Trump never revealed
With a **suit** or **Joker** choice, nobody has to call for a reveal, so trump may stay hidden for the whole hand. Then trump never had any power: every trick was won by the highest card of the led suit. The hand is scored normally (§9). ⚠

## 8. Marriage (pair)

- A player holding **both the K and Q of trump** in hand may **claim the pair** (`ClaimPair`):
  - only on **their own turn**,
  - only **after trump has been revealed and is a suit** (never with Joker),
  - at most **once per hand**.
- `ClaimPair` does not use up the player's turn; they still play a card afterwards.
- **Effect on the target:** claimed by the bidding team → target **−4**; by the opponents → **+4**; always clamped to **16 ≤ target ≤ 28**.

## 9. Scoring, hand transitions, match end

### 9.1 Scoring a hand
- The bidding team's **card points** = the points in all tricks won by the bidder or the bidder's partner.
- If card points **≥ target** (the bid, adjusted by any marriage): bidding team scores **+1 × multiplier**; otherwise **−1 × multiplier**.
- The **opponents' score does not change**. Each team has its own score, starting at 0.

### 9.2 Match end
- A team **wins** as soon as its score is **+6 or more**, and **loses** as soon as its score is **−6 or less**. A jump past the line counts (+5 → +7 ends the match).
- The ±6 finish is fixed. After `matchEnd`, **no further actions are accepted**.

### 9.3 Moving to the next hand
- After a scored hand that does not end the match, **or** after a thrown-in hand: the deal passes to `next(dealer)`, `handNumber` increases by 1, a new deck is shuffled and the next hand starts. ⚠ (thrown-in hands also pass the deal)
- The engine keeps **`lastHandResult`**: hand number, thrown-in or not; if scored: bidder, bid, trump choice, multiplier, final target, marriage (by whom), card points per team, score change, new scores. It stays until the following hand ends.

## 10. Skip

During play, a **Skip** button may be offered to finish the hand quickly. Skip is available when **either**:

1. **The bid is achieved:** the bidding team's card points ≥ the target (the bid, adjusted by a marriage already claimed); **or**
2. **The opponents have enough points:**
   - **13 or more**, if a K–Q pair **could still be shown**;
   - otherwise **28 − target + 1** or more (e.g. bid 20 → 9 points).

"A pair could still be shown" is judged from **public information only** (so the button never hints at the hidden trump): no pair has been claimed yet, and the K and Q of a possible trump suit are both still unplayed — the revealed suit if trump is revealed; **any** suit while trump is hidden; never once a Joker is revealed.

Skip only fast-forwards: the remaining tricks are actually played out (cards chosen automatically), so the score is always computed by the normal rules.

## 11. Worked examples (golden tests)

Each example gives the situation and the exact expected result. "Position" examples start part-way through a hand; tests build that state directly. Only the cards that matter are listed.

### 11.1 Auction
Dealer **W** unless stated, so the auction order is **S, E, N, W**.

**A1 — All four pass.** Dealer S (order E, N, W, S): E Pass, N Pass, W Pass, S Pass.
- **Expect:** thrown in; scores unchanged; `lastHandResult` = {hand 1, thrown in}; hand 2 dealer **E**; first to act in hand 2 is **N**.

**A2 — Holder passes before any bid.** Dealer S: E Pass → N becomes holder (W challenger). N 16, W Pass → S enters as challenger, S Pass.
- **Expect:** contract **N 16**; no seats left.

**A3 — Duel with holds (your example).** S 16, E 17, S **holds 17**, E 18, S Pass → E holds, N enters: N 19, E **holds 19**, N Pass → W enters: W Pass.
- **Expect:** contract **E 19**. Turn sequence S, E, S, E, S, N, E, N, W.

**A4 — The duel winner holds.** S Pass → E holder, N challenger: E 16, N 17, E Pass → **N holder**, W enters: W 18, N **holds 18**, W 19, N Pass.
- **Expect:** contract **W 19** (no seats left).

**A5 — Bids of 28.** S 27, E 28, S **holds 28** → E's only legal action is Pass; E Pass → N enters: N's only legal action is Pass; then W: Pass.
- **Expect:** contract **S 28**.

**A6 — Illegal bids (all rejected).**
- S opens **15** (below 16).
- After S 16: E bids **16** (a challenger must go higher); E bids **29**.
- After S 16, E 17: S bids **16** (below the current bid); N acting (not in the duel yet).
- A player who passed tries to bid again.

### 11.2 Choosing trump
Common setup: dealer S, contract **N 16** (as A2).

**C1 — Six options, always.** `legalActions(N)` = exactly 6 moves: ♠, ♥, ♦, ♣, Joker, 7th card — even if N holds no card of some suit.

**C2 — Secret suit.** N chooses ♥. No card is set aside (N keeps 4 cards). E, S and W see **no trump information**; N's own view shows ♥.

**C3 — Joker.** N chooses Joker. Position later: E leads `K♣`; W has no clubs and calls `CallReveal` → shown as **No trump**; W may play **any** card. Trick won by the highest club. `ClaimPair` is never legal this hand.

**C4 — 7th card.** N chooses 7th card. After the second deal, N's 7th card (3rd card of N's second batch) is set aside face down; trump = its suit; N holds 7 cards. Only N's view shows the card.

**C5 — Trump never revealed.** Secret ♣. Position: E leads `7♥`; N discards `J♣` without calling, W and S also discard without calling. **E wins** — `J♣` has no power. The hand completes and is scored normally with trump never revealed.

### 11.3 Doubling
Common setup: dealer S, contract **N 18**, trump chosen. Opponent order: **W**, then **E**. Bidding team order: **N**, then **S**.

| # | Actions | Multiplier | Notes |
|---|---|---|---|
| D1 | W No double, E No double | ×1 | second deal follows |
| D2 | W Double, N No redouble, S No redouble | ×2 | E is never asked |
| D3 | W No double, E Double, N Redouble | ×4 | S is never asked |
| D4 | W Double, N No redouble, S Redouble | ×4 | partner redoubles |

**D5 — Illegal doubling:** N or S trying to Double; E acting before W; Redouble when nobody doubled — all rejected.

### 11.4 First lead
**L1** — Contract **N** (dealer S): first lead **W**; trick 1 order **W → S → E → N**.
**L2** — Contract **E** (dealer W, from A3): first lead **N**; trick 1 order **N → W → S → E**.

### 11.5 Trick winner
**T1 — Off-suit Jack loses (trump hidden).** Bidder N, secret ♠. E `7♥`; N discards `J♠`; W discards `7♣`; S discards `8♦` (nobody calls).
- **Expect:** **E wins**; EW +3; trump still hidden.

**T2 — Low trump beats high cards of the led suit.** Trump ♥ revealed. E `J♠`, N `9♠`, W (no spades) `7♥`, S `A♠`.
- **Expect:** **W wins**; EW +6.

### 11.6 Reveals
**R1 — Optional discard vs call (secret suit).** Bidder N, secret ♦. E leads `K♣`, N follows `7♣`. W has no clubs; W holds `8♠ 7♦ Q♥`.
- **Legal for W:** any card in hand, or `CallReveal`.
- (a) W discards `8♠` → trump stays hidden.
- (b) W calls → ♦ shown to everyone (no card moves); **W still on turn** with `mustPlayTrump`.

**R2 — Caller must play trump.** Continue R1(b): `8♠` and `Q♥` rejected; only `7♦` legal; after it, `mustPlayTrump` clears.

**R3 — Restriction clears.** Continue R2: S follows `8♣`; W wins with `7♦`; W then leads `8♠` → accepted.

**R4 — 7th card: bidder calls; the returned card is their only trump.** Bidder N, 7th card `J♦` face down; N has no clubs and no other diamonds. E leads `Q♣`. N calls → `J♦` returns to N's hand → only `J♦` is legal.

**R5 — Caller holds no trump.** Secret ♦. E `10♣`, N `A♣`; W has no clubs and no diamonds; W calls → any card legal.

**R6 — 7th card: forced reveal when following.** Bidder N, 7th card `Q♠` face down, no other spades. E leads `7♠`.
- **Expect:** `legalActions(N)` = exactly **play `Q♠`**. Playing it reveals ♠.

**R7 — 7th card: forced reveal leading trick 8.** N's only card is the face-down `10♥`. `legalActions(N)` = exactly **play `10♥`**.

**R8 — Reveal partway through a trick.** Bidder N, secret ♠. E `7♥`; N discards `J♠`; W discards `7♣`; S (holds `8♦ 7♠`, no hearts) calls → ♠ shown; S must play `7♠`.
- **Expect:** trump active for the whole trick → N's `J♠` beats `7♠`. **N wins**; NS +3.

### 11.7 Marriage and target limits
**M1 — Bidding team's marriage.** Contract N 20, ♥ revealed. S holds `K♥ Q♥`, claims → target **16**. NS finish with 17 → **NS +1**.
**M2 — Opponents' marriage.** Contract N 22, ♥ revealed. E claims → target **26**. NS finish with 24 → **NS −1**.
**M3 — Limits.** 18 − 4 → **16**; 26 + 4 → **28**.
**M4 — Illegal claims (rejected):** before the reveal; holding only one of K/Q; off turn; a second claim; any claim after a **Joker** reveal.

### 11.8 Scoring and match end
**S1** — NS +5, contract N 20 ×2, NS take 21 → **+7**, match over, **NS win**, further actions rejected.
**S2** — EW −5, contract E 17 ×1, EW take 15 → **−6**, **NS win**.
**S3** — Contract W 19 ×2, EW take 18 → EW **−2**; NS unchanged; next hand starts.
**S4** — Hand 3, dealer S, contract N 18 ×1, NS 19 / EW 9, scores before NS +1 → NS **+2**; `lastHandResult` recorded and kept during hand 4; hand 4 dealer **E**, first to act **N**.

### 11.9 Skip
**K1 — Bid achieved.** Contract N 18, NS 18 points → Skip **available**. NS 17 (opponents 2) → not available.
**K2 — Pair still possible → 13.** Contract N 20, ♥ revealed, `K♥` `Q♥` both unplayed, no pair claimed. EW **12** → not available; EW **13** → **available**.
**K3 — No pair possible → 28 − target + 1.** Contract N 20, ♥ revealed, `K♥` already played. EW **8** → not available; EW **9** → **available**.
**K4 — Trump hidden.** Contract N 20, trump hidden. If any suit still has K and Q both unplayed → threshold **13**; if every suit has lost its K or Q → threshold **9**.
**K5 — Joker revealed.** Contract N 24, Joker revealed → no pair possible → threshold **28 − 24 + 1 = 5**.
**K6 — Not during bidding.** Skip is never available outside the play phase.

### 11.10 Full-hand replay (H1)
Match seed **1**, hand 1, dealer **S** (auction order E, N, W, S). Generated with `dart run tool/transcript.dart 1 0` and checked by hand.

**Shuffled deck (card 0 → 31):** K♠ 8♦ 7♥ A♠ 9♠ 10♠ A♣ A♥ Q♦ 8♥ Q♣ J♣ 10♣ 9♦ 7♣ 10♦ 8♠ 7♠ Q♠ Q♥ 7♦ J♥ A♦ 9♣ 9♥ K♣ 8♣ 10♥ J♠ J♦ K♦ K♥

| Seat | First deal | Second deal |
|---|---|---|
| E | K♠ 8♦ 7♥ A♠ | 8♠ 7♠ Q♠ Q♥ |
| N | 9♠ 10♠ A♣ A♥ | 7♦ J♥ A♦ 9♣ |
| W | Q♦ 8♥ Q♣ J♣ | 9♥ K♣ 8♣ 10♥ |
| S | 10♣ 9♦ 7♣ 10♦ | J♠ J♦ K♦ K♥ |

**Auction:** E (holder) Pass → N holder: N 16; W (challenger) Pass; S (challenger) Pass → contract **N 16**.
**Trump:** N secretly chooses **♠** (no card set aside). **Doubling:** W No double, E No double (×1).

| Trick | Lead → | Cards | Winner | Points | Notes |
|---|---|---|---|---|---|
| 1 | W | J♣, 7♣, A♠, A♣ | W | 5 | W leads (bidder N plays last); trump hidden, A♠ is just a discard |
| 2 | W | 8♥, K♥, 7♥, J♥ | N | 3 | |
| 3 | N | 9♣, 8♣, 10♣, **E calls → ♠ shown**, **E claims pair (K♠ Q♠)**, 7♠ | E | 3 | E must play a trump; opponents' marriage: target 16 → **20** |
| 4 | E | 8♦, 7♦, Q♦, K♦ | S | 0 | |
| 5 | S | J♠, 8♠, 9♠, Q♣ | S | 5 | |
| 6 | S | J♦, Q♠, A♦, 9♥ | E | 6 | E trumps |
| 7 | E | Q♥, A♥, 10♥, 9♦ | N | 4 | |
| 8 | N | 10♠, K♣, 10♦, K♠ | N | 2 | 10♠ beats K♠ |

**Result:** NS 3 + 0 + 5 + 4 + 2 = **14**, EW 5 + 3 + 6 = **14** (total 28). Target 20 → **NS −1**. Hand 2 dealer: E.

## 12. Confirm with players (⚠ defaults)

- [ ] **All four pass:** hand thrown in, no score, deal passes to the right (§4, §9.3).
- [ ] **Mid-trick reveal:** a reveal makes trump active for the whole trick (§7.2, R8).
- [ ] **Trump never revealed:** play counts as no trump; hand scored normally (§7.6).
- [ ] **Forced reveal (7th card):** the face-down 7th card must be revealed and played when it is the bidder's only legal card (§7.5).
- [ ] Worked examples in §11 checked and agreed.

Confirmed by: ____________________ Date: __________
