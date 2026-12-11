#!/bin/sh
# Samples CPU% / RSS of the app process once a second while it runs.
# Usage: tool/cpu_sample.sh <out.csv>
OUT=${1:-build/perf/cpu.csv}
PKG=com.mochatrade.wallet_monitor
mkdir -p "$(dirname "$OUT")"; echo "t,cpu_pct,rss_kb" > "$OUT"
i=0
while [ $i -lt 400 ]; do
  PID=$(adb shell pidof $PKG 2>/dev/null | tr -d '\r')
  if [ -n "$PID" ]; then
    adb shell top -b -n 1 -p "$PID" 2>/dev/null | awk -v t=$i -v pid="$PID" '$1==pid {print t","$9","$6}' >> "$OUT"
  fi
  i=$((i+1)); sleep 1
done
