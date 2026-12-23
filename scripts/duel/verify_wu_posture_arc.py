"""Check Wu's single attack after a posture break in the live display rig.

Run against [posture-arc] [steel-fit] [unity-only]. The two-input stepper
creates the break, then one attack press uses the normal host accumulator.
The earlier [contact-time] directory can serve as a fixed-tick control.
"""
import argparse
from collections import Counter, defaultdict
import csv
import math
from pathlib import Path

if __package__:
    from .verify_wu_cadence import RATES, point, rows, side_length
    from .verify_wu_contact_time import compare, require, verify, verify_ko
else:
    from verify_wu_cadence import RATES, point, rows, side_length
    from verify_wu_contact_time import compare, require, verify, verify_ko


def axis(r, joints):
    a, b = (point(r, j) for j in joints)
    return tuple(y-x for x, y in zip(a, b))


def turn(a, b, joints):
    u, v = axis(a, joints), axis(b, joints)
    cosine = sum(x*y for x, y in zip(u, v)) / (math.hypot(*u) * math.hypot(*v))
    return math.degrees(math.acos(max(-1., min(1., cosine))))


def collect(path):
    data = defaultdict(list)
    for r in rows(path):
        data[int(r["side"]), r["test"]].append(r)
    return data


def measure(data, key):
    strikes = [i for i in range(1, len(data))
               if int(data[i]["foeHP"]) < int(data[i-1]["foeHP"])]
    require(len(strikes) == 1, f"Expected one finishing cut {key}")
    end = strikes[0]
    hit = data[end]
    require((hit["move"], hit["age"], hit["foeHP"]) == ("3", "16", "8146"),
            f"Unexpected hit {key} {hit['t']}")
    start = next(i for i, r in enumerate(data) if r["move"] == "3")
    rising = data[start:end]
    require(rising, f"Missing wind-up {key}")
    # Use a fixed window for the load. Also report the physical apex.
    # A higher tip on the entry can otherwise move the comparison window.
    peak = max(rising, key=lambda r: float(r["ty"]))
    loaded = max((r for r in rising if 8 <= int(r["age"]) <= 11),
                 key=lambda r: float(r["ty"]))
    sweep = [r for r in data[start:end+1] if 5 <= int(r["age"])]
    def travel(joint):
        return math.dist(point(loaded, joint), point(hit, joint))

    return dict(side=key[0], test=key[1], apexAge=int(peak["age"]), loadAge=int(loaded["age"]),
                hitFrame=end, apexUpper=turn(peak, hit, "se"), apexArc=turn(peak, hit, "bt"),
                upper=turn(loaded, hit, "se"), arc=turn(loaded, hit, "bt"),
                elbow=travel("e"), wrist=travel("w"), heel=travel("b"), tip=travel("t"),
                projected=min(map(side_length, sweep)), bladeEdge=float(hit["edge"]),
                maxStep=max(math.dist(point(a, "t"), point(b, "t")) for a, b in zip(sweep, sweep[1:])),
                maxBind=max(float(r["bind"]) for r in data))


def fixed_comparison(folder, control, summary):
    now = collect(folder / "last_cut.csv")
    before = collect(control / "last_cut.csv")
    for side in (1, -1):
        key = side, "last"
        a, b = before[key], now[key]
        old = measure(a, (side, "control"))
        new = measure(b, key)
        summary.extend((old, new))
        print("Fixed", side, "apex to contact. Upper arm, blade angle, heel displacement (m)")
        for result in (old, new):
            print(result["test"], *(round(result[k], 3) for k in ("apexUpper", "apexArc", "heel")))
        require(new["apexUpper"] > old["apexUpper"] + 15 and new["apexArc"] > old["apexArc"] + 20,
                f"Lost full-arm drive {side}")
        # Include the approach to the collision tick, stop, settle and idle.
        for prev, sample in zip(a, b, strict=True):
            joints = "s" if sample["move"] == "3" and 5 <= int(sample["age"]) <= 14 else "sewbt"
            for j in joints:
                change = math.dist(point(prev, j), point(sample, j))
                require(change <= .001, f"Changed protected joint {side} frame {sample['t']} {j} {change}")


def run(folder, control=None, output=None):
    verify(folder, posture_only=True)
    verify_ko(folder)
    results = []
    if control:
        compare(folder, control, posture_only=True)
        fixed_comparison(folder, control, results)
    tracks = collect(folder / "posture_arc.csv")
    expected = {(side, f"posture_{hz}_{phase}") for hz, phase in RATES for side in (1, -1)}
    require(set(tracks) == expected, "Incomplete host runs")
    meshes = defaultdict(Counter)
    for r in rows(folder / "posture_steel.csv"):
        frame = int(r["side"]), r["test"], int(r["t"])
        meshes[frame][r["part"]] += 1
        require(int(r["triangles"]) > 0, f"Empty mesh at {frame}")
        require(not any(int(r[k]) for k in ("blade", "guard", "tail")),
                f"Intersection {frame} with {r['part']}")
    parts = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    for key, data in sorted(tracks.items()):
        side, name = key
        hz = int(name.split("_")[1])
        require([int(r["t"]) for r in data] == list(range(3 * hz // 2)), f"Missing frame {key}")
        require(sum(int(r["press"]) for r in data) == 1 and data[0]["press"] == "1",
                f"Expected a single attack {key}")
        require(data[-1]["move"] == "0", f"Did not recover {key}")
        for i, r in enumerate(data):
            require(meshes.pop((*key, i), None) == parts, f"Missing collision mesh {key} {i}")
            require(r["breaks"] == "1" and r["hp"] == "8100", f"Failed deflection {key} {i}")
            require(all(r[k] == tracks[-side, name][i][k] for k in ("age","move","stop","foeHP")),
                    f"Different outcome after mirror {key} {i}")
            require(all(math.isfinite(float(v)) for k, v in r.items() if k != "test"),
                    f"Invalid transform {key} {i}")
            require(0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1,
                    f"Tip off camera {key} {i}")
            if r["move"] == "3" and 5 <= int(r["age"]) <= 16:
                require(10 < float(r["flex"]) < 105 and float(r["wrist"]) <= 31
                        and abs(float(r["twist"])) <= 73, f"Joint limit {key} {i}")
        result = measure(data, key)
        print("Host", *key, *(round(value, 3) for value in list(result.values())[2:]))
        require(result["upper"] >= 24 and result["arc"] >= 82 and result["heel"] >= .60,
                f"Short cut {key}")
        require(result["projected"] >= .72 and result["bladeEdge"] > .5,
                f"Foreshortening or edge reversal {key}")
        require(result["maxBind"] < .005 and result["maxStep"] < (1.20 if hz == 30 else .77),
                f"Weapon continuity {key}")
        results.append(result)
    require(not meshes, "Unexpected collision samples")
    print("Host", len(tracks), "runs", sum(map(len, tracks.values())), "frames")
    if output:
        with output.open("w", newline="") as stream:
            writer = csv.DictWriter(stream, fieldnames=results[0])
            writer.writeheader()
            writer.writerows(results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    run(args.capture, args.control, args.csv)
