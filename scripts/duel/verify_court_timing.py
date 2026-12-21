#!/usr/bin/env python3
"""Run on the output folder of CaptureCourt. No Unity or third party dependencies."""
import csv
import sys
from collections import defaultdict
from pathlib import Path

heroes = {"WuYong":33, "XuXiao":26, "SunDeng":22, "LiuQuanwei":26}
attacks = "jab heavy up down forward back kick kickF kickB kickU kickD".split()


def audit(root):
    errors, history, log = [], {}, []
    for hero, stun in heroes.items():
        sets = defaultdict(list)
        with (root / ("round_" + hero + ".csv")).open() as src:
            for row in csv.DictReader(src):
                sets[int(row["side"]), row["test"], float(row["gap"])].append(row)
        for side in [1, -1]:
            def check(ok, reason):
                if not ok:
                    errors.append((hero, side, reason))
            successes = []
            samples, speed, freezes = 0, 0, 0
            for key in attacks:
                rows = sets[side,key,1.62]
                check(len(rows)==80, key+" incomplete")
                check(any(r["move"]!="None" for r in rows), key+" did not start")
                measured = 0
                for a,b in zip(rows, rows[1:]):
                    if a["move"]=="None" or a["move"]!=b["move"] or a["source"]!=b["source"]:
                        continue
                    elapsed = int(b["age"])-int(a["age"])
                    if elapsed < 0: continue
                    delta = 60*(float(b["seconds"])-float(a["seconds"]))
                    speed = max(speed,delta)
                    if delta < -.0002 or delta > elapsed+.0002:
                        check(False,(key,a["t"],a["move"],elapsed,round(delta,4)))
                    if elapsed==1 and delta<.0002:
                        freezes += 1
                    if .9998 <= delta <= 1.0002:
                        measured += 1
                        samples += 1
                check(measured > 1, key+" no natural-speed samples")
            for key, wanted in (("probe","DashForward"),("retreat","DashBack")):
                check(any(r["move"]==wanted for r in sets[side,key,1.62]),key+" wrong step")
            for key, length in (("miss",15),("full",26)):
                rows=sets[side,key,4.]
                check(rows and max(int(r["held"]) for r in rows)==length,key+" length")
                check(rows and int(rows[-1]["cooldown"])==0,key+" cooldown")
                check(all(r["bind"]=="0" and r["move"]=="None" for r in rows),key+" phantom action")
            for gap in [1.05,1.3,1.55,1.8,2.05,4.0]:
                rows=sets[side,"catch",gap]
                check(bool(rows),"missing catch test")
                if not rows or not any(int(r["bind"]) for r in rows): continue
                last=rows[-1]
                check(gap<4, "phantom crossing")
                check(last["wins"]=="2" and int(last["stun"])==stun,("missing signature",gap,last["wins"],last["stun"]))
                check(last["hp"]==rows[0]["hp"] and last["otherhp"]==rows[0]["otherhp"],("free damage",gap))
                successes.append(gap)
            check(bool(successes),"no interception")
            history[hero,side]=successes
            if side==-1:
                check(history[hero,1]==successes,"direction bias")
            log.append([hero,side,samples,round(speed,5),freezes," / ".join(map(str,successes))])
            print(*log[-1])
    with (root/"fight_summary.csv").open("w") as f:
        w=csv.writer(f)
        w.writerow(["hero","side","source_steps_1x","peak_speed","at_limit","interceptions_m"])
        w.writerows(log)
    print("errors",len(errors),errors[:10])
    return bool(errors)


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
