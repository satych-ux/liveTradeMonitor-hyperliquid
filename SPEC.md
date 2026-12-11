# Wallet Monitor — Spec & Task Board

Source of truth: `Mochatrade_Frontend_Assignment.md`. This file breaks it into tasks.
Each task lists acceptance test cases (IDs). A task is **Done** only when every
test ID passes (`flutter test`) **and** the reviewer gives the go-ahead.

Status legend: `TESTS PASS (awaiting review)` · `TESTS PASS (awaiting review)` · `DONE`

---

## Architecture (data flow)

```
models/wallet.dart ─┐
                     ▼
 HyperliquidApi (REST, rate-limited) ──┐
                                  ▼
 HyperliquidSocket (1 WS, all wallets) ─► WalletMonitor (per signed-in profile, epoch-guarded)
                                  │   ├─ WalletViewModel  (per wallet: FillStore + status)
                                  │   └─ AlertsViewModel (rules, checkpoints, inbox)
                                  ▼
                            UI (go_router) — Watchlist / WalletScreen / Inbox / Alerts
```

* One WebSocket for all ≤5 wallets (`userFills` subscription each). Ping every 30 s,
  reconnect with exponential backoff + jitter (1 s → 30 s cap). Paused when app
  is backgrounded; resumed (and history refreshed) on foreground.
* Fill identity = `tid` (Hyperliquid trade id, unique per user fill). All sources
  (REST history, WS snapshot, WS live, recovery backfill) merge into one
  `FillStore` per wallet keyed by `tid` → no duplicates at any boundary, arrival
  order irrelevant.
* Scope filter: only USDC perp fills on the original venue → coin is not spot
  (`@N`, `A/B`) and not a HIP-3 dex coin (`dex:COIN`).
* Every async result is tagged with the `WalletMonitor` epoch; after sign-out /
  profile switch the old service is disposed and late results are dropped.

---

## T1 — Models, parsing, config  · `TESTS PASS (awaiting review)`
* Fill parsed defensively from API JSON; malformed entries dropped, never throw.
* `notional = px × sz` (USD). Side `B` = Buy, `A` = Sell.
* Wallet config: single editable file, lower-cased, validated, max 5.

| ID | Test |
|----|------|
| T1.1 | Parses a real-shaped fill (coin, px, sz, side, time, tid, hash, dir) |
| T1.2 | Malformed fills (missing/NaN/negative px, bad side, wrong types) → null, no throw |
| T1.3 | Notional = px × sz |
| T1.4 | Scope: `BTC` in; `@107`, `PURR/USDC`, `xyz:TSLA` out |
| T1.5 | Address validation + config invariants (≤5, unique, valid) |
| T1.6 | `parseFillList` tolerates non-list / mixed garbage |

## T2 — FillStore: merge, dedupe, cap, pagination, filtering  · `TESTS PASS (awaiting review)`
| ID | Test |
|----|------|
| T2.1 | Merge keeps newest-first order across out-of-order batches |
| T2.2 | Overlapping snapshot + history + live → no duplicates; returns only new |
| T2.3 | Retention cap drops oldest |
| T2.4 | Filter by symbol (case-insensitive prefix) and side; cached view invalidated on change |
| T2.5 | Older-page fetch: adaptive window, stops on end-of-history, handles truncated (2000) pages |
| T2.6 | Recovery backfill pages forward from last known fill; marks gap when it fails/limit hit |

## T3 — WebSocket client  · `TESTS PASS (awaiting review)`
| ID | Test |
|----|------|
| T3.1 | Subscribes `userFills` for each wallet on connect; acks mark wallet live |
| T3.2 | Snapshot vs live messages routed with `isSnapshot` flag |
| T3.3 | On close/error: reconnect with growing backoff (no tight loop) |
| T3.4 | Malformed frames ignored without crashing |
| T3.5 | `pause()` closes socket & timers; `dispose()` leaves no timers |

## T4 — Alerts, checkpoints, persistence, profiles  · `TESTS PASS (awaiting review)`
Checkpoint (per profile+wallet) = `{watermark: newest processed live fill time,
tids: bounded set of processed tids with time ≥ watermark − 60 s}`. Rule stores
`activatedAt` (time enabled / threshold changed).
| ID | Test |
|----|------|
| T4.1 | Threshold validation: finite, > 0 |
| T4.2 | Live fill ≥ threshold on enabled rule → one alert; below → none |
| T4.3 | Snapshot/history/backfill fills never alert |
| T4.4 | Fill older than rule activation → no alert |
| T4.5 | Same fill redelivered (reconnect / relaunch) → no second alert |
| T4.6 | Inbox bounded, unread count, mark read; persisted & restored |
| T4.7 | Profiles isolated: rules / inbox / checkpoints separate |
| T4.9 | Checkpoint writes batched (≤1 per 2 s); saved at once on new alert, app hide, sign-out |

## T7 — Fast, cheap resume & recovery (from review: slow recovery after tab switch)  · `TESTS PASS (awaiting review)`
Cause found: the WS snapshot holds only 30 fills, so busy wallets always needed REST
backfill on reconnect; each backfill used a full `userFills` page (worst-case 120
weight) fired in parallel, and the client limiter (1000/min) then stalled them ~60 s.
Fix: hide grace period (web 30 s, mobile 10 s; forced fresh socket if the OS froze us),
windowed `userFillsByTime(since, now)` recovery charged by real row count, recoveries
run one at a time with the on-screen wallet first, and a "waiting (rate limit)" /
"queued" status.
| ID | Test |
|----|------|
| T7.1 | Hidden shorter than grace → socket kept, no reconnect, no REST |
| T7.2 | Live fill while hidden → history only, never alerts (also on replay) |
| T7.3 | Hidden longer than grace → paused; resume recovers from pre-gap time via windowed query |
| T7.4 | Recoveries sequential; other wallet shows queued; no request burst |
| T7.5 | Limiter: base weight reserved, row cost charged after; waits instead of 429 |
| T7.6 | Focused wallet jumps the recovery queue |
| T7.7 | List full (6000 rows): scrolling stops paging, no repeated requests |
| T2.6 (updated) | Recovery requests only the missed window |

## T5 — Navigation, links, session  · `TESTS PASS (awaiting review)`
| ID | Test |
|----|------|
| T5.1 | `walletdemo://wallets/<addr>` and `/wallets/<addr>` parse; other schemes/hosts/paths rejected |
| T5.2 | Signed out + link → sign-in with retained destination; cancel discards |
| T5.3 | `next` param only accepts internal wallet paths (no open redirect) |
| T5.4 | Unknown wallet → error screen with route to watchlist |
| T5.5 | Sign-out disposes monitor; late results dropped (epoch) |

## T6 — UI screens & lifecycle (widget + manual)  · `TESTS PASS (awaiting review)`
| ID | Test |
|----|------|
| T6.1 | Sign-in screen lists two profiles; selecting one shows watchlist |
| T6.2 | Watchlist row: label, short address, last trade, connection status, empty state |
| T6.3 | Wallet screen: full address, rows with symbol/side/px/qty/notional/time, filters |
| T6.4 | New trades while scrolled → indicator; tap returns to top; filters kept |
| M1 | (manual, reviewer) Background → resume shows recovery status, refreshes, resumes |
| M2 | (manual, reviewer) Deep link cold / background / other-screen on Android emulator |
| M3 | (manual) Web direct load + refresh of `/wallets/<addr>` — verified on release build: signed-out load → sign-in with destination → wallet after sign-in |
| M4 | (manual) Perf — web open→first row logged in console (`PERF …`); Android frame timing pending reviewer run |

## T8 — Rebuild/repaint optimisation, Bloc/Cubit, profiling  · `TESTS PASS (awaiting review)`
State: `SessionViewModel`, `WalletViewModel`/`ConnectionViewModel`/`AlertsViewModel`/`ScrollFreezeCubit` cubits,
Equatable states, MVVM folders (models / services / view_models / views); widgets subscribe via `BlocSelector` / `buildWhen` / `listenWhen`.
| ID | Test |
|----|------|
| T6.5 | Frozen list + live fills + status ack + rule change → 0 row rebuilds; unfreeze rebuilds |
| T6.6 | Live fill at top builds only the new row (cached, keyed row widgets) |
| P1 | (profile, Android emulator) `tool/profile_android.sh <label>` — UI ≤ ~2 ms avg per frame in all phases; flat memory over 20 open/close cycles |

## Run log
* 2026-12-10: `flutter analyze` clean; `flutter test` 34/34 pass; `flutter build web --release` ✓;
  `flutter build apk --debug` ✓. iOS not built: Xcode is not installed on the dev Mac.
* Live check (web release, real API): watchlist live for all 5 wallets; Trader 5 (mostly
  HIP-3 fills) correctly shows its last perp trade via REST fallback; $100 alert on
  Trader 1 produced live alerts + unread badge.
* 2026-12-10 (T7): 40/40 tests pass. Web release, simulated visibility change:
  10 s hide → 0 REST requests; 40 s hide → 3 sequential windowed requests, all done
  1.4 s after resume, every wallet back to Live.
* 2026-12-10 (T8): 42/42 tests pass. Profile build on the Android emulator (API 36, 60 Hz, Impeller/GLES),
  real app with live data, `tool/profile_android.sh`:
  | phase | before (v1, widget rows) UI avg / raster avg | after (v3, painted rows) UI avg / raster avg |
  |---|---|---|
  | live feed scroll/flings | 3.2–3.8 ms / 16.7–18 ms (p99 UI 25–33 ms) | 0.4–0.75 ms / 1.6–5 ms |
  | filter typing + side toggles | 1.5–1.9 ms / 22 ms | 0.5–1.7 ms / 1.9–6.3 ms |
  | live feed idle (≈2 fills/s) | 0.3–0.6 ms | 1.6–2.6 ms per frame, only ~2 frames/s |
  | static screen idle | — | 0 frames |
  Memory (PSS): wallet open 158 MB → after 20 open/close cycles 155 MB (no growth). CPU idle 0–4 %,
  flings ≈12 %. The v1 numbers came from the `integration_test` harness (`perf_test.dart`), which itself
  adds raster cost. Emulator raster goes through host-GPU translation, so it isn't representative of a real device.
* 2026-12-10 (refactor): MVVM folder layout, readable names (e.g. `WalletViewModel`, `HyperliquidSocket`,
  `formatUsd`), session Bloc events replaced by a 2-method Cubit, tuple selectors replaced by `buildWhen`,
  hand-rolled list cache removed. `flutter analyze` clean, 42/42 tests pass.
* 2026-12-11: T7.7 added — list full at 6000 rows: scrolling no longer re-requests the same
  (immediately trimmed) older page; footer shows the limit. Constructors simplified. `flutter analyze` clean, 45/45 tests pass.
* 2026-12-11 (pre-submission sanity): `flutter pub get`; analyze clean; 45/45 tests; `flutter build web --release`,
  `flutter build apk --debug`, `flutter build apk --profile` all ✓. Perf log now also fires when the snapshot
  already gave rows before the wallet was opened, and logs REST history render separately.
  * Web (release, `tool/serve_web.py`, Chrome in the desktop app's browser pane, home internet, real API):
    FCP 688–700 ms. Open Trader 1 → first row 24 ms (from live snapshot); → REST history (2000 rows) on screen
    572 ms = 541 ms REST wait + parse, 31 ms render. Trader 3 (647 rows): 1017 ms = 949 + 68. No long tasks (>50 ms).
  * Android emulator (API 36, 1080×2400, profile APK, `tool/profile_android.sh final_1211`): UI avg 0.9–2.3 ms/frame
    while flinging (124–245 frames per 5 s), 1.2–7 ms while typing a filter; raster 4–45 ms (emulator host-GPU
    translation, not representative). CPU idle 0–8 %, flings 28–39 %. PSS 135 MB → 157 MB after first 5 open/close
    cycles (each wallet's history loaded once) → 155 MB after 20 cycles: flat.
  * Android deep links: cold start → Trader 1; from Trader 2 → Trader 1 pushed, Back → Trader 2;
    `walletdemo://wallets/0x123` → Not found + Back to watchlist.
* 2026-12-11 (physical device): Motorola Edge 50 Fusion, Android 16, profile APK, mobile data. Cold start
  763–1164 ms; open→first row 38–42 ms (snapshot); 2000-row history render 48–50 ms after a 1.35–5.7 s REST
  wait; flings ~85 fps with UI 0.6–1.5 ms / raster 1.9–2.3 ms; CPU idle 0–4 %, flings ≤48 % of one core;
  PSS plateau 226–234 MB over 60 open/close cycles. Deep links (cold, background, bad link), keyboard,
  25 s background → resume with filters kept and backfill: all ✓. Full table in TESTING.md §7.
