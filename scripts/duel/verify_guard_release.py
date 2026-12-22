#!/usr/bin/env python3
"""Inspect accepted contact and the final view rig in CaptureLook --finish."""
import argparse
import csv
import math
from pathlib import Path

if __package__:
    from .verify_court_reach import audit, closest
    from .verify_wu_brace import check, peak, read
else:
    from verify_court_reach import audit, closest
    from verify_wu_brace import check, peak, read


def positions(row):
    p = [tuple(float(row[key+k]) for k in "XYZ")
         for key in ("heel","point","foeBase","foeTip")]
    check(all(math.isfinite(v) for a in p for v in a), "Non-finite weapon marker")
    check(min(math.dist(*p[:2]),math.dist(*p[2:])) > .05, "Missing weapon segment")
    return p


def validate(base, images=False):
    after = {r[0]: r for r in audit(base/"reach.csv") if r[1]==14}
    contact = read(base/"on_catch.csv")
    check(sorted((int(r["side"]),int(r["t"])) for r in contact)==[(-1,14),(1,14)],
          "Expected two accepted deflections on step 14")
    gaps = {}
    for r in contact:
        side=int(r["side"])
        distance,wu,other=closest(*positions(r))
        gaps[side]=(distance*1000,after[side][8],wu,other)
    groups={(s,test):{} for s in (1,-1) for test in ("tap","combo")}
    for row in read(base/"settle.csv"):
        key=int(row["side"]),row["test"]
        t=int(row["t"])
        check(key in groups and t not in groups[key],f"Invalid row {key} {t}")
        for name,value in row.items():
            if name not in ("test","file"):
                check(math.isfinite(float(value)),f"Invalid {name} at {key} {t}")
        groups[key][t]=row
        label=f"{key} {t}"
        check(19<=float(row["elbow"])<=100 and 0<=float(row["wrist"])<=32 and
              abs(float(row["roll"]))<=72.1, f"Joint limit {label}")
        check(abs(float(row["gripMM"])-135.67)<1.0, f"Wrist to socket drift {label}")
        check(-1.00001<=float(row["up"])<=1.00001,f"Blade direction {label}")
        check(row["file"]==f"arm_{key[0]}_{key[1]}_{t:03}.jpg",f"Wrong shot {label}")
        if images:
            with (base/row["file"]).open('rb') as src:
                check(src.read(2)==b'\xff\xd8',f"Invalid JPEG {label}")
                src.seek(-2,2)
                check(src.read()==b'\xff\xd9',f"Truncated JPEG {label}")

    measured=[]
    for (side,test),by_time in groups.items():
        tap=test=="tap"
        first,last=(6,35) if tap else (105,144)
        raise_at,release=(11,20) if tap else (113,129)
        label=f"{side} {test}"
        check(sorted(by_time)==list(range(first,last+1)),f"Incomplete {label}")
        ordered=[by_time[t] for t in range(first,last+1)]
        check(len({int(r["hp"]) for r in ordered})==1 and int(ordered[0]["hp"])==after[side][2],
              f"Unexpected damage {label}")
        if not tap:
            check(any(int(r["move"])==3 for r in ordered[:7]),f"Missing finisher {label}")
        for t in range(raise_at+3,release):
            check(float(by_time[t]["up"])>=math.cos(math.radians(25)),
                  f"Blade tilt in held guard {label} {t}")
        check(abs(float(ordered[-1]["up"])-.42)<.04, f"Did not settle {label}")
        for phase,t,n,limit in (("raise",raise_at,5,(.85,.21,51)),
                                ("lower",release,10,(.42,.14,32))):
            actual=peak(ordered,t-first,t-first+n)
            check(all(0<=v<=m for v,m in zip(actual,limit)),f"Discontinuity {label} {phase} {actual}")
            measured.append((side,test,phase,*actual))
    return gaps,measured


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--images",action="store_true",help="Require the original JPEGs")
    parser.add_argument("--csv",type=Path)
    args=parser.parse_args()
    gaps,metrics=validate(args.folder,args.images)
    print("Deflect step 14, centreline spacing in mm (not a mesh intersection test)")
    for side,(before,after,wu,other) in gaps.items():
        print(f"  {side:+d} at decision {before:.2f}, after feedback {after:.2f}, "
              f"closest fractions on Wu {wu:.3f}, opponent {other:.3f}")
    if args.csv:
        with args.csv.open('w',newline='',encoding='utf-8') as dst:
            writer=csv.writer(dst)
            writer.writerow("side test phase tipM wristM armDegrees".split())
            writer.writerows(metrics)
    print("Peak per-step changes, tip (m), wrist (m), upper arm (degrees)")
    for s,k,phase,*m in metrics:
        print(s,k,phase,*(round(v,3) for v in m))


if __name__=="__main__":
    main()
