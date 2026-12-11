# Testing guide (manual + performance)

Automated: `flutter analyze` and `flutter test` (45 tests, T1–T8). Everything below is manual.
Deep-link address used below: Trader 1 = `0xf5d81a135f756ca16544e53c20fc20643ec3ad53`.

## 1. Common checks (any platform)

| # | Do | Expect |
|---|----|--------|
| C1 | Launch, pick **Demo User A** | Watchlist: 5 wallets, label, short address, last trade time, status "Live" |
| C2 | Open Trader 1 | Full address, rows newest first: symbol, Buy/Sell, price, qty, notional ($), time |
| C3 | Type `BTC` in the symbol filter, toggle Buy / Sell | List filters instantly; typing stays smooth while trades arrive |
| C4 | Scroll down a bit and wait for a live trade | "N new trades" chip appears, scroll position and filter stay; tap chip → back to top |
| C5 | Scroll to the bottom repeatedly | Older pages load; at the end: "End of history…" or "Showing the latest 6000 trades" |
| C6 | On the wallet screen tap the bell (alert rule) → threshold `0` / `abc` / `-5` | Rejected with a message. Set `1` + enable |
| C7 | Wait for a live trade on that wallet | Alert in inbox, unread badge. Inbox = bell on the watchlist. Tap the alert → opens that wallet; badge drops |
| C8 | Kill and relaunch | Still signed in, rule + inbox + read state kept, no duplicate alerts for old trades |
| C9 | Profile icon → "Switch profile / sign out" → Demo User B | Empty inbox, no rules from A. A's alerts never appear for B |
| C10 | Profile icon → **Reset session (expire)** | Back to sign-in, subscriptions stopped |
| C11 | Turn network off 1 min, then on | Status "Reconnecting in Ns", then Live; missed trades backfilled ("Live · recovering") or a gap banner with Retry |

## 2. Android (emulator or device)

```
flutter build apk --debug
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```
| # | Do | Expect |
|---|----|--------|
| A0 | Physical phone: Developer options → USB debugging on, plug in, accept the prompt, `adb devices` | Device listed as `device` |
| A1 | Common checks C1–C11 | as above |
| A2 | **Deep link, app closed:** `adb shell am force-stop com.mochatrade.wallet_monitor` then `adb shell am start -a android.intent.action.VIEW -d "walletdemo://wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53"` | Opens Trader 1; Back → watchlist |
| A3 | **Deep link, backgrounded:** open Inbox, press Home, run the same `am start` | Trader 1 opens on top; Back → Inbox |
| A4 | **Deep link, open on another screen:** while on Trader 2, run it | Trader 1 pushed; Back → Trader 2 |
| A5 | **Signed out:** sign out, run link | Sign-in shows the pending wallet; pick profile → Trader 1. Cancel → link discarded |
| A6 | Bad link: `walletdemo://wallets/0x123` and `walletdemo://evil.com` | "Not found" screen with a button back to the watchlist |
| A7 | System Back / back gesture on every screen | Returns to previous screen; on watchlist it leaves the app |
| A8 | Tap the filter field | Keyboard does not cover the field or list; no overflow stripes |
| A9 | Home for 5 s, return | Nothing reconnects (grace 10 s), still Live |
| A10 | Home for 60 s, return | Same screen + filters; "Reconnecting/recovering" briefly, then Live |
| A11 | Airplane mode on/off | Reconnects right after network returns |

## 3. iOS (Simulator, needs Xcode)

```
open -a Simulator
flutter run -d <simulator-id>          # or: flutter build ios --simulator
xcrun simctl openurl booted "walletdemo://wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53"
```
Run C1–C11 and A2–A10 with `xcrun simctl openurl` instead of `adb`. Extra checks:
* Notch / home-indicator: nothing hidden under them (SafeArea).
* Back = top-left "<" button and left-edge swipe.
* Background: Cmd+Shift+H (Home). Kill: swipe up in the app switcher, or `xcrun simctl terminate booted com.mochatrade.walletMonitor`.

## 4. Web

```
flutter build web --release
python3 tool/serve_web.py 8080          # SPA fallback so /wallets/<addr> loads directly
```
| # | Do | Expect |
|---|----|--------|
| W1 | Common checks C1–C11 | as above |
| W2 | Open `http://localhost:8080/wallets/0xf5d81a135f756ca16544e53c20fc20643ec3ad53` signed out | Sign-in with destination → wallet after sign-in |
| W3 | Refresh (F5) on a wallet page | Same wallet reloads, still signed in |
| W4 | Browser Back / Forward | Normal history between watchlist, wallet, inbox |
| W5 | `/wallets/0x123` | Not-found screen, link back |
| W6 | Switch tab 10 s / 60 s, come back | 10 s: nothing reconnects. 60 s: recovery, then Live |
| W7 | DevTools → Network → Offline, then Online | Reconnecting → Live, backfill |

## 5. Performance

### Web (release build above, Chrome)
1. **FCP:** DevTools → Lighthouse → Performance (Navigation), or DevTools → Performance → reload.
   Console alternative: `performance.getEntriesByName('first-contentful-paint')[0].startTime`.
2. **Open wallet → first row:** open a wallet; the console prints two lines:
   `PERF open→first trade row: <ms> (from live snapshot)` — rows the WS snapshot already gave, and
   `PERF open→history rows rendered: <ms> (REST wait + parse <api>ms, render/other <ms>ms, N rows held)`.
   Use a wallet whose history isn't loaded yet (first open after a page load). Keep the tab visible:
   a hidden tab throttles frames and inflates the render number.
3. **Rendering:** DevTools → Performance → record while scrolling and typing a filter; look for long
   tasks (> 50 ms). DevTools → Rendering → "Frame Rendering Stats" for live FPS.
4. **Memory:** DevTools → Memory → heap snapshot, open/close a wallet 20×, snapshot again → no steady growth.

### Android (profile build, emulator or device)
```
flutter build apk --profile --dart-define=FRAME_LOG=true
adb install -r build/app/outputs/flutter-apk/app-profile.apk
# sign in once in the app, then:
tool/profile_android.sh mylabel        # → build/perf/android_mylabel.txt
```
The script records per phase (idle, flings, filter typing, 20 open/close cycles):
average UI and raster ms per frame, frame counts, rebuild counters, CPU %, and PSS memory.
Interactive alternative: `flutter run --profile` → press `v` → DevTools:
* **Performance** tab: frame chart while flinging; red bars = jank (> 16 ms at 60 Hz).
* **CPU Profiler**: record during scroll + live updates.
* **Memory**: watch heap while opening/closing a wallet 20×; it should return to the same level.
* Or on device: Developer options → "Profile HWUI rendering" → "On screen as bars".

### What to say about the environment
Emulator raster goes through host-GPU translation, so raster times are pessimistic; UI-thread time
is the useful number. Web: release build, local server, real Hyperliquid API over home internet,
so REST wait depends on the network and is reported separately from render time.

## 6. Measured on 2026-12-11
* Web release: FCP ~690 ms; open Trader 1 → first row 24 ms (snapshot); 2000-row history on screen 572 ms
  (541 ms REST + parse, 31 ms render); no long tasks.
* Android emulator, profile build: UI thread 0.9–2.3 ms/frame while flinging, ≤7 ms while typing a filter;
  memory flat over 20 open/close cycles (157 → 155 MB). Details in SPEC.md run log.

## 7. Physical Android device (2026-12-11)
Motorola Edge 50 Fusion · Android 16 · Snapdragon 7s Gen 2 · 12 GB RAM · 1080×2400 · 90 Hz while
measuring · **profile** APK (`--dart-define=FRAME_LOG=true`) · USB debugging · mobile data (Airtel LTE/5G).

| What | How measured | Result |
|---|---|---|
| Cold start → first frame (mobile "FCP") | `adb shell am start -W` (TotalTime), 4 runs | 763–1164 ms |
| Open wallet → first trade row | `PERF` log in logcat, 3 runs | 38–42 ms (rows from the live WS snapshot) |
| Open wallet → 2000-row REST history on screen | `PERF` log | 1.4 s and 5.7 s total; REST wait + parse 1.35 s / 5.67 s (mobile network), **render 48–50 ms** |
| Frames, scrolling/flinging | `tool/profile_android.sh` (FRAMELOG) | 281–423 frames per 5 s (~85 fps); UI 0.6–1.5 ms, raster 1.9–2.3 ms per frame |
| Frames, typing filter + Buy/Sell toggles while live | same | UI 1.3–1.6 ms, raster 2.3–2.5 ms |
| Frames, idle on a live feed | same | 6–8 frames per 5 s (only when a trade arrives); UI 1.6–2.8 ms |
| Frames, idle watchlist | same | 3–6 frames per 5 s, ~1 ms |
| CPU (`top`, % of one core) | same | idle 0–4 %, flinging 26–48 %, typing 35–39 % at peaks |
| Memory (PSS, `dumpsys meminfo`) | same + 40 extra open/close cycles | 150 MB start → 181 MB wallet open → ~227 MB once all 5 histories are loaded, then **226–234 MB over 60 more cycles (no steady growth)**; ~95 MB of it is GPU buffers ("Graphics") |
| Rebuilds | FRAMELOG counters | idle live feed: 2–4 list builds and 4–6 new rows per 5 s (only for new trades); flinging builds only rows coming on screen; watchlist idle: 0 list/row builds |

Functional checks on the same phone: first WebSocket connect failed on mobile data, the backoff
reconnected within seconds (all wallets Live) · deep link cold start → Trader 1 · deep link while
backgrounded → Trader 1 on top, Back → previous screen · `walletdemo://wallets/0x123` → Not found +
Back to watchlist · filter field stays visible above the keyboard · 25 s in background (grace 10 s) →
same screen, "BTC" + Buy filter kept, "Connecting…" then Live within 5 s, trades from the background
period backfilled.

Notes for the discussion: REST timings depend on the mobile network, so render time is reported
separately. Logcat on this phone keeps only 256 KB, so capture Flutter logs with
`adb logcat -s flutter:I > flutter.log` while testing (or raise it with `adb logcat -G 16M`, then set it back).
