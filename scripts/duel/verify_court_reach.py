#!/usr/bin/env python3
"""Compare final-rig 3D blade segments with projected distances at Wu's deflection.

These are straight segments between the guard and tip markers after the tick.
They do not reconstruct the curved edge, skin surface, swept path, or damage.
"""
import argparse
import csv
import math
from pathlib import Path

def delta(p, q):
    return tuple(x-y for x,y in zip(p,q))


def dot(a, b):
    return sum(x*y for x,y in zip(a,b))


def at(origin, direction, t):
    return tuple(x+t*y for x,y in zip(origin,direction))


def projection(point, origin, direction):
    den = dot(direction, direction)
    if den < 1.e-14:
        return 0.
    return max(0., min(1., dot(delta(point, origin), direction) / den))


def closest(a,b,c,d):
    """Distance and closest coordinates in [0,1] along each segment, in 2D or 3D."""
    e,f,r = delta(b,a),delta(d,c),delta(a,c)
    choices = [(0.,projection(a,c,f)),(1.,projection(b,c,f)),
               (projection(c,a,e),0.),(projection(d,a,e),1.)]
    ee,ff,ef = dot(e,e),dot(f,f),dot(e,f)
    det = ee*ff-ef*ef
    if det > 1.e-12 * ee*ff:
        s = (ef*dot(f,r)-ff*dot(e,r))/det
        t = (ee*dot(f,r)-ef*dot(e,r))/det
        if 0 <= s <= 1 and 0 <= t <= 1:
            choices.append((s,t))
    return min((math.dist(at(a,e,s),at(c,f,t)),s,t) for s,t in choices)


def audit(path):
    wanted = {(side,t) for side in (-1,1) for t in range(10,17)}
    hp = set()
    with path.open(encoding="utf-8-sig",newline="") as file:
        for row in csv.DictReader(file):
            side,t = int(row["side"]),int(row["step"])
            if (side,t) not in wanted:
                raise ValueError(f"Unexpected facing or step {side} {t}")
            wanted.remove((side,t))
            hp.add(int(row["hp"]))
            if len(hp)!=1 or min(hp)<=0 or int(row["count"])!=int(t>=14) or int(row["window"])!={11:7,12:6,13:5}.get(t,0):
                raise ValueError(f"Health, deflection or window changed at {side} {t}")

            def pos(name):
                return tuple(float(row[name+k]) for k in "XYZ")

            def pixel(name):
                return (1280*float(row[name+"U"]),720*(1-float(row[name+"V"])))

            wrist,grip,a,b,c,d = map(pos,("wrist","grip","heel","point","foeBase","foeTip"))
            hand,socket,u,v,w,x = map(pixel,("hand","grip","heel","point","base","tip"))
            for p in (wrist,grip,a,b,c,d,hand,socket,u,v,w,x):
                if not all(map(math.isfinite,p)):
                    raise ValueError(f"Non-finite coordinate at {side} {t}")
            if min(math.dist(a,b),math.dist(c,d)) < .05:
                raise ValueError(f"Degenerate blade at {side} {t}")
            world,s3,t3 = closest(a,b,c,d)
            screen,s2,t2 = closest(u,v,w,x)
            yield [side,t,int(row["hp"]),int(row["count"]),
                   round(math.dist(wrist,grip)*1000,2),round(math.dist(hand,socket),2),
                   round(closest(wrist,wrist,c,d)[0]*1000,2), round(closest(hand,hand,w,x)[0],2),
                   round(world*1000,2),round(screen,2),*(round(k,5) for k in (s3,t3,s2,t2))]
    if wanted:
        raise ValueError(f"Missing records {sorted(wanted)}")


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder",type=Path)
    parser.add_argument("--csv",type=Path)
    args=parser.parse_args()
    rows=list(audit(args.folder/"reach.csv"))
    if args.csv:
        with args.csv.open("w",newline="",encoding="utf-8") as dst:
            writer=csv.writer(dst)
            writer.writerow("side step hp deflects wristSocketMM wristSocketPx wristEnemyMM wristEnemyPx bladesMM bladesPx wu3 other3 wu2 other2".split())
            writer.writerows(rows)
    for side in (1,-1):
        print(f"Facing {side:+d}   displayed segment distances after each step")
        for r in rows:
            if r[0]==side:
                print(f"  t{r[1]}  blades {r[8]:7.2f} mm / {r[9]:6.2f} px   wrist to other blade {r[6]:7.2f} mm / {r[7]:6.2f} px")
