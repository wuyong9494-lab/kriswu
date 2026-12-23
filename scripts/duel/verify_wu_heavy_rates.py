"""Verify Wu's two-controller heavy with the actual render/update accumulator."""
import math
import sys
from collections import Counter, defaultdict
from pathlib import Path

if __package__:
    from .verify_wu_cadence import RATES, rows
    from .verify_wu_heavy_outcomes import require
else:
    from verify_wu_cadence import RATES, rows
    from verify_wu_heavy_outcomes import require


def key(r):
    return int(r["side"]), r["test"], int(r["t"])


def table(path):
    index = {}
    for r in rows(path):
        k = key(r)
        require(k not in index, f"Duplicate {path.name} {k}")
        index[k] = r
    return index


def check_guard_release(name, seq):
    # Both 30 Hz phases skip alternate ages. Measure relative to the shoulder
    # so camera motion, character push and hit-stop shake do not count as lift.
    held = [r for _, _, r, _ in seq if int(r["blocks"]) and int(r["stop"])]
    rise = [r for _, _, r, _ in seq if 24 <= int(r["age"]) <= 28]
    lower = [r for _, _, r, _ in seq if 34 <= int(r["age"]) <= 36]
    require(held and rise and lower, f"Missing guard response {name}")
    require(all(r["age"] == "22" and r["foePosture"] == "715" for r in held), f"Guard stop {name}")
    require(all(r["recoil"] == "0" and r["stun"] == "0" for _, _, r, _ in seq), f"False parry {name}")

    def height(r, joint):
        return float(r[joint+"y"]) - float(r["sy"])

    peak = max(rise, key=lambda r: height(r, "t"))
    lift = height(peak, "t") - height(held[0], "t")
    require(.48 < lift < 1.05 and height(lower[-1], "t") < height(held[0], "t"), f"Point arc {name} {lift}")
    require(height(peak, "w") - height(held[0], "w") > .065, f"No arm lift {name}")
    require(float(peak["flex"]) - float(held[0]["flex"]) > 6, f"Straight elbow {name}")
    require(max(float(r["wrist"]) for r in rise) < 31, f"Wrist compensation {name}")


def verify(root):
    clock = table(root / "render_ticks.csv")
    poses = table(root / "heavy_outcomes.csv")
    effects = table(root / "contact_time.csv")
    require(clock.keys() == poses.keys() == effects.keys(), "Unpaired poses and contacts")
    samples = defaultdict(list)
    parts = defaultdict(Counter)
    expected = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    failures = defaultdict(list)
    kinds = {"miss": "", "hit": "Cut", "held": "Guard", "turned": "Deflect", "break": "Break"}
    for r in rows(root / "cadence_steel.csv"):
        k = key(r)
        require(int(r["triangles"]) > 0, f"Missing surface {k}")
        parts[k][r["part"]] += 1
        if any(int(r[zone]) for zone in ("blade", "guard", "tail")):
            failures[k[1], r["part"]].append((k[0], k[2]))
    pictures = 0
    for k, t in clock.items():
        side, name, frame = k
        r, e = poses[k], effects[k]
        require(parts.pop(k, None) == expected, f"Missing mesh {k}")
        require(all(e[w] == r[w] for w in ("hp", "foeHP", "move", "age", "stop")), f"Out of sync {k}")
        require(all(math.isfinite(float(v)) for w, v in r.items() if w not in ("body", "clip", "test")), f"NaN {k}")
        require(0 <= float(r["bind"]) < .005, f"Detached weapon {k}")
        require(0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1, f"Point outside camera {k}")
        if int(t["draw"]):
            require((root / f"touch_{name}_{side}_{frame:03d}.jpg").stat().st_size > 1024, f"No photo {k}")
            pictures += 1
        samples[side, name].append((frame, int(t["sim"]), r, e))
    require(not parts, "Extra mesh samples")
    require(set(samples) == {(s, f"{test}_{hz}_{phase}") for s in (1, -1)
                             for test in kinds for hz, phase in RATES}, "Incomplete frame-rate sweep")
    steps = Counter()
    for (side, name), seq in sorted(samples.items()):
        test, rate, phase = name.split("_")
        first = seq[0]
        require(16 <= first[1] <= 17 and first[2]["move"] == "4", f"No heavy {name}")
        require(seq[-1][1] >= {"break": 102, "turned": 58}.get(test, 45), f"Short capture {name}")
        contacts = []
        intervals = set()
        for (i, a, _, previous), (j, b, current, e) in zip(seq, seq[1:]):
            require(j == i + 1 and 0 <= b - a <= 2, f"Clock gap {name} {i}")
            steps[b-a] += 1
            intervals.add(b-a)
            if previous["serial"] != e["serial"]:
                contacts.append(e["kind"])
            if test == "turned" and int(current["stun"]):
                require(current["recoil"] == "1" and current["body"] == "idle", f"Body hit {name} {i}")
        require((2 if rate == "30" else 1 if rate == "60" else 0) in intervals, f"Wrong cadence {name}")
        require(contacts == ([kinds[test]] if kinds[test] else []), f"Wrong contact {name} {contacts}")
        last = seq[-1][2]
        require(last["hp"] == first[2]["hp"] and int(first[2]["foeHP"]) - int(last["foeHP"])
                == (439 if test == "hit" else 0), f"Damage {name}")
        require(int(last["blocks"]) == (test == "held") and int(last["parries"]) == (test in ("turned", "break")),
                f"Defense {name}")
        require(any(int(r["dizzy"]) for _, _, r, _ in seq) == (test == "break"), f"Posture {name}")
        if test == "held":
            check_guard_release(name, seq)
        if test in ("turned", "break"):
            require(last["stun"] == last["recoil"] == last["dizzy"] == "0", f"Did not settle {name}")
        mirror = samples[-side, name]
        require([(f, s, r["move"], r["age"], r["hp"], r["foeHP"], r["stun"], r["stop"]) for f,s,r,_ in seq] ==
                [(f, s, r["move"], r["age"], r["hp"], r["foeHP"], r["stun"], r["stop"]) for f,s,r,_ in mirror],
                f"Mirror timing {name}")
    require(not failures, f"Weapon through fighter {dict(failures)}")
    require(pictures > 0, "No reference pictures")
    print(f"PASS {len(samples)} two-controller heavy captures, {len(poses)} displayed frames, "
          f"{pictures} camera samples, simulation steps per interval {dict(steps)}")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
