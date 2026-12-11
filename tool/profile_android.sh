#!/bin/bash
# Reproducible on-device profiling of the real app (no test harness).
# Prereqs: profile APK built with --dart-define=FRAME_LOG=true and installed,
#          a profile already signed in (session restores on launch).
# Usage: tool/profile_android.sh <label>     (coordinates: 1080x2400 emulator)
LABEL=${1:-run}; OUT=build/perf/android_$LABEL.txt; PKG=com.mochatrade.wallet_monitor
mkdir -p build/perf; : > "$OUT"
cpu() { local pid; pid=$(adb shell pidof $PKG | tr -d '\r'); adb shell top -b -n 1 -p "$pid" | awk -v p="$pid" '$1==p{print $9}'; }
pss() { adb shell dumpsys meminfo $PKG | awk '/TOTAL PSS:/{print $3; exit}'; }
phase() { # name seconds command...
  local name=$1 secs=$2; shift 2
  adb logcat -c; local samples=""
  ( "$@" ) & local job=$!
  for ((i=0;i<secs;i++)); do samples+="$(cpu) "; sleep 1; done
  wait $job 2>/dev/null
  sleep 0.2
  echo "== $name  cpu%: $samples" >> "$OUT"
  adb logcat -d | grep FRAMELOG | sed 's/.*FRAMELOG/  /' >> "$OUT"
}
idle() { sleep "$1"; }
flings() { for i in 1 2 3 4 5 6; do adb shell input swipe 540 1900 540 700 120; sleep 0.5; done
           for i in 1 2 3 4 5 6; do adb shell input swipe 540 700 540 1900 120; sleep 0.5; done; }
typing() { adb shell input tap 300 527; sleep 0.5
           for q in B T C; do adb shell input text $q; sleep 0.6; done
           for i in 1 2 3; do adb shell input keyevent 67; sleep 0.6; done
           adb shell input keyevent 111; sleep 0.3
           for x in 786 953 618 786 618; do adb shell input tap $x 527; sleep 0.6; done; }

adb shell am force-stop $PKG; adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
echo "PSS_start_kb $(pss)" >> "$OUT"
phase watchlist_idle 10 idle 10
adb shell input tap 300 320; sleep 5
echo "PSS_wallet_open_kb $(pss)" >> "$OUT"
phase feed_idle_live 10 idle 10
phase feed_flings 10 flings
phase feed_filter_typing 10 typing
adb shell input keyevent 4; sleep 2
echo "PSS_after_close_kb $(pss)" >> "$OUT"
for c in $(seq 1 20); do
  y=$((320 + ((c - 1) % 5) * 231)); adb shell input tap 300 $y; sleep 1.2; adb shell input keyevent 4; sleep 0.8
  [ $c -eq 5 ] && { sleep 2; echo "PSS_after_5_cycles_kb $(pss)" >> "$OUT"; }
done
sleep 3; echo "PSS_after_20_cycles_kb $(pss)" >> "$OUT"
cat "$OUT"
