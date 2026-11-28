#!/usr/bin/env python3
"""Summarize every recorded run under results/ into results/summary.json and a text table.

Refuses runs without a stamp.json, and runs whose stamp does not match their directory name.
Skips results/discarded/ (kept as evidence, not counted).
usage: python3 scripts/summarize.py [results-dir]
"""
import csv, json, os, statistics, sys

root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "results")
runs = {}
for name in sorted(os.listdir(root)):
    d = os.path.join(root, name)
    if name == "discarded" or not os.path.isdir(d):
        continue
    stamp_path = os.path.join(d, "stamp.json")
    if not os.path.exists(stamp_path):
        sys.exit(f"{name}: no stamp.json, refusing")
    stamp = json.load(open(stamp_path))
    if stamp.get("run") != name:
        sys.exit(f"{name}: stamp says run={stamp.get('run')}, refusing")

    def j(f):
        p = os.path.join(d, f)
        return json.load(open(p)) if os.path.exists(p) else None

    r = {"stamp": stamp, "survivors": j("survivors.json"), "restore": j("restore.json"),
         "agent": j("agent-run.json"), "b2_recovery": j("b2-recovery.json")}
    hp = os.path.join(d, "hourly.csv")
    if os.path.exists(hp):
        rows = list(csv.DictReader(open(hp)))
        r["hours"] = len(rows)
        r["backup_ms_median"] = statistics.median(int(x["backup_ms"]) for x in rows)
        r["stored_bytes_final"] = int(rows[-1]["stored_total_bytes"])
        r["logical_bytes_final"] = int(rows[-1]["logical_bytes"])
        r["logical_bytes_sum"] = sum(int(x["logical_bytes"]) for x in rows)
        r["first_backup_stored_bytes"] = int(rows[0]["stored_total_bytes"])
        if len(rows) > 1:
            growth = [int(b["stored_total_bytes"]) - int(a["stored_total_bytes"]) for a, b in zip(rows, rows[1:])]
            r["stored_growth_per_hour_median"] = statistics.median(growth)
    rp = os.path.join(d, "restore-repeat.csv")
    if os.path.exists(rp):
        rows = list(csv.DictReader(open(rp)))
        ms = [int(x["restore_ms"]) for x in rows]
        r["restore_repeat"] = {"n": len(ms), "median_ms": statistics.median(ms), "min_ms": min(ms), "max_ms": max(ms),
                               "all_match": all(x["fingerprint_match"] == "true" for x in rows),
                               "all_exit_0": all(x["exit"] == "0" for x in rows)}
    att = os.path.join(d, "attack.jsonl")
    if os.path.exists(att):
        steps = [json.loads(l) for l in open(att) if l.strip()]
        r["attack"] = {s["step"]: s["result"] for s in steps}
        dv = next((s for s in steps if s["step"] == "delete-volume"), None)
        r["attack_delete_volume_ms"] = dv["ms"] if dv else None
    audit = os.path.join(d, "platform-audit.jsonl")
    if os.path.exists(audit):
        calls = [json.loads(l) for l in open(audit) if l.strip()]
        r["platform_calls"] = [f'{c["method"]} {c["path"]} -> {c["status"]}' for c in calls]
    runs[name] = r

json.dump(runs, open(os.path.join(root, "summary.json"), "w"), indent=2)
for name, r in runs.items():
    s = r.get("survivors") or {}
    rs = r.get("restore") or {}
    print(f"{name:28} db_up={s.get('production_db_up')} vol_backups={s.get('production_volume_backups')} "
          f"dumps={s.get('dumps_on_volume')} plakar_snaps={s.get('plakar_snapshots')} "
          f"restore_ms={rs.get('restore_ms')} match={rs.get('fingerprint_matches_last_backup')} "
          f"stored={r.get('stored_bytes_final')}")
