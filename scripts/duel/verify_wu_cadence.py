"""Check Wu's display skeleton at render rates above and below the simulation clock."""
from collections import Counter, defaultdict
import csv
import math
from pathlib import Path
import sys


MOVES = {"jab": 1, "heavy": 4, "forward": 5, "back": 8, "down": 7, "up": 6, "kickD": 12, "combo": 2,
         "combo16": 2, "combo17": 2}
RATES = [(60, 0), (90, 0), (120, 0), (30, 0), (30, 1)]


def rows(path):
    with path.open(newline="") as stream:
        yield from csv.DictReader(stream)


def point(row, joint):
    return tuple(float(row[joint+axis]) for axis in "xyz")


def side_length(row):
    """Fraction of the steel visible in the arena plane, independent of zoom."""
    base, tip = point(row, "b"), point(row, "t")
    return math.dist(base[:2], tip[:2]) / max(1e-8, math.dist(base, tip))


def second_cut(data):
    """Measure the last part of the stroke, excluding the initial lift and stop."""
    contact = next(i for i, r in enumerate(data) if r["move"] == "2" and r["age"] == "12")
    # A 30 Hz render may show 6, 8, 10, 12 instead of 7, 9, 11, 12.
    loaded = next(r for r in data[:contact] if r["move"] == "2" and r["age"] in ("7", "8"))
    hit = data[contact]

    def upper(r):
        return tuple(e - s for e, s in zip(point(r, "e"), point(r, "s")))

    a, b = upper(loaded), upper(hit)
    cosine = sum(x*y for x, y in zip(a, b)) / (math.hypot(*a) * math.hypot(*b))
    turn = math.degrees(math.acos(max(-1., min(1., cosine))))
    drops = [float(loaded[k]) - float(hit[k]) for k in ("ey", "wy")]
    # The shoulder, elbow, hand and tip used to snap backwards together
    # at the idle clamp. Include the rest of the fade so delaying the snap
    # by a frame cannot pass. Positions are relative to the fighter root.
    idle = next(i for i in range(contact+1, len(data)) if data[i]["move"] == "0")
    step = max(math.dist(point(a, "s"), point(b, "s"))
               for a, b in zip(data[idle-1:], data[idle:]))
    return turn, *drops, step


def check_handoff(root, runs):
    observed = {}
    for r in rows(root / "handoff.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        total = int(r["total"])
        counts = [int(r[k]) for k in ("visible", "legs", "opponent", "details",
                                      "top", "weapon", "body", "armor", "other")]
        if (key in observed or int(r["hands"]) != 1 or min(counts) < 0
                or not 0 < total == sum(counts)):
            raise ValueError(f"Bad hand depth measurement {key}")
        observed[key] = int(r["visible"]) / total
    expected = set()
    for (side, tag), data in runs.items():
        if not tag.startswith("combo"):
            continue
        press = {"combo": 13, "combo16": 16, "combo17": 17}[tag.split("_")[0]]
        if not press <= int(data[-1]["press"]) <= press + 1:
            raise ValueError(f"Missing second input {side} {tag}")
        for i, r in enumerate(data):
            if ((r["move"] == "1" and int(r["age"]) >= 14)
                    or (r["move"] == "2" and int(r["age"]) <= 2)):
                expected.add((side, tag, i))
    if not expected or expected != observed.keys():
        raise ValueError("Incomplete handoff coverage")
    # Evaluate the whole handoff, not just the frame on which the
    # animation changes. A late request cannot anticipate the tap.
    for side, tag, i in sorted(expected):
        data = runs[side, tag]
        r = data[i]
        early = tag.startswith("combo_")
        if observed[side, tag, i] < (.36 if early else .22):
            raise ValueError(f"Hidden grip {side} {tag} frame {i}")
        if i and (side, tag, i-1) in expected:
            travel = math.dist(point(data[i-1], "t"), point(r, "t"))
            hz = int(tag.split("_")[1])
            limit = (.55 if early else .70) if hz == 30 else (.30 if early else .37)
            if travel > limit:
                raise ValueError(f"Tip discontinuity {side} {tag} frame {i}: {travel}")
    print("Grip coverage", len(expected), "samples, minimum", round(min(observed.values()), 3))


def check_finish(root):
    """Test the same incoming light cut against hold, deflect, and low posture."""
    tracks = defaultdict(list)
    for r in rows(root / "last_cut.csv"):
        tracks[int(r["side"]), r["test"]].append(r)
    parts = Counter()
    for r in rows(root / "last_steel.csv"):
        key = int(r["side"]), r["test"], int(r["t"])
        parts[key] += 1
        if any(int(r[k]) for k in ("blade", "guard", "tail")):
            raise ValueError(f"Guard or finishing cut hit {r['part']} at {key}")
    for side in (1, -1):
        for test, count in (("block", 42), ("deflect", 42), ("last", 100)):
            data = tracks[side, test]
            if [int(r["t"]) for r in data] != list(range(count)):
                raise ValueError(f"Missing guard sequence {side} {test}")
            for frame, r in enumerate(data):
                if parts[side, test, frame] != 8 or not 0 <= float(r["bind"]) < .005:
                    raise ValueError(f"Missing surface or grip {side} {test} {frame}")
            events = tuple(int(data[-1][key]) for key in ("blocks", "deflects", "breaks"))
            if events != (int(test == "block"), int(test != "block"), int(test == "last")):
                raise ValueError(f"Wrong guard result {side} {test} {events}")
            catch = next(r for r in data if int(r["blocks"]) or int(r["deflects"]))
            dx = float(catch["tx"]) - float(catch["bx"])
            dy = float(catch["ty"]) - float(catch["by"])
            if dy < 1.15 or abs(dx) > .46:
                raise ValueError(f"Guard failed to meet upright {side} {test}")
            if test != "last":
                continue
            hits = [r for a, r in zip(data, data[1:]) if int(r["foeHP"]) < int(a["foeHP"])]
            if len(hits) != 1 or hits[0]["move"] != "3" or hits[0]["age"] != "16" or float(hits[0]["edge"]) <= 0:
                raise ValueError(f"Expected one edge-first posture finish {side}")
            stroke = [r for r in data if r["move"] == "3" and 10 <= int(r["age"]) <= 32]
            if min(map(side_length, stroke)) < .73 or sum(int(r["input"]) for r in data) != 1:
                raise ValueError(f"Foreshortening or repeated strike {side}")
            # Side view proxy for the helmet disappearing behind the pauldron.
            # Require space on both axes through contact and the low follow-through.
            for r in stroke:
                if 16 <= int(r["age"]) <= 25 and (float(r["headLead"]) < .105 or float(r["headRise"]) < .02):
                    raise ValueError(f"Head behind off shoulder {side} at {r['t']}")
            if not any(int(r["dizzy"]) > 0 for r in data):
                raise ValueError(f"Missing posture window {side}")
    print("Six guard trials,", len(parts), "frames")


def verify(root):
    runs = defaultdict(list)
    for row in rows(root / "cadence.csv"):
        runs[int(row["side"]), row["test"]].append(row)
    surfaces = defaultdict(Counter)
    errors = Counter()
    frames = set()
    for row in rows(root / "cadence_steel.csv"):
        key = int(row["side"]), row["test"], int(row["t"])
        surfaces[key][row["part"]] += 1
        if int(row["triangles"]) <= 0:
            raise ValueError(f"Empty mesh {key}")
        for section in ("blade", "guard", "tail"):
            if int(row[section]):
                errors[key[1], section, row["part"]] += 1
                print("Intersection", *key, section, row["part"])
    # "other" labels two independent accessory meshes.
    parts = Counter(body=1, offHand=1, top=1, armor=1, legs=1, details=1, other=2)
    impacts = {}
    for sample, move in MOVES.items():
        for hz, phase in RATES:
            tag = f"{sample}_{hz}_{phase}"
            count = 3*hz//2 if sample == "combo" else 3*hz//4
            for side in (1, -1):
                data = runs[side, tag]
                if [int(r["t"]) for r in data] != list(range(count)):
                    raise ValueError(f"Incomplete {side} {tag}")
                if not any(int(r["move"]) == move for r in data):
                    errors[tag, "missing move"] += 1
                if sample == "forward":
                    active = [r for r in data if r["move"] == "5" and 9 <= int(r["age"]) <= 19]
                    if not active or min(map(side_length, active)) < .76:
                        errors[tag, "foreshortened advancing cut"] += 1
                    if any(float(b["edge"]) <= 0 for a, b in zip(data, data[1:])
                           if int(b["hp"]) < int(a["hp"])):
                        errors[tag, "spine led the advancing cut"] += 1
                if sample.startswith("combo"):
                    # The old downward cut projected to just a third of its
                    # length. Test the whole stroke, including the frozen hit.
                    stroke = [r for r in data if r["move"] == "2" and 7 <= int(r["age"]) <= 14]
                    if not stroke or min(map(side_length, stroke)) < .76:
                        errors[tag, "foreshortened second cut"] += 1
                    active = [r for r in stroke if int(r["age"]) <= 12]
                    if not active or float(active[0]["ty"]) - float(active[-1]["ty"]) < .75:
                        errors[tag, "short tip travel"] += 1
                if sample == "combo":
                    if int(data[-1]["move"]) != 0:
                        errors[tag, "did not settle"] += 1
                    try:
                        turn, elbow, wrist, step = second_cut(data)
                    except StopIteration:
                        raise ValueError(f"Missing second cut phase {side} {tag}") from None
                    if turn < 40 or elbow < .09 or wrist < .08:
                        errors[tag, "arm stopped before impact"] += 1
                    if step > 4.8/hz:
                        errors[tag, "abrupt idle transition"] += 1
                    if any(float(b["edge"]) <= 0 for a, b in zip(data, data[1:])
                           if b["move"] == "2" and int(b["hp"]) < int(a["hp"])):
                        errors[tag, "spine led the second cut"] += 1
                # Compare the outcomes in the same starting stance. Rendering
                # can skip an age at 30 Hz, but cannot add or drop a contact.
                hits = [(int(b["move"]), int(b["hp"])) for a, b in zip(data, data[1:])
                        if int(b["hp"]) < int(a["hp"])]
                if len(hits) != (2 if sample.startswith("combo") else 1) or hits != impacts.setdefault(sample, hits):
                    errors[tag, "inconsistent impact"] += 1
                for frame, r in enumerate(data):
                    key = side, tag, frame
                    if sample == "kickD" and frame:
                        def delta(prefix):
                            return math.sqrt(sum((float(r[prefix+axis])-float(data[frame-1][prefix+axis]))**2
                                                 for axis in "xyz"))
                        # A pole flip used to throw the tip over two metres in
                        # one display frame. Give a two-tick frame more travel.
                        if delta("t") > (1.1 if hz == 30 else .85) or delta("w") > (.45 if hz == 30 else .35):
                            errors[tag, "sweep discontinuity"] += 1
                    frames.add(key)
                    if surfaces.get(key) != parts:
                        raise ValueError(f"Incomplete mesh {key}")
                    if not (0 <= float(r["bind"]) < .005 and 0 < float(r["u"]) < 1 and 0 < float(r["v"]) < 1):
                        errors[tag, "grip or camera"] += 1
                    if not all(math.isfinite(float(v)) for k, v in r.items() if k != "test"):
                        raise ValueError(f"Nonfinite pose {key}")
                    if any(r[k] != runs[-side, tag][frame][k] for k in ("age", "move", "stop", "hp")):
                        errors[tag, "asymmetric result"] += 1
    check_handoff(root, runs)
    check_finish(root)
    if set(runs) != {(s, f"{m}_{hz}_{ph}") for s in (1, -1) for m in MOVES for hz, ph in RATES}:
        raise ValueError("Unexpected cadence run")
    if set(surfaces) != frames:
        raise ValueError("Unexpected pose or mesh rows")
    print(len(runs), "runs,", len(frames), "render frames")
    if errors:
        raise ValueError(errors)


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
