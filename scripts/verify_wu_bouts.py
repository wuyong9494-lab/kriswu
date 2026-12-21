#!/usr/bin/env python3
"""Check the final, post-physics Unity pose and actual damage ticks, in both directions."""
import csv
import math
import sys
from collections import defaultdict, Counter
from pathlib import Path

CASES = """idle walk back guard crouch jump dashF dashB rollF rollB combo heavy charge chargeCancel
forward up down reverse kick kickF kickB kickU kickD throwF throwB ranged fierce despot ultimate
hit knockdown wake chargeHit block parry turn victory riposte impact charge2 jumpAtk hitLow hitHigh
juggle defeat revive fierceMiss ultimateMiss runIn""".split()
CUTS = set("Jab Cross Finisher Heavy WeaponForward WeaponUp WeaponDown WeaponBack ShogunFierce ShogunDespotism Phase2Ultimate".split())
EXPECTED = dict(combo="Jab Cross Finisher", heavy="Heavy", charge="Heavy", charge2="Heavy",
                forward="WeaponForward", reverse="WeaponBack", up="WeaponUp", down="WeaponDown",
                fierce="ShogunFierce", despot="ShogunDespotism", ultimate="Phase2Ultimate",
                kick="Kick", kickF="KickForward", kickB="KickBack", kickU="KickUp", kickD="KickDown",
                throwF="ThrowForward", throwB="ThrowBack", wake="WakeupKick", impact="Heavy",
                rollF="RollForward", rollB="RollBack", dashF="DashForward", dashB="DashBack",
                chargeCancel="DashBack", riposte="Heavy")

def diff(a, b):
    return tuple(x-y for x, y in zip(a, b))

def dot(a, b):
    return sum(x*y for x, y in zip(a, b))

def unit(a):
    length = math.sqrt(dot(a, a))
    if length < 1e-8 or not math.isfinite(length):
        raise ValueError('degenerate direction')
    return tuple(x/length for x in a)

def check(path):
    bouts = defaultdict(list)
    with path.open() as src:
        for row in csv.DictReader(src):
            bouts[row['case'], int(row['side'])].append(row)
    errors = Counter()
    first = {}
    worst = defaultdict(float)
    contacts = 0
    frames = 0
    minimum = 1.
    for case in CASES:
        for side in (1, -1):
            rows = bouts.get((case,side), [])
            def require(ok, why):
                if not ok:
                    errors[why] += 1
                    first.setdefault(why, (case,side,tick))
            tick = 0
            require(len(rows)>=100, 'missing bout')
            if not rows:
                continue
            require(float(rows[0]['face'])==side, 'wrong opening side')
            require(any(r['shot'] for r in rows), 'no render')
            moves = {r['move'] for r in rows}
            require(set(EXPECTED.get(case,'').split())<=moves,'wrong action')
            if case in ('turn','forward','fierce'):
                require(any(float(r['face']) == -side for r in rows), 'missing turn')
            if case in ('charge','charge2'):
                require(max(int(r['charge']) for r in rows) >= (50 if case=='charge' else 30), 'wrong charge')
            prev_edge = prev_point = prev_rotation = None
            cuts = []
            for tick, r in enumerate(rows):
                frames += 1
                require(tick==int(r['t']), 'non-contiguous sample')
                require(all(math.isfinite(float(x)) for k,x in r.items() if k not in ('shot','move','case')), 'bad float')
                def vec(name, dims='xyz'):
                    return tuple(float(r[name+k]) for k in dims)
                for name,limit in [('roll',80), ('leftRoll',80), ('wrist',32), ('leftWrist',32), ('foreRoll',36)]:
                    val = abs(float(r[name]))
                    require(val<=limit, name)
                    worst[name] = max(worst[name], val)
                for key in ('edgeError','bindError'):
                    worst[key] = max(worst[key],float(r[key]))
                    require(float(r[key])<.001, 'skin/sword disagreement')
                require(19<=float(r['flex'])<=100, 'elbow')
                require(float(r['ty']) >= 0, 'below floor')
                require(float(r['sy'])-float(r['ry'])<.9 or float(r['wy'])-float(r['sy'])<=.08
                        or float(r['ty'])-float(r['wy'])>=.05, 'raised hand dropped point')
                rotation = unit(vec('ar','xyzw'))
                if prev_rotation:
                    angle = math.degrees(math.acos(min(1,abs(dot(rotation,prev_rotation)))))*2
                    worst['step'] = max(worst['step'],angle)
                    require(angle<90, 'single-frame upper arm flip')
                prev_rotation = rotation
                # Remove the fighter's translation and 180 degree flash-step yaw.
                # A cut may teleport through the opponent. Teleport velocity is
                # not the sword's cutting velocity. No depth reflection or 2D proxy.
                def local(v):
                    sign = float(r['face'])
                    return sign*v[0], v[1], sign*v[2]
                point = local(diff(vec('c'),vec('r')))
                axis = local(diff(vec('t'),vec('b')))
                require(abs(math.sqrt(dot(axis,axis))-1.58779)<.002, 'blade length')
                d = unit(axis)
                normal = local(vec('n'))
                edge = unit(diff(normal,tuple(x*dot(normal,d) for x in d)))
                if int(r['damage'])>0 and r['move'] in CUTS:
                    cuts.append(r['move'])
                    contacts += 1
                    speed = unit(diff(point,prev_point))
                    lead = dot(speed,unit(tuple(x+y for x,y in zip(edge,prev_edge))))
                    minimum = min(minimum,lead)
                    require(lead>0, 'spine leading')
                prev_edge,prev_point = edge,point
            if case in EXPECTED and set(EXPECTED[case].split())<=CUTS:
                require(cuts==EXPECTED[case].split()*(5 if case=='ultimate' else 1), 'wrong contacts')
    print(frames, 'ticks,',len(bouts),'bouts,',contacts,'cuts, min edge',round(minimum,3),
          {k:round(v,2) for k,v in worst.items()})
    for error,n in errors.items():
        print(error,n,'first',first[error])
    return bool(errors)

if __name__=='__main__':
    sys.exit(check(Path(sys.argv[1])))
