# Plan: Play with friends (online private rooms, Milestone 5)

**Status: draft for your review (2026-12-04). Nothing is built yet.**

> **User direction (2026-12-04):** no same-room Wi-Fi version. Hosting is leaning towards an **Oracle Cloud Always Free VM** instead of Google Cloud Run (not final yet). See §0. Where this file or the detail docs mention Cloud Run, Firestore or leases, §0 overrides them.

## 0. Oracle variant (current preferred hosting)
| Topic | Oracle plan |
|---|---|
| Machine | One Oracle **Always Free** VM (ARM Ampere A1, up to 4 OCPU / 24 GB free; Ubuntu). Always on. Cost **$0**. |
| Server | The same Dart server (`server/`), compiled AOT, run with Docker or systemd so it restarts on a crash or reboot. |
| Room state | In memory, with **every accepted move written first to SQLite on the VM disk** (one instance, so no Firestore and no leases). Nightly backup of the SQLite file to Oracle Object Storage (free tier). |
| Sign-in | Firebase Anonymous Auth on the **free Spark plan** (no billing), or server-issued guest tokens. Decide at step D1. |
| Secure connection | `wss://` required by Android. A free domain (e.g. DuckDNS) plus Let's Encrypt certificates via **Caddy** (automatic renewal) in front of the server. |
| Store abstraction | server.md's `STORE=memory/firestore` becomes `STORE=memory/sqlite`. Protocol, rooms, timers, bots and security are unchanged. |
| Things to check at setup | Card verification at sign-up; "out of host capacity" for free ARM machines in busy regions (retry, or another region such as Hyderabad); the reclamation policy for idle Always Free instances (upgrading to pay-as-you-go keeps it free within limits and avoids reclamation; verify current terms); firewall/security-list ports 80 and 443. |
| Ops | Scripts for deploy (build ARM binary → copy → restart), logs, health check, automatic security updates. |
| What you do | Create the Oracle account (card verification), create the VM (I give exact clicks) and send me its IP/SSH access, and create a free DuckDNS name. I do the rest over SSH. |

The build order (§6) is unchanged for S1–S3 and A1–A4. S4 becomes "SQLite store plus restart-resume test". D1 becomes "Deploy to the Oracle VM with Caddy + wss".
Same-room Wi-Fi play (§7b row 1) is **dropped** at the user's request.

Details are in three parts, written by three planning agents:
- [friends/server.md](friends/server.md): the game server, rooms, message format, reconnects, bots, security, tests.
- [friends/app.md](friends/app.md): screens, lobby, invites, the online table, app architecture, tests.
- [friends/setup-cost-risks.md](friends/setup-cost-risks.md): Firebase and Google Cloud setup, costs, alternatives, Play Store policy, risks.

---

## 1. What you get
- **Play with friends** on the Home screen.
  - **Create a room**: you get a 6-digit code and can share an invite link (WhatsApp etc.).
  - **Join a room**: type the code, or tap the link.
- **Lobby:** 4 seats around a table. You see who has joined, with team colours and a connected dot.
  - The host can swap seats, remove a player, and choose **Easy/Hard bots for any empty seats**.
  - The host presses **Start**.
- **Online table:** the same table you have now, plus:
  - real player names;
  - a turn timer for human players;
  - a connection dot, and a "Reconnecting…" banner if the network drops.
- **If someone drops:** they have 60 s to come back. After that a bot plays for them ("Bot · for Rahul") until they return; they take the seat back at the next trick.
- **If a player is idle:** 30 s per move (45 s to choose trump). After that the bot plays that one move.
- **After the match:** Rematch, or leave.
- **Offline play doesn't change:** no sign-in, no internet needed, free.

## 2. How it works (simple version)
```
 phone A ─┐                         ┌─ Firestore (saves each room's game)
 phone B ─┼── WebSocket ── Game server (Dart, uses the same engine_29 rules)
 phone C ─┤                         └─ Firebase Auth (guest sign-in)
 phone D ─┘
```
- **The server is the referee.** It holds the deck, checks every move, and sends each phone **only its own cards** (its SeatView). That's why a server is needed: phones talking to each other directly could be hacked to peek at hands.
- **No move counted twice or lost.** Each move carries a number. Duplicates and out-of-date moves are rejected safely, and every accepted move is saved before anyone sees it.
- **Bots run on the server** (Hard = HardBot, Easy = MediumBot), using the same engine as offline play.
- **Guests sign in invisibly** with a Firebase guest account. Your display name is asked the first time you open "Play with friends".

## 3. Decisions for you
| # | Decision | Recommendation |
|---|---|---|
| 1 | **Final app ID**, e.g. `com.<yourname>.twentynine`. Each part must start with a letter. | **Needed before any Firebase setup**, because it can't change after the first Play Store upload. |
| 2 | Hosting | **Google Cloud Run (Mumbai region) + Firestore + Firebase Auth.** Fallback: Fly.io (about $2/month flat) if costs grow, so the server stays portable. |
| 3 | Turn timer and reconnect grace | 30 s per move (45 s for trump), 60 s grace after a disconnect. Can be tuned later. |
| 4 | Chat | **Preset emotes only, no free chat.** Free chat triggers extra Play Store rules (reporting, blocking, moderation). |
| 5 | Invite links | Android App Links (`https://<domain>/r/482913`). They need a small website or domain later. Until then, the code plus a share text. |
| 6 | Bots in rooms | Empty seats are filled with the difficulty the host picks: Easy = Medium-strength bots, Hard = HardBot. |

Change from PLAN.md:
- **What PLAN.md said:** room state must not live in server memory.
- **What the server design does:** it keeps each room in memory for speed, but **saves every move to Firestore first**, with a check that only one writer can win. It also uses a short lease so restarts and redeploys are safe.
- The guarantee PLAN.md wanted (no two moves accepted for the same version) still holds.

## 4. Costs (monthly, estimates; see setup-cost-risks.md §3)
| Usage | Cost |
|---|---|
| Testing with 4–8 friends | **$0–1** (usually within the free allowance) |
| About 100 players a day | **$20–30** |
| About 1,000 players a day | **$50–110** |

- Google bills the server while any player is connected, plus small database costs. Guest sign-in is free.
- **Safety:** a budget alert, a spending cap that pauses the server, at most 1–2 server instances, and 0 instances (no cost) when nobody is playing.
- **One-time:** a $25 Google Play developer account (needed anyway to publish).

## 5. What you must do yourself (when we reach that step)
These need your Google login and payment details, so I can't do them for you. Full beginner checklist with links: setup-cost-risks.md §2.
1. Choose the final app ID (decision 1).
2. Create a Google Cloud project, **turn on billing**, and set a **budget alert**.
3. Create a Firebase project on the Blaze (pay-as-you-go) plan, then enable **Anonymous sign-in** and **Firestore** (pick the Mumbai region; it can't be changed later).
4. Install the gcloud command-line tool on this PC and log in. I'll then deploy the server for you.

## 6. Build order (each step is checked before the next)
Server steps can start right away in a new `server/` folder. They don't touch the app files being fixed now.
| Step | What | Check |
|---|---|---|
| S1 | `server/` package: room actor, protocol v1, in-memory store, dev sign-in | Unit tests: idempotency, stale moves, privacy scan of every message |
| S2 | Real WebSocket server and a 4-client test harness, all local | 4 headless clients play full matches; dropped connections, duplicate sends, a move racing a timeout |
| S3 | Timers, bot takeover, seat reclaim, host migration, Skip online | Integration tests with a fake clock |
| S4 | Firestore store and leases (Firestore emulator) | Restart mid-match resumes; two instances never both accept a move |
| A1 | App: separate the table from its game source (offline keeps working; all current app tests pass unchanged) | Existing 95+ app tests still pass |
| A2 | App: guest identity and display name, Play with friends hub, join code | Widget tests with a fake server |
| A3 | App: lobby (seats, host controls, share code) | Widget tests at 360×640 and 740×336 |
| A4 | App: online table (names, timer ring, reconnect banner, bot-for-player plate) | Fake-server tests; the phone plays against the local server on the emulator |
| D1 | **(Needs your steps in §5)** Deploy to Cloud Run (staging), Firestore, real guest sign-in | The same 4-client harness on Cloud Run, including forced socket cuts and a redeploy mid-match |
| A5 | Invites: share text, then App Links once there's a domain | Link opens the app on the emulator |
| P1 | Polish and policy: emotes, privacy policy, Data Safety form, account deletion | Checklist in setup-cost-risks.md §5 |
| T1 | Closed test with real friends | A real 4-phone match |

## 7. Main risks (full list in setup-cost-risks.md §6)
- **Cloud Run cuts connections after 60 minutes.** The app reconnects automatically and the server treats it as a normal resume. This is tested on purpose.
- **Phone networks are flaky.** Reconnect with backoff, grace periods, a bot for the seat while away, and authoritative state after every reconnect.
- **Costs creep.** Budget alerts, a spending cap, max instances, and a portable server (move to Fly.io if needed).
- **Peeking at hidden cards.** The server sends only SeatViews, and an automated test scans every message for leaks.
- **Policy.** Privacy policy, Data Safety form and account deletion before the public release; emotes only.

## 7b. Free alternatives (you asked, 2026-12-04)
| Option | Cost | Range | Notes |
|---|---|---|---|
| **Same-room Wi-Fi / hotspot**: the host phone runs the server inside the app; friends join on the same network (code or QR) | **$0, no accounts, no billing** | Same room / same network | Reuses the S1–S3 server code. The host phone holds the deck, which is fine among friends. **Recommended first step.** |
| Internet on the **Cloud Run free allowance** with a $0–1 spending cap | Likely $0 for friends | Anywhere | Billing (a card) must be enabled; the cap prevents surprises |
| Internet on an **Oracle Cloud Always Free** VM | $0 | Anywhere | A card is needed for verification; more manual setup; always on |
| Internet on **Render's free plan** | $0 | Anywhere | Sleeps after about 15 min idle; about 1 min to wake |
| Pass-and-play on one phone | $0 | One phone | Clumsy with hidden hands; low priority |
| A database with no server (Firebase free plan) | $0 | — | ❌ Can't hide hands |

Suggested order if you prefer free:
1. **Phase 1:** same-room Wi-Fi/hotspot play. The server steps S1–S3, then a host mode in the app, plus join-by-code or QR on the local network.
2. **Phase 2:** the same server on a free or capped internet host (Cloud Run free allowance or the Oracle free VM). Only the hosting changes; the game code doesn't.

Free-tier facts must be re-checked at setup time, because providers change their free plans.

## 8. Next step
1. **Your review of this plan,** plus decisions 1–6 (at least: OK to start the server steps S1–S3 locally?).
2. Once approved, S1–S4 can be built now in parallel with the current fixes. The app steps start after the current fix round is verified and pushed.
