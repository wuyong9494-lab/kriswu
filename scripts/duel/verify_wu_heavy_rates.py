"""Verify Wu's two-controller heavy with the actual render/update accumulator."""
import math
import sys
from collections import Counter, defaultdict
from pathlib import Path

if __package__:
    from .verify_wu_cadence import RATES, point, rows
    from .verify_wu_heavy_outcomes import require
else:
    from verify_wu_cadence import RATES, point, rows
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


def edge_depth(edge, a, b, facing):
    """Signed depth where the curved edge and guarding sword cross in the fighting plane."""
    def sub(p, q):
        return [x-y for x, y in zip(p, q)]

    def cross(p, q):
        return p[0]*q[1] - p[1]*q[0]

    guard = sub(b, a)
    for p, q in zip(edge, edge[1:]):
        cut, delta = sub(q, p), sub(a, p)
        d = cross(cut, guard)
        if abs(d) < 1.e-8:
            continue
        u, v = cross(delta, guard)/d, cross(delta, cut)/d
        if 0 <= u <= 1 and 0 <= v <= 1:
            return facing * (p[2] + u*cut[2] - a[2] - v*guard[2])
    return None


def check_guard_return(name, samples):
    # Keep the last part of recovery in the window. MoveAge becomes zero
    # as soon as the rules return to idle, before the boots exchange leads.
    hz = int(name[1].split("_")[1])
    require(samples[0][0] <= 59 and samples[-1][0] >= 98, f"Short return {name}")
    pairs = list(zip(samples, samples[1:]))

    def heading(p, left, right):
        a, b = p[left], p[right]
        return math.atan2(b[2] - a[2], b[0] - a[0])

    for joint, limit in (("foot_l", 8.5), ("foot_r", 8.5), ("WuView_hand_r", 9.6)):
        peak = max(math.dist(a[joint], b[joint]) * hz for (_, a), (_, b) in pairs)
        require(peak < limit, f"Snap on return {name} {joint}: {peak:.2f} m/s")

    for left, right, limit in (("thigh_l", "thigh_r", 18), ("WuView_arm_l", "WuView_arm_r", 26)):
        change = (heading(b, left, right) - heading(a, left, right) for (_, a), (_, b) in pairs)
        turn = max(abs(math.degrees(math.remainder(x, math.tau))) for x in change) * hz / 60
        require(turn < limit, f"Fast return turn {name} {left}: {turn:.1f} degrees per tick")

    # Every leg has to clear the floor, land and bear weight. A slower
    # version of the old two-foot slide must still fail this check.
    for foot, rise, land in (("foot_l", 67, 74), ("foot_r", 77, 82), ("foot_l", 85, 92)):
        up = [p[foot][1] for t, p in samples if abs(t-rise) <= 2]
        down = [p[foot] for t, p in samples if land <= t <= land+5]
        require(up and len(down) >= 2, f"Missing return step {name} {foot} {rise}")
        lift = max(up) - min(v[1] for v in down)
        drift = max(math.dist(v[::2], down[0][::2]) for v in down)
        require(.024 < lift < .15 and drift < .035,
                f"Unweighted return step {name} {foot} {rise}: {lift:.3f} lift, {drift:.3f} drift")


def check_guard_steps(root, axes):
    # Transforms in rig.csv are relative to Wu. Restore world space so a
    # frozen pose moving with the actor cannot pass as a planted boot.
    frames = defaultdict(dict)
    joints = {"foot_l", "foot_r", "toe_l", "toe_r", "pelvis"}
    returning = {"thigh_l", "thigh_r", "foot_l", "foot_r", "WuView_arm_l", "WuView_arm_r", "WuView_hand_r"}
    watched = joints | returning
    for row in rows(root / "rig.csv"):
        if row["bone"] not in watched:
            continue
        k = key(row)
        if k not in axes:
            continue
        marks = returning if int(axes[k]["sim"]) >= 58 else joints if 22 <= int(axes[k]["age"]) <= 46 else ()
        if row["bone"] in marks:
            frames[k][row["bone"]] = tuple(x+y for x, y in zip(point(row, ""), point(axes[k], "f")))
    tracks = defaultdict(list)
    exits = defaultdict(list)
    for k, r in sorted(axes.items()):
        if int(r["sim"]) >= 58:
            require(frames[k].keys() == returning, f"Missing return markers {k}")
            exits[k[:2]].append((int(r["sim"]), frames[k]))
        age = int(r["age"])
        if 22 <= age <= 46:
            pose = frames[k]
            require(pose.keys() == joints, f"Missing foot markers {k}")
            tracks[k[:2]].append((age, int(r["stop"]), pose))
    require(len(tracks) == 2*len(RATES), "Missing guard steps")
    require(exits.keys() == tracks.keys(), "Missing returns")
    for name, track in tracks.items():
        check_guard_return(name, exits[name])
        def spread(bone, samples):
            require(len(samples) >= 2, f"No support phase {name} {bone}")
            first = samples[0][bone]
            return max(math.dist(first, p[bone]) for p in samples)

        freeze = [p for age, stop, p in track if stop]
        lead = [p for age, _, p in track if age <= 31]
        rear = [p for age, _, p in track if 33 <= age <= 42]
        require(spread("pelvis", freeze) < .005, f"Pelvis jitters during bind {name}")
        require(spread("toe_r", lead) < .025, f"Lead boot slides during gather {name}")
        require(spread("foot_l", rear) < .012, f"Rear boot slides during advance {name}")
        require(spread("toe_l", rear) < .012, f"Rear toe rotates off the floor {name}")
        for bone, lo, hi in (("foot_l", 24, 30), ("foot_r", 35, 41)):
            peak = max(p[bone][1] for age, _, p in track if lo <= age <= hi)
            require(.04 < peak - freeze[0][bone][1] < .17, f"Missing or excessive step {name} {bone}")


def check_guard_contact(root, clock, poses, effects):
    # Test the visible surfaces independently of the successful guard event.
    # A guard can fire even if the odachi cuts straight through the defender.
    expected = {k for k in clock if k[1].startswith("held_")}
    axes = table(root / "guard_axes.csv")
    require(axes.keys() == expected, "Incomplete guard capture")
    check_guard_steps(root, axes)
    parts = Counter({"skin_hero_King_Default_arm": 1, "skin_hero_King_Default_cloak3": 1,
                     "XuXiao_ProvidedHead": 1, "XuXiao_NeckBridge": 1,
                     "SF4_XuXiao_PaladinCapeMesh": 1, "wpn_King_C_Default_r": 1})
    checked = defaultdict(Counter)
    for r in rows(root / "rival_skin.csv"):
        k = key(r)
        require(k in expected and int(r["triangles"]) > 0, f"Missing guard surface {k}")
        checked[k][r["part"]] += 1
        require(not any(int(r[p]) for p in ("blade", "guard", "tail")),
                f"Odachi crosses guarding opponent {k} {r['part']}")

    passes = set()
    for k, r in axes.items():
        require(checked[k] == parts and r["hero"] == "XuXiao", f"Wrong guard assembly {k}")
        require(r["sim"] == clock[k]["sim"] and r["stop"] == poses[k]["stop"], f"Guard clock {k}")
        if 19 <= int(r["age"]) <= 24:
            passes.add(k)
        if not int(r["stop"]):
            continue
        a, b, p = (point(r, prefix) for prefix in "abp")
        require(math.dist(p, point(effects[k], "")) < .001, f"Unsynchronised spark {k}")
        axis = [y-x for x, y in zip(a, b)]
        length = math.hypot(*axis)
        require(length > .35, f"Missing sword {k}")
        u = sum((v-x)*z for x, v, z in zip(a, p, axis)) / length**2
        require(.10 < u < .55 and math.dist(p, [x+u*z for x, z in zip(a, axis)]) < .025,
                f"Spark outside the defending blade {k}")

    # Frame-end triangle tests alone miss a blade which has already emerged
    # on the opposite side. Track the visible edge from the skinned bone.
    profile = ((-.0627, -.0033, -1.0057), (-.1045, -.0033, -1.1743),
               (-.149, -.0033, -1.3149), (-.1738, -.0033, -1.3851),
               (-.1934, -.0033, -1.4273), (-.254107, -.003329, -1.455406))
    for r in rows(root / "rig.csv"):
        if r["bone"] != "WuView_w_odati_01_r" or key(r) not in passes:
            continue
        k = key(r)
        passes.remove(k)
        x, y, z = point(r, "q")
        w = float(r["qw"])
        rotation = ((1-2*(y*y+z*z), 2*(x*y-w*z), 2*(x*z+w*y)),
                    (2*(x*y+w*z), 1-2*(x*x+z*z), 2*(y*z-w*x)),
                    (2*(x*z-w*y), 2*(y*z+w*x), 1-2*(x*x+y*y)))

        def world(local):
            scaled = [s*c for s, c in zip(point(r, "s"), local)]
            return [f+t+sum(a*b for a, b in zip(row, scaled))
                    for f, t, row in zip(point(axes[k], "f"), point(r, ""), rotation)]

        a, b = (point(axes[k], prefix) for prefix in "ab")
        gap = edge_depth([world(p) for p in profile], a, b, k[0])
        age = int(axes[k]["age"])
        if age == 22:
            require(gap is not None and .006 < gap < .017, f"Missed guard bevel {k} {gap}")
            if int(axes[k]["stop"]):
                contact = world((-.1551, -.00333, -1.332))
                require(math.dist(contact, point(axes[k], "p")) < .004, f"Spark off cutting edge {k}")
        else:
            require((age == 24 and gap is None) or (gap is not None and gap > .018),
                    f"Blade passed through guard {k} {gap}")
    require(not passes, "Missing odachi bone during guard pass")


def check_guard_inputs(root):
    paths = defaultdict(list)
    for row in rows(root / "guard_inputs.csv"):
        paths[row["test"], int(row["side"])].append(row)
    actions = {"cover", "step", "cut", "rival"}
    require(set(paths) == {(n, side) for n in actions for side in (1, -1)}, "Missing return inputs")
    for (name, side), track in paths.items():
        require([int(r["sim"]) for r in track] == list(range(64, 98)), f"Return clock {name}")
        require(all(r["block"] == "1" and float(r["error"]) < .0001 for r in track), f"Bind or restore {name}")
        require(int(track[-1]["restores"]) > int(track[0]["restores"]), "Missing volume checks")
        active = track[11]
        if name == "cut":
            require(active["clip"] == "light1" and active["age"] == "0", "Delayed opening cut")
        if name == "cover":
            require(active["guard"] == "1", "Delayed cover")
        if name == "step":
            require(active["clip"] == "backstep", "Delayed backstep")
        if name == "rival":
            require(active["rival"] != "0" and int(track[-1]["hp"]) < int(active["hp"]), "Missing rival cut")
        peak = max(60 * math.dist(point(p, foot), point(q, foot))
                   for p, q in zip(track, track[1:]) if 75 <= int(q["sim"]) <= 86
                   for foot in ("l", "r"))
        require(peak < 9.6, f"Ankle snap during {name} {side}: {peak:.2f} m/s")


def check_retreat(root):
    # Simulate with both live controllers. Compare game events, not the
    # world-space position of the moving hand or tip.
    paths = defaultdict(list)
    for r in rows(root / "retreat.csv"):
        paths[r["test"], int(r["side"])].append(r)
    positions_by_joint = {}
    watched = {"WuView_hand_r", "WuView_hand_l", "WuView_arm_r", "WuView_arm_l", "foot_l", "foot_r", "head"}
    for r in rows(root / "retreat_rig.csv"):
        if r["bone"] in watched:
            positions_by_joint[r["test"], int(r["side"]), int(r["t"]), r["bone"]] = tuple(float(r[k]) for k in "xyz")
    cases = [(30, 0, 75), (30, 1, 75), (60, 0, 75), (90, 0, 75),
             (120, 0, 75), (120, 0, 72), (120, 0, 79)]
    require(len(paths) == len(cases)*4, "Incomplete retreat coverage")
    state = "t sim move rival age clip block guard stun stop hp rivalHp".split()
    for hz, offset, start in cases:
        for side in (1, -1):
            tracks = [paths[f"{variant}_{hz}_{offset}_{start}", side] for variant in ("old", "new")]
            for track in tracks:
                require(track and int(track[0]["sim"]) < start and int(track[-1]["sim"]) >= start+28,
                        "Missing retreat entry or recovery")
                require(any(r["clip"] == "backstep" for r in track) and track[-1]["clip"] == "idle",
                        "Missing retreat transition")
                require(all(r["block"] == "1" and float(r["error"]) < .0001 and float(r["bind"]) < .001
                            for r in track), "Retreat changed the grip or the restored hit volumes")
                require(int(track[-1]["restores"]) > int(track[0]["restores"]), "Missing restore checks")
            old, new = [[tuple(r[c] for c in state) for r in track] for track in tracks]
            require(old == new, f"Changed gameplay during retreat {side} {hz} Hz {offset} {start}")
            # Identical game state alone will also pass if the displayed
            # correction never runs. Check both arms and the final release.
            for bone in sorted(watched):
                before, after = [[positions_by_joint[r["test"], side, int(r["t"]), bone] for r in track]
                                 for track in tracks]
                if not bone.startswith("WuView_hand"):
                    peak = max(hz * math.dist(a, b) for a, b in zip(after, after[1:]))
                    require(peak < 12, f"Retreat jump {bone} {side} {hz} {start} {peak:.2f} m/s")
                    continue
                travel = [math.dist(a, b) for a, b in zip(before, after)]
                require(max(travel) > .01, f"Missing retreat motion {side} {hz} {start} {bone}")
                require(max(travel[0], travel[-1]) < .001, f"Retreat leaked into idle {side} {bone}")


def verify(root):
    check_retreat(root)
    check_guard_inputs(root)
    clock = table(root / "render_ticks.csv")
    poses = table(root / "heavy_outcomes.csv")
    effects = table(root / "contact_time.csv")
    require(clock.keys() == poses.keys() == effects.keys(), "Unpaired poses and contacts")
    check_guard_contact(root, clock, poses, effects)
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
        require(seq[-1][1] >= {"break": 102, "turned": 58, "held": 98}.get(test, 45), f"Short capture {name}")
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
            require(last["body"] == last["clip"] == "idle", f"Failed return from guard {name}")
            contact = next(r for _, _, r, _ in seq if int(r["stop"]))
            require(float(contact["edge"]) > .75, f"Back of the sword leads {name}")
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
