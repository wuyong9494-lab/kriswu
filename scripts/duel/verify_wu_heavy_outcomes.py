"""One grounded heavy, two facings and the five physical contact outcomes."""
from collections import Counter, defaultdict
from pathlib import Path
import math
import sys

if __package__:
    from .verify_wu_cadence import rows, point
    from .verify_wu_exits import peak_turn
else:
    from verify_wu_cadence import rows, point
    from verify_wu_exits import peak_turn


def require(ok, message):
    if not ok:
        raise ValueError(message)


def verify(root):
    cases = {"miss": "", "hit": "Cut", "held": "Guard", "old": "Deflect",
             "turned": "Deflect", "high": "Deflect", "low": "Deflect", "break": "Break"}
    tracks, effects, parts = defaultdict(list), {}, defaultdict(Counter)
    expected = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    events = Counter()
    for r in rows(root / "heavy_outcomes.csv"):
        tracks[int(r["side"]), r["test"]].append(r)
    for r in rows(root / "contact_time.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        require(key not in effects, f"Repeated contact record {key}")
        effects[key] = r
    for r in rows(root / "cadence_steel.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        require(int(r["triangles"]) > 0, f"Missing geometry {key}")
        if r["test"] != "old":
            require(not any(int(r[k]) for k in ("blade", "guard", "tail")),
                    f"Weapon intersected {r['part']} {key}")
        parts[key][r["part"]] += 1
    counter = 0
    outcomes = ("move", "age", "hp", "foeHP", "posture", "foePosture", "stun",
                "dizzy", "blocks", "parries", "stop")
    require(set(tracks) == {(s, c) for s in (-1, 1) for c in cases}, "Missing heavy case")
    for side in (1, -1):
        for scenario, kind in cases.items():
            data = tracks[side, scenario]
            require(len(data) == (100 if scenario == "break" else 90), f"Clipped {side} {scenario}")
            previous = None
            hits = []
            for i, r in enumerate(data):
                key = side, scenario, i
                require(int(r["t"]) == i and parts.pop(key, None) == expected, f"Mesh coverage {key}")
                e = effects.pop(key)
                require(all(r[k] == e[k] for k in ("move", "age", "hp", "foeHP", "stop")), f"Clock mismatch {key}")
                require(all(r[k] == tracks[-side, scenario][i][k] for k in outcomes), f"Mirror {key}")
                if scenario in ("turned", "high", "low"):
                    require(all(r[k] == tracks[side, "old"][i][k] for k in outcomes), f"Combat changed {key}")
                if scenario != "old":
                    require(all(math.isfinite(float(v)) for k, v in r.items() if k not in ("body", "clip", "test")),
                            f"Non-finite pose {key}")
                    require(0 <= float(r["bind"]) < .005 and 0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1,
                            f"Lost weapon or framing {key}")
                    should_rebound = kind == "Deflect" and int(r["stun"]) > 0
                    require(int(r["recoil"]) == should_rebound, f"Stale recoil {key}")
                    if should_rebound:
                        require(r["body"] == "idle", f"False injury {key} {r['body']}")
                if previous and previous["serial"] != e["serial"]:
                    hits.append((i, e["kind"]))
                    if scenario == "held":
                        require(float(r["lightB"]) > float(r["lightR"]), f"Missing cold reflection {key}")
                    if scenario in ("held", "turned"):
                        p = (float(e["x"]), max(.45, float(e["y"])), -.95)
                        light = tuple(float(e[k+"Light"]) for k in "xyz")
                        require(float(e["light"]) > 0 and math.dist(p, light) < .0002, f"Misplaced light {key}")
                    events[e["kind"]] += 1
                if previous:
                    require(int(e["sounds"])-int(previous["sounds"]) == (scenario == "hit" and i == 22),
                            f"Incorrect cut sound {key}")
                previous = e
                counter += 1
            require(hits == ([(22, kind)] if kind else []), f"Contact {side} {scenario} {hits}")
            at = data[22]
            require(int(at["hp"]) == int(data[0]["hp"]) and
                    int(data[0]["foeHP"])-int(at["foeHP"]) == (439 if scenario == "hit" else 0),
                    f"Damage {side} {scenario}")
            require(int(at["blocks"]) == (scenario == "held") and int(at["parries"]) == (kind in ("Deflect", "Break")),
                    f"Wrong defense {side} {scenario}")
            if scenario == "held":
                require(int(at["foePosture"]) == 715, "Unexpected guard drain")
            elif kind == "Deflect":
                require(int(at["posture"]) == 730 and int(at["dizzy"]) == 0, "Unexpected attacker posture")
            elif scenario == "break":
                require(int(at["dizzy"]) > 0 and int(at["posture"]) == 420, "Suppressed break")
            if scenario in ("turned", "high", "low"):
                for a,b,limit in (("s","e",16.), ("e","w",15.), ("b","t",15.)):
                    turn = peak_turn(data[21:48],a,b)
                    require(turn < limit, f"Jump at deflection {side} {scenario} {a}-{b}: {turn}")
                ref = tracks[side, "turned"]
                require(max(math.dist(point(a, n), point(b, n)) for a, b in zip(data, ref)
                            for n in ("s", "e", "w", "b", "t")) < .001, f"Hit history leaked {scenario}")
            print(side, scenario, hits, at["posture"], at["foePosture"], data[26]["body"])
    require(not parts and not effects, "Extra records")
    print(f"PASS {len(tracks)} captures, {counter} frames, contacts {dict(events)}")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
