# Wallet Monitor (Flutter · Android / iOS / Web)

Live monitor for up to 5 Hyperliquid wallets: watchlist, trade feed, threshold alerts.
Uses Hyperliquid's public REST (`https://api.hyperliquid.xyz/info`) and WebSocket
(`wss://api.hyperliquid.xyz/ws`) APIs directly. No backend, no keys, no signing.

More detail: [TESTING.md](TESTING.md) (step-by-step manual tests, profiling, full results) ·
[SPEC.md](SPEC.md) (task board, automated tests, run log).

## How to run locally
Requirements: Flutter 3.47.9 (stable) / Dart 3.13.7. Android SDK for Android, Xcode + iOS Simulator for iOS.
```
flutter pub get
flutter test                 # 45 automated tests (T1–T8)
```
**Web**
```
flutter run -d chrome                                            # dev
flutter build web --release && python3 tool/serve_web.py 8080   # release, http://localhost:8080
```
`tool/serve_web.py` adds the SPA fallback, so `/wallets/<addr>` works on direct load and refresh.

**Android** (emulator or device with USB debugging)
```
flutter run -d <android-id>
# or: flutter build apk --debug && adb install -r build/app/outputs/flutter-apk/app-debug.apk
```
Use a profile build for timing: `flutter build apk --profile` (TESTING.md §5).

**iOS** (Simulator, needs Xcode)
```
open -a Simulator
flutter run -d <ios-simulator-id>
```

**Using the app:** pick "Demo User A" or "Demo User B" on the sign-in screen. The profile menu (top right
of the watchlist) has "Switch profile / sign out" and "Reset session (expire)". Wallets are configured in
`lib/models/wallet.dart` (one list, max 5); any real Hyperliquid address works.

Deep link: `walletdemo://wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53` (web: `/wallets/<address>`).

## What I tested on each platform
**Web** (release build, Chrome, local server, real API)
* Sign-in, watchlist (all 5 wallets Live), trade feed, symbol and Buy/Sell filters, older-history paging,
  "N new trades" indicator, alerts + unread inbox, profile switch.
* Direct load and refresh of `/wallets/<addr>` (signed out → sign-in keeps the destination), browser Back,
  unknown address → not-found screen.
* Tab hidden 10 s → no reconnect, no REST; hidden 40 s → reconnect + windowed backfill, back to Live.
* Performance: FCP ~250–700 ms; open wallet → first row 24 ms (from the live snapshot); 2000-row REST
  history on screen 572 ms = 541 ms REST wait + parse + 31 ms render; no long tasks.

**Android** — emulator (API 36) and a physical Motorola Edge 50 Fusion (Android 16, mobile data)
* Watchlist, feed, filters, history paging and session restore on relaunch; deep links with the app closed, backgrounded and open on another screen
  (Back returns to the previous screen), invalid link → not-found, system Back, keyboard over the filter field.
* 25 s in background → same screen and filters, "Connecting…" then Live, missed trades backfilled.
  A failed first connect on mobile data recovered by itself (backoff).
* Performance on the phone (profile build): cold start → first frame 763–1164 ms; open wallet → first
  row 38–42 ms; history render 48–50 ms after the REST wait; flinging ~85 fps with UI 0.6–1.5 ms /
  raster 1.9–2.3 ms per frame; CPU idle 0–4 %; memory flat (226–234 MB) over 60 open/close cycles.

**iOS — not tested.** I couldn't run iOS: the machine I built this on has no Xcode / iOS Simulator set up,
so the iOS app was neither built nor run. The iOS project is configured (URL scheme `walletdemo` in
`ios/Runner/Info.plist`, same Dart code as Android). Please run it in the iOS Simulator on your side;
TESTING.md §3 lists the checks and the `xcrun simctl openurl` command for deep links.

## How to reproduce the measurements
Use release (web) or profile (mobile) builds for timing; debug builds are much slower.

**Web: FCP and open wallet → first trade row**
1. `flutter build web --release && python3 tool/serve_web.py 8080`, open `http://localhost:8080` in Chrome
   (keep the tab visible: hidden tabs throttle frames).
2. **FCP:** DevTools → Lighthouse → Performance, or DevTools → Performance → record a reload, or in the
   console: `performance.getEntriesByName('first-contentful-paint')[0].startTime`.
3. **Open → first row:** sign in, reload the page, open a wallet. The console prints:
   * `PERF open→first trade row: Nms (from live snapshot)`: rows the WebSocket snapshot already provided;
   * `PERF open→history rows rendered: Nms (REST wait + parse Ams, render/other Bms, N rows held)`: the
     REST history page, with API wait and render time separated.
   The same lines are `performance` marks (DevTools → Performance → Timings).
4. **Responsiveness / memory:** DevTools → Performance, record while scrolling and typing a filter (look
   for long tasks > 50 ms); DevTools → Memory, heap snapshot before and after opening/closing a wallet 20×.

**Android: frame times, CPU, memory**
* Interactive: `flutter run --profile -d <device>` → press `v` to open DevTools → Performance (frame chart
  while flinging a populated list and typing in the filter as trades arrive), CPU Profiler, Memory
  (open/close a wallet 20×; the heap should come back to the same level).
* Scripted (what produced the numbers above):
  ```
  flutter build apk --profile --dart-define=FRAME_LOG=true
  adb install -r build/app/outputs/flutter-apk/app-profile.apk   # then open the app and sign in once
  tool/profile_android.sh mylabel                                 # → build/perf/android_mylabel.txt
  ```
  It runs idle / fling / filter-typing / 20 open-close phases and logs, every 5 s, frame count, average
  UI and raster ms, rebuild counters, CPU % (`top`) and PSS memory (`dumpsys meminfo`). Tap coordinates
  assume a 1080×2400 screen.
* Cold start: `adb shell am force-stop com.mochatrade.wallet_monitor && adb shell am start -W -n com.mochatrade.wallet_monitor/.MainActivity` (TotalTime).
* Open → first row: the same `PERF` lines appear in `adb logcat -s flutter:I`.
* On-device alternative: Developer options → "Profile HWUI rendering" → "On screen as bars".

**iOS:** `flutter run --profile -d <simulator>` → DevTools, as for Android. Simulator timings reflect the
Mac, not a phone.

## Known gaps and trade-offs
* **iOS untested** (see above).
* **List cap:** each wallet keeps the newest 6000 fills in memory; past that, scrolling stops and the
  footer says "Showing the latest 6000 trades" (keeps memory and per-update merge cost bounded).
* **Recovery cap:** after a disconnect, recovery fetches at most 3 pages (6000 fills) so one busy wallet
  can't use up the shared rate-limit budget; anything beyond shows "Some trades may be missing after
  <time>" with Retry.
* **Recovery paging assumption:** forward recovery assumes a truncated `userFillsByTime` page keeps the
  oldest rows of the window (not stated in the API docs). Older-history paging doesn't rely on this: it
  shrinks the window until the page isn't truncated.
* **Alerts:** only for live fills while the app is in the foreground (as specified); a live fill more than
  60 s older than the checkpoint watermark is treated as already processed.
* **Live floods:** every live message merges into the sorted list (O(n), n ≤ 6000). Fine at measured
  rates; batching live fills per ~50 ms is the planned fix if profiling ever shows it.
* **Measurements:** emulator raster times are pessimistic (host-GPU translation); REST times depend on
  the network, so render time is reported separately.

## Deep links
* Android: `adb shell am start -a android.intent.action.VIEW -d "walletdemo://wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53"`
* iOS Simulator: `xcrun simctl openurl booted "walletdemo://wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53"`
* Web: `http://localhost:8080/wallets/0xf5d8…ad53`

Only `walletdemo://wallets/<40-hex address>` is accepted; anything else → "not found" screen
with a route back to the watchlist. Links never select a profile. Signed out → sign-in shows the
pending destination; Cancel discards it. Running app → link is *pushed* so Back returns to the
previous screen; cold start → stack is watchlist → wallet.

## Code structure (MVVM)
```
lib/
  models/       plain data + pure logic, no Flutter
                wallet.dart (WalletConfig, max 5) · fill.dart (Fill, parsing) ·
                fill_store.dart (FillStore, FeedFilter, FilteredFeed) ·
                alert.dart (AlertRule, AlertItem, AlertCheckpoint) · demo_profile.dart
  services/     talk to the outside world
                hyperliquid_api.dart (REST + RateLimiter) · hyperliquid_socket.dart (WebSocket) ·
                local_storage.dart (SharedPreferences, StorageKeys) · history_loader.dart (paging, recovery)
  view_models/  Cubits with Equatable states, what the views listen to
                session_view_model.dart · wallet_view_model.dart (one per wallet) ·
                connection_view_model.dart · alerts_view_model.dart ·
                wallet_monitor.dart (per profile: owns the socket and drives the wallet view models)
  views/        widgets only: screens, FillRow, WalletStatus, formatting
  app/          app widget, router, deep-link checks, perf counters
```
Views read view models and call their methods. View models use services and models. Models
and services never import views.

## Data flow
1. Sign-in creates a `WalletMonitor` (per profile). It opens **one** WebSocket and subscribes
   `userFills` for every configured wallet (ping 30 s, stale-detect 75 s, backoff 1→30 s + jitter).
2. The WS **snapshot** fills the watchlist. If a snapshot has no in-scope fill, one REST
   `userFills` call finds the real latest perp trade (empty state only after REST confirms).
3. Opening a wallet loads REST `userFills` (latest 2000) once per session; scrolling down pages
   older history with `userFillsByTime` (adaptive window, shrinks if a page hits the 2000 cap,
   stops when the API's retained history ends).
4. All sources merge into a per-wallet `FillStore` keyed by `tid` → no duplicates at the
   history/snapshot/live boundary regardless of arrival order. Retention capped at 6000 rows; once full,
   paging stops (no repeat requests) and the footer says "Showing the latest 6000 trades".
5. On reconnect/resume: snapshot is merged; if it doesn't reach back to the newest fill we held
   (or the wallet's history is loaded), `recoverSince` backfills via REST. Unrecoverable spans
   (API cap, errors) show a warning + Retry instead of pretending to be in sync.
6. Scope filter: perps on the original venue only — excludes `@N` / `A/B` spot and `dex:COIN`.

## Alerts & checkpoint
* Rule per (profile, wallet): threshold (finite > 0), enabled, `activatedAt`.
* Only **non-snapshot WS messages while foreground** are evaluated. History, snapshots and
  backfills never alert. Fills with `time < activatedAt` never alert.
* Checkpoint per (profile, wallet) = `{watermark, tids}`: watermark = newest fill time seen on
  the stream (snapshot or live); `tids` = processed trade ids within 60 s of the watermark
  (≤500). A fill is "processed" if its tid is in the set or it is older than watermark−60 s.
  Snapshots advance it too, so a reconnect/relaunch replay can't alert again; same-millisecond
  fills are told apart by tid.
* Inbox bounded to 100, unread count, read state persisted. Storage keys
  `v1:<profile>:rule|ckpt:<wallet>` and `v1:<profile>:inbox` (SharedPreferences / localStorage).

## Security / isolation
* Sign-out, profile switch and "Reset session" dispose the service: socket closed, timers
  cancelled, listeners removed. Every async continuation checks the disposed flag / request
  token, so late responses can't repopulate a screen or fire another profile's alerts.
* API strings rendered as plain `Text`; malformed JSON/fields dropped without crashing.
* `next` after sign-in only accepts internal paths (no open redirect).

## Lifecycle
`AppLifecycleListener`: hide → alerts stop at once; socket + timers stop after a grace period
(web 30 s, mobile 10 s), so quick tab/app switches cost nothing. Show → if the socket was
paused (or the OS froze the grace timer) a fresh socket connects; the WS snapshot is only the
latest 30 fills, so wallets whose snapshot doesn't reach back are backfilled with
`userFillsByTime(<newest held before gap>, now)` — one at a time, on-screen wallet first.
Status: "Reconnecting in Ns" / "Live · queued" / "Live · recovering" /
"Live · waiting (rate limit ~Ns)" / gap warning with Retry.
Connectivity regained → immediate reconnect. Screen + filters survive (filters live on the
wallet feed).

## Performance notes
* State: Bloc/Cubit with Equatable states (`SessionViewModel`, per-wallet `WalletViewModel`, `ConnectionViewModel`,
  `AlertsViewModel`, `ScrollFreezeCubit`). Widgets subscribe narrowly with `BlocSelector` / `buildWhen` /
  `listenWhen`, so a fill on one wallet never rebuilds another, and a status change never rebuilds rows.
* Trade rows are drawn by a `CustomPainter` from an LRU cache of laid-out `TextPainter`s (160 entries),
  with a `Semantics` label for accessibility. Row widgets are cached per fill and keyed by `tid`, so a
  live update builds only the new row (test T6.6). The list uses a fixed `itemExtent`,
  `findChildIndexCallback` and `RepaintBoundary`s around the header and the list; the status dot is a
  `CustomPainter`.
* Times are absolute (no "x ago"), so nothing needs a ticking timer: a static screen produces 0 frames.
* REST JSON (≈1 MB for 2000 fills) is decoded and parsed via `compute`. Older rows are held back while
  scrolled ("N new trades").
* Profiling (Android, profile build):
  `flutter build apk --profile --dart-define=FRAME_LOG=true`, install it, sign in once, then run
  `tool/profile_android.sh <label>`. It logs per-5 s frame count, average UI and raster ms, and
  rebuild counters per phase, plus PSS memory over 20 open/close cycles and CPU %.
  Results are in SPEC.md (T8). There is also an `integration_test/perf_test.dart` + `test_driver/perf_driver.dart`
  harness: `flutter drive --profile` writes `build/perf/<PERF_LABEL>.json`.
* Web: the wallet screen logs `PERF open→first trade row` to the console; FCP is in Chrome DevTools →
  Performance on `build/web` served by `tool/serve_web.py`.
