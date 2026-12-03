# Play with Friends: setup, cost, alternatives, policy, risks

Status: research note (Dec 2026). Prices change, so check the linked official pages before you rely on any number. Sources are listed in section 7.
Scope: private online rooms for the "29" app (PLAN.md §5, Milestones 4, 5 and 8).

---

## 1. Accounts and identity

### 1.1 Approach
- **Now:** use **Firebase Anonymous Auth**. The first launch silently creates a uid, with no sign-in screen. The uid is the player identity on the server (seat ownership, reconnects, reclaiming a seat).
- **Later:** link Google with `currentUser.linkWithCredential(GoogleAuthProvider.credential(...))`. Linking **keeps the same uid**, so stats and rooms carry over.
- **Known weakness:** an anonymous account is lost if the user uninstalls the app or clears its data. Show a "Link Google to keep your progress" prompt before anything valuable (coins, stats) builds up.
- **Server side:** the client sends its Firebase **ID token** when it opens the WebSocket. The server verifies it and takes the uid from the token. The server never trusts a uid sent in a message.
  - **Gap:** there is **no official Firebase Admin SDK for Dart**. The options are:
    - (a) the community package `dart_firebase_admin` (Invertase), or
    - (b) checking the JWT yourself: RS256 signature against Google's securetoken public keys, plus `aud` = project id, `iss` = `https://securetoken.google.com/<project-id>`, and `exp`.
  - Whichever you choose, add a unit test for it early.

### 1.2 The permanent application ID comes first
- The current ID is `com.example.twentynine` (`app/android/app/build.gradle(.kts)`, lines 8 and 19). Google Play rejects `com.example.*`.
- **Why it must be chosen before you create the Firebase Android app:**
  - A Firebase Android app is registered **against one package name**.
  - `google-services.json` and `firebase_options.dart` contain that package name.
  - The Google Sign-In OAuth client is tied to the **package name plus the SHA-1**.
  - App Check (Play Integrity) is tied to the package name plus the SHA-256.
- **Changing the ID before the first Play upload:** about an hour of work. Register a new Android app in Firebase, re-run `flutterfire configure`, re-add every SHA fingerprint, update `namespace`/`applicationId` and the Kotlin package folder, and accept that existing test users lose their anonymous uid.
- **Changing the ID after the first Play upload:** in practice **impossible**. Play treats a new ID as a **new app**, which means a new listing, no reviews, and no update path for existing installs. Android's own docs say not to change it after publishing.
- **Naming pattern:** `com.<yourname-or-studio>.<game>`. Use lowercase letters only. Each segment must **start with a letter**, so `com.x.29` is invalid.
  - Recommended: `com.<yourname>.twentynine` (as PLAN.md already suggests) or `com.<studio>.cards29`.
  - If you own a domain, reverse it: `com.mydomain.twentynine`.
  - Keep `namespace` the same as `applicationId` to avoid confusion. Set `applicationId` explicitly.

### 1.3 FlutterFire setup for Android (after the ID is fixed)
1. Install the Firebase CLI with `npm i -g firebase-tools` (or the standalone Windows binary), then run `firebase login`.
2. Run `dart pub global activate flutterfire_cli`. Add `%LOCALAPPDATA%\Pub\Cache\bin` to PATH.
3. In `app/`, run `flutterfire configure --project=<firebase-project-id> --platforms=android`. This:
   - registers the Android app (if needed),
   - writes `lib/firebase_options.dart` and `android/app/google-services.json`,
   - adds the `com.google.gms.google-services` Gradle plugin.
4. Run `flutter pub add firebase_core firebase_auth`. Later, add `firebase_app_check` and `google_sign_in` as well.
5. In `main()`, call `await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);`, then call `FirebaseAuth.instance.signInAnonymously()` if `currentUser == null`.
6. Check the `minSdk`. The app currently uses `flutter.minSdkVersion`. Recent `firebase_auth` versions need a higher minimum (around 23), so raise it if the build complains.
7. **SHA fingerprints** (Firebase console > Project settings > Your apps > Add fingerprint):
   - **Anonymous Auth needs none.**
   - **Google Sign-In** needs the SHA-1 of: the debug keystore, the upload keystore, **and** the **Play App Signing** key (Play Console > Test and release > App integrity).
   - **App Check / Play Integrity** needs the **SHA-256** of the Play signing key.
   - To get the local fingerprints, run `cd app/android && ./gradlew signingReport`.
   - Download `google-services.json` again (or re-run `flutterfire configure`) after you add fingerprints.
8. `firebase_options.dart` and `google-services.json` are **not secrets**: Firebase API keys identify the project. They are fine to commit. Real protection comes from security rules, server checks and App Check.

### 1.4 What changes in the app
- Startup: Firebase init and anonymous sign-in. The offline game must still work when there is **no network**, so never block the offline menu on Firebase.
- A new `online/` layer: WebSocket client, `SeatView` rendering, a reconnect loop, and an ID-token refresh (tokens expire after 1 h, so get a fresh one on every reconnect).
- New screens: Lobby (create room / enter code), waiting room, online table (reuses the table widgets, but driven by `SeatView`), and a "Delete my account/data" setting.
- Release signing and the Play listing (M2b) become prerequisites for Google Sign-In and App Check.

---

## 2. Manual steps you must do (beginner checklist)

Do these in order. Each step needs your Google account, and Claude cannot do them for you.

- [ ] **0. Choose the permanent application ID** (§1.2) and tell Claude, so it can update `build.gradle`.
- [ ] **1. Create a Google Cloud project.** Go to https://console.cloud.google.com/projectcreate. Pick a name such as `twentynine-prod` and **write down the Project ID**. Optionally create a second project, `twentynine-dev`, for testing.
- [ ] **2. Create a billing account and link it.** Go to https://console.cloud.google.com/billing. A card is required. New accounts often get free trial credit. Cloud Run is **not available** without billing, which also means upgrading Firebase to the **Blaze** plan.
- [ ] **3. Set a budget alert and a hard cap (do this immediately).**
  - Billing > **Budgets & alerts** > Create budget for the whole billing account, e.g. **₹500 or $5/month**, with email alerts at 50 / 90 / 100 %. https://console.cloud.google.com/billing/budgets
  - Also create a **Spend cap** budget: Budgets & alerts > Create > "Spend cap enforcement", scoped to your project and the **Cloud Run** service. When it is reached, Cloud Run usage is paused for the rest of the month. Set it a little **below** the most you are willing to pay, because it works from estimated costs and reacts late.
  - Note: ordinary budget alerts **only send email; they do not stop spending**. Spend caps currently cover only Cloud Run, Cloud Run functions and the Gemini APIs. Firestore is **not** covered.
- [ ] **4. Create the Firebase project** on top of the same GCP project. Go to https://console.firebase.google.com > Add project > choose the existing Cloud project. Upgrade to **Blaze** (it uses the billing account from step 2). Google Analytics is optional; you can turn it off for now.
- [ ] **5. Enable Anonymous Auth.** Firebase console > Build > **Authentication** > Get started > Sign-in method > **Anonymous** > Enable. Enable Google later, as part of M4.
- [ ] **6. Create the Firestore database** (if we store rooms in Firestore). Firebase console > Build > Firestore Database > Create. Choose **production mode** and a region near your players, e.g. `asia-south1` (Mumbai). **The region cannot be changed later.** Use the same region for Cloud Run.
- [ ] **7. Install the gcloud CLI on Windows.**
  1. Download the installer from https://cloud.google.com/sdk/docs/install#windows and run it.
  2. Open a new terminal and run `gcloud init`. Sign in and choose the project.
  3. Run `gcloud config set run/region asia-south1`.
  4. Run `gcloud services enable run.googleapis.com artifactregistry.googleapis.com cloudbuild.googleapis.com firestore.googleapis.com`.
- [ ] **8. Cloud Run deploy permissions.**
  - As the project **Owner** you can already deploy with `gcloud run deploy --source .`. The first time, it asks to create an Artifact Registry repository; answer **Y**.
  - For CI later, create a service account with **Cloud Run Admin**, **Service Account User**, **Artifact Registry Writer** and **Cloud Build Editor**. https://cloud.google.com/run/docs/reference/iam/roles
  - Give the *runtime* service account of the Cloud Run service only **Cloud Datastore User** (for Firestore). Do not give it Owner.
  - Deploy with `--allow-unauthenticated`, because the game checks Firebase ID tokens itself. Also deploy with `--max-instances=2`, `--min-instances=0` and `--timeout=3600`.
- [ ] **9. (Optional, later) App Check.** Firebase console > Build > App Check > register the Android app with **Play Integrity**. Add the SHA-256 (step 7 of §1.3). Turn on enforcement only after the metrics show that most requests are verified. Play Integrity works best for apps installed from Play, so do this after M2b. https://firebase.google.com/docs/app-check/flutter/default-providers
- [ ] **10. Give Claude:** the Project ID, the region, and confirmation that Anonymous Auth is on. **Never** paste service-account JSON keys into chat or commit them.

---

## 3. Costs

### 3.1 Price facts (Tier 1 regions; Tier 2 regions cost roughly 1.4x and have smaller free tiers)
- **Billing mode.** **An open WebSocket counts as an active request.** The instance stays active and is billed for as long as **any** socket is open, so for a socket server the effective cost is roughly **instance-hours with at least one connected player**.
  - Instance-based billing: about $0.000018 per vCPU-second and $0.000002 per GiB-second.
  - Request-based billing: about $0.000024 per vCPU-second, $0.0000025 per GiB-second, and $0.40 per million requests.
- **Monthly free tier** (per billing account): about **180k–240k vCPU-seconds and 360k–450k GiB-seconds**. The figures depend on the billing mode. Request-based billing also gets 2M requests. 240k vCPU-seconds is about **67 hours** of a 1-vCPU instance.
- **Idle min-instances:** a warm minimum instance is billed at a reduced "idle" rate (Tier 1 around $0.0000025 per vCPU-second, about $6–7/month for 1 vCPU, plus memory). Idle instances that are **not** min-instances cost nothing. **Keep `min-instances=0`.** A Dart AOT image cold-starts in about 1–2 s, which is fine for a lobby.
- **Connections:** up to 1,000 concurrent requests (sockets) per instance. The maximum request timeout is **60 min**, so clients **must** reconnect. PLAN.md §5 already plans for this.
- **Firestore free tier:** per day, 50k reads, 20k writes and 20k deletes, plus 1 GiB stored. Beyond that, roughly $0.03–0.06 per 100k reads and $0.09–0.18 per 100k writes, depending on the region.
- **Firebase Auth:** anonymous and email/social sign-in are free up to **50k MAU** (Identity Platform tier). Phone/SMS sign-in is charged per SMS, so avoid it at first.
- **Egress:** a small free allowance, then roughly $0.12/GB to the internet. Game messages are tiny (a `SeatView` is about 1–3 KB).
- **Other small items:** Artifact Registry storage beyond 0.5 GB (cents); Cloud Build minutes beyond the free allowance (cents).
- **Avoid Memorystore (Redis)** for the atomic commit. It has a fixed cost of **tens of dollars a month even when idle**. Use **Firestore transactions** for the compare-and-set step instead (PLAN.md allows either).

### 3.2 Monthly estimates
Assumptions:
- Server: 1 vCPU and 512 MiB, `min-instances=0`, one instance handles everything (hundreds of sockets).
- One game is about 25 min with about 40 committed actions.
- Each commit is about 1 Firestore transaction (1 read and 2 writes).
- Prices are Tier 1. Add about 40 % if the region is Tier 2.

| Scenario | Instance time with sockets open | Cloud Run | Firestore | Auth / egress / other | **Total** |
|---|---|---|---|---|---|
| (a) Testing, 4–8 friends, a few evenings a month (~15 h of sockets open) | ~54k vCPU-s, **inside the free tier** | $0 | ~5k writes per test day, **free** | $0 – cents | **≈ $0–1** |
| (b) 100 DAU, ~3 games/day each, play spread over ~14 h/day | ~1.5M vCPU-s, minus 240k free | **≈ $20–25** | ~12k writes/day, **free** | < $1 | **≈ $20–30** |
| (c) 1,000 DAU, sockets open 24 h, 1–2 instances | ~2.6–5.2M vCPU-s | **≈ $45–95** | ~120k writes/day, about $5–10 | ~10 GB egress, about $1–2 | **≈ $50–110** |

Points the table depends on:
- With WebSockets, cost grows with **hours where at least one player is connected**, not with player count, until one instance fills up.
- The biggest saving is to **close idle sockets**: a lobby timeout, and a disconnect when the app is backgrounded for more than 2 min.
- Use a ~5-minute **server ping** only while a room is active.
- If (b) or (c) ever feels too expensive, a fixed $5–10/month VM elsewhere (e.g. Fly.io) is cheaper for always-on sockets (see §4).

### 3.3 Budget alert and cap (summary)
1. Create an account-wide **budget alert** (email at 50/90/100 %).
2. Create a **Cloud Run spend cap** for the project.
3. Set `--max-instances=2` on the service. Google's guidance suggests starting with about 3; instances can briefly overshoot.
4. Optional: a "kill switch" in which a budget publishes to Pub/Sub and a function **disables billing**. Use it only as a last resort, because disabling billing stops all services and resources can eventually be deleted.
5. Firestore has no spend cap, so keep its costs bounded in code (server-side only; deny all client reads and writes in security rules at first).

---

## 4. Alternatives

| Option | How it works | For | Against | Verdict |
|---|---|---|---|---|
| **Firestore / Realtime DB only (no server)** | Clients write moves; security rules check them | No server to run; generous free tier | **Hidden information cannot be protected**: something has to deal the cards. If any client deals or can read the deck, it can see every hand. Rules cannot run the `engine_29` legality checks (follow suit, trump-reveal rules). Cloud Functions per move would fix this, but that is just a slower authoritative server | **No** |
| **Authoritative Dart server on Cloud Run + Firestore** (current plan) | The server owns `MatchState`; clients get only their `SeatView` | Reuses `engine_29` unchanged (same code as offline, so the same rules); scales to zero; Firebase Auth integrates naturally; PLAN.md is already written for it | Need your own ID-token check in Dart; the 60-min socket limit means reconnects; cost grows with connected hours | **Recommended** |
| **Nakama** (Heroic Labs, open source) | Ready-made game server: auth, matchmaking, chat, authoritative matches | Many features come built in | Match logic is in Go/TS/Lua, so **the Dart engine would need rewriting**; you must host it with Postgres (VM plus DB costs ~$10+/month); Heroic Cloud is expensive | Not now |
| **PlayFab / Photon** | Hosted backend / relay rooms | Mature, with SDKs | Mainly Unity/C# focused; Flutter support is weak or unofficial; Photon Realtime is relay-based (clients are trusted), so hidden hands need extra server plugins | No |
| **Fly.io / Render / a small VM** | Run the same Dart server as a container | Fly: an always-on 256 MB machine is about **$2.19/month** (no free tier for new accounts), with real long-lived sockets and no 60-min cut. Render free tier **sleeps after 15 min** with no traffic and wakes in about 1 min, so it is fine for demos but not real play | Separate account and billing from Firebase; you manage regions and restarts | **Fallback** if Cloud Run's socket costs grow. The server is portable if it stays a plain Docker container |
| **P2P / host phone as server** | One phone runs the engine; others connect over the internet or LAN | No server cost | The **host sees every hand** (can cheat); NAT traversal is hard; the game dies when the host's phone sleeps or switches to another app; Android background limits | No (a LAN "pass-and-play" mode could come later) |

**Recommendation:** an authoritative Dart server (`shelf` + WebSockets, importing `engine_29`) on **Cloud Run** in one region next to **Firestore**. Room state and the atomic commit go through Firestore transactions, players are identified with Firebase Anonymous Auth, and **min-instances=0, max-instances=2** with a spend cap. Keep the server a plain Dockerfile so it can move to Fly.io unchanged.

---

## 5. Play Store and policy implications

- **Privacy policy:** required for every Play app. It must be a public URL, linked in Play Console and inside the app. It must list what is collected (Firebase uid, nickname, game activity, crash logs and device info if Crashlytics is added, IP address seen by the server), why, how long it is kept, and how to delete it. A GitHub Pages site or a Firebase Hosting page is fine.
- **Data Safety form changes:**
  - Declare **User IDs** (Firebase uid) and **App activity** (game actions), plus **Name** if nicknames are free text, plus **Crash logs / Diagnostics** once Crashlytics is added.
  - Data is shared with no third parties beyond service providers (Google, as processor).
  - Data is **encrypted in transit** (`wss://`).
  - Users **can request deletion**.
  - Update the form whenever an SDK is added (Analytics and AdMob later change it a lot).
- **Account deletion requirement:**
  - Apps that let users create an account must offer **in-app deletion** **and** a **web link** where users can request deletion of the account and its data. The web link goes into the Data Safety form.
  - Anonymous guest accounts are a grey area. The safe course is to treat them as accounts: add a "Delete my data" button (the server deletes Firestore docs, then calls `user.delete()`) and a simple web page or form.
- **User-generated content:**
  - Free-text nicknames and chat count as UGC. That requires accepting terms before posting, an **in-app report** control, **block user** for 1:1 interactions, and moderation.
  - **Mitigation:** at launch, use **preset emotes only** (no free chat). Nicknames get a length limit, a profanity filter and a "report player" option. Friends rooms that are code-only lower the risk, but do not exempt you.
- **Age rating (IARC questionnaire):**
  - Answer "Users can interact" = yes once online play exists.
  - Answer the "simulated gambling" question honestly. 29 has no real-money stakes, but card-game themes are sometimes flagged.
  - Set the **target audience to 13+ (or 16+/18+)** to stay out of the **Families** policy. Including under-13s brings strict ad and data rules.
  - No coin entry fees or pots (already in PLAN.md §6).
- **Other:**
  - Declare the `INTERNET` permission (already in Flutter release manifests by default; check it).
  - Add a "Network required" error state.
  - Expect a new review delay when online features are added.

---

## 6. Risks and mitigations

| Risk | Mitigation |
|---|---|
| A surprise cloud bill | Budget alerts, a Cloud Run spend cap, `max-instances=2`, `min-instances=0`, socket idle timeouts, Firestore rules that deny clients, a separate dev project |
| The application ID is changed after Firebase setup or the Play upload | Decide it in step 0; change `applicationId` before running `flutterfire configure` |
| No Dart Admin SDK, so the token check is wrong | Use a well-tested package or verify the JWT by hand with tests (wrong `aud`, expired, bad signature); use the Firebase Auth **emulator** in tests |
| Hidden-hand leak | The server sends only the `SeatView`; reuse the existing information-leak test; add a server test that checks every outgoing message contains no other seat's cards; never log full state at INFO level |
| Socket dropped by the 60-min timeout, an instance move, or a mobile network change | State lives in Firestore, not memory; resume using `stateVersion`; the client reconnects with backoff; test by killing the server mid-game |
| Race conditions (double moves, a bot timeout racing the player) | A Firestore transaction compare-and-set on `stateVersion` plus an `actionId` record for repeats (PLAN.md §5); a concurrency test with 2 server processes |
| Turn timers on a server that scales to zero | Store `turnDeadline` in the room document; enforce it lazily on the next message or reconnect, plus a Cloud Scheduler or Cloud Tasks job; no in-memory timers that would be lost |
| An anonymous uid is lost on reinstall | Prompt to link Google before M4 rewards; allow rejoining a room by code as a new uid if the old seat is still bot-controlled |
| Abuse: random people guess room codes | 6-digit codes plus rate limits per uid/IP, room expiry after 2 h of inactivity, the host can kick players, App Check later |
| Play policy rejection (deletion, UGC, Data Safety) | Ship emotes only, add a delete-data button and web page, a privacy policy and an accurate Data Safety form before the first online closed test |
| A region outage or high latency | One region near the users (`asia-south1`); accept this risk for a friends feature |
| Firestore cost growth at scale | Batch the reads in a commit; store an action log only if needed; remove ended rooms with a TTL policy |

### 6.1 Milestone breakdown for the friends feature
Each step ends with a check that you can verify yourself. Stop and review between steps (the step-by-step workflow).

| # | Step | Verification |
|---|---|---|
| F0 | **Prereqs:** permanent application ID set; GCP and Firebase projects; Anonymous Auth on; budget plus spend cap (§2) | `flutter build apk --debug` works with the new ID; the Billing page shows the budget and the cap |
| F1 | **Protocol and in-memory server:** `packages/protocol` (messages, `SeatView` JSON) and `server/` (`shelf` + `shelf_web_socket`) importing `engine_29`; create/join room by code; fake auth | `dart test` in server/: 4 scripted WebSocket clients play a full match; the leak test passes (no other seat's cards in any message) |
| F2 | **Real auth and persistent store:** Firebase ID-token check; room state in Firestore with the transactional compare-and-set, `actionId` record and `stateVersion` | Tests against the **Firebase emulators** (Auth + Firestore): duplicate `actionId` returns the stored outcome, a stale version is rejected, and 2 server processes racing on one room never both commit |
| F3 | **Reconnect, timeouts, bot takeover/reclaim** | A test kills a client socket mid-trick: a bot plays after 30 s, and the same uid reclaims the seat at the next trick boundary; restarting the server mid-game loses nothing |
| F4 | **Deploy to Cloud Run** (Dockerfile, `--timeout=3600 --max-instances=2 --min-instances=0`) | A `wss://…run.app` health check works; the scripted 4-client test passes against the deployed URL; the Billing report shows about $0 the next day |
| F5 | **App: Firebase init and anonymous sign-in**; offline mode still works without a network | On a real phone: first launch creates a uid (it appears in the Firebase console's Users list); airplane mode still runs a full offline match; `flutter test` passes |
| F6 | **App: lobby** (create room, show code, join by code, waiting room with seats/teams, host Start) | 2 phones plus 2 server-side test clients join one room; seats appear live on both phones |
| F7 | **App: online table** (renders `SeatView`, sends actions with `expectedVersion`/`actionId`, reconnect banner) | 4 real devices (or 2 devices plus 2 bots) finish a full match; turning airplane mode on and off mid-trick resumes correctly; force-closing and reopening the app rejoins the room |
| F8 | **Invites:** Android share sheet with a link (an App Link to `https://<domain>/r/123456` that opens the app, falling back to the Play listing) | Tapping the link on a second phone opens the app on the join screen with the code filled in |
| F9 | **Polish and compliance:** emotes, leave/kick, room expiry, error states, delete-data button and web page, privacy policy, Data Safety update, App Check (monitor mode) | The checklist in §5 is fully ticked; the delete button removes the Firestore docs and the Auth user (check in the console) |
| F10 | **Closed test with friends** on the Play closed track (M2b signed build) | A week of play with 4–8 testers with no stuck rooms; the billing report is within the budget; a crash-free rate above 99 % |

---

## 7. Sources
- Cloud Run pricing: https://cloud.google.com/run/pricing
- Cloud Run WebSockets (billing while open, 60-min timeout, 1,000 concurrent, external state): https://docs.cloud.google.com/run/docs/triggering/websockets
- Cloud Run session affinity (best effort): https://docs.cloud.google.com/run/docs/configuring/session-affinity
- Cloud Run max instances as a cost control: https://docs.cloud.google.com/run/docs/configuring/max-instances
- Spend cap budgets (Cloud Run supported): https://docs.cloud.google.com/billing/docs/how-to/budgets-spend-caps
- Disable billing via budget notifications: https://docs.cloud.google.com/billing/docs/how-to/disable-billing-with-notifications
- Budget alerts: https://cloud.google.com/billing/docs/how-to/budgets
- Firebase pricing plans (Spark/Blaze, Firestore quotas, Auth 50k MAU): https://firebase.google.com/docs/projects/billing/firebase-pricing-plans and https://firebase.google.com/pricing
- Firestore pricing: https://cloud.google.com/firestore/pricing
- Application ID cannot change after publishing: https://developer.android.com/build/configure-app-module
- Client authentication / SHA-1 for Google Sign-In: https://developers.google.com/android/guides/client-auth
- FlutterFire setup: https://firebase.google.com/docs/flutter/setup?platform=android
- Firebase anonymous auth (Flutter): https://firebase.google.com/docs/auth/flutter/anonymous-auth
- App Check for Flutter: https://firebase.google.com/docs/app-check/flutter/default-providers
- gcloud install (Windows): https://cloud.google.com/sdk/docs/install
- Play account deletion requirement: https://support.google.com/googleplay/android-developer/answer/13327111
- Play User Generated Content policy: https://support.google.com/googleplay/android-developer/answer/9876937 and https://support.google.com/googleplay/android-developer/answer/12923286
- Play Data Safety form: https://support.google.com/googleplay/android-developer/answer/10787469
- Fly.io pricing: https://fly.io/docs/about/pricing/ and https://fly.io/pricing-update/
- Render free tier spin-down: https://render.com/docs/free
- Nakama: https://heroiclabs.com/docs/nakama/
