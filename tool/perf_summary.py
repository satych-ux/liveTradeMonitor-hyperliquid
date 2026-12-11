"""Summarise build/perf/<label>.json and cpu_<label>.csv. Usage: python3 tool/perf_summary.py v1 [v2 ...]"""
import csv, json, os, sys
for label in sys.argv[1:]:
    print(f"=== {label}")
    p = f"build/perf/{label}.json"
    if not os.path.exists(p):
        print("  (no report)"); continue
    d = json.load(open(p))
    for k in ("scroll_live", "filter_live", "idle_live", "idle_static"):
        v = d.get(k)
        if not v: continue
        b, r = v["build_ms"], v["raster_ms"]
        print(f"  {k:12} frames={v['frames']:4}  UI avg {b['avg']:5} p90 {b['p90']:5} p99 {b['p99']:6} worst {b['worst']:6} >1.8ms {b['over_1_8ms']:3} >16.7ms {b['over_16_7ms']:2} | "
              f"raster avg {r['avg']:5} p90 {r['p90']:5} p99 {r['p99']:6} worst {r['worst']:6} >8.3ms {r['over_8_3ms']:3} >16.7ms {r['over_16_7ms']:2}")
        print(f"  {'':12} counters {v.get('counters')}")
    print("  memory", d.get("memory"))
    c = f"build/perf/cpu_{label}.csv"
    if os.path.exists(c):
        vals = [float(x["cpu_pct"]) for x in csv.DictReader(open(c)) if x["cpu_pct"]]
        if vals:
            vals.sort()
            print(f"  cpu% samples={len(vals)} avg={sum(vals)/len(vals):.1f} p90={vals[int(len(vals)*.9)]:.1f} max={vals[-1]:.1f}")
