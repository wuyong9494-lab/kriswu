#!/usr/bin/env python3
"""Check simultaneous contact, a distant whiff and an actual unguarded hit."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, compare, read
    from .verify_wu_cut_entry import excursion
else:
    from verify_wu_brace import check, compare, read
    from verify_wu_cut_entry import excursion


def data(directory, side):
    def group(name, key):
        return [r for r in read(directory / name) if int(r["side"]) == side and r["test"] == key]
    return group("ward.csv", "cross"), group("round_WuYong.csv", "cross"), group("round_WuYong.csv", "open")


def verify_choices(path, choices):
    plans = {"wait": "None", "press": "Jab", "brace": "None", "change": "Kick",
             "last": "Kick", "return": "WeaponForward", "cover": "Jab", "late": "Kick"}
    wins = {(1, 0), (0, -1), (-1, 1)}
    expected = {(side, me, b if name == "late" else a, a if name == "late" else b, name)
                for side in (1, -1) for me in (0, 1) for a, b in wins for name in plans}
    records = {}
    for row in read(path / "cross_choice.csv"):
        key = tuple(int(row[f]) for f in ("side", "me", "line", "rival")) + (row["plan"],)
        records.setdefault(key, []).append(row)
    check(set(records) == expected, "Missing or unexpected post-clash scenarios")
    for key, rows in records.items():
        _, _, line, rival, plan = key
        ready = 4 + choices[line, rival][1]  # three frozen ticks, then full recoil
        check([int(r["after"]) for r in rows] == list(range(35)), f"Missing response ticks {key}")
        check(int(rows[0]["stun"]) == ready - 4 and
              int(rows[0]["otherStun"]) == choices[rival, line][1], f"Wrong recovery {key}")
        check(all(int(r["clashes"]) == 1 for r in rows), f"Unexpected contact count {key}")
        for t, r in enumerate(rows[:ready]):
            check(int(r["stop"]) == max(0, 3-t) and r["move"] == "None", f"Early launch {key} t{t}")
            check(r["loss"] == r["otherLoss"] == "0", f"Damage during recoil {key}")
        check(rows[ready]["move"] == plans[plan] and int(rows[ready]["age"]) == 0,
              f"Expected {plans[plan]} at {ready}, got {rows[ready]['move']} for {key}")
        if plan in ("wait", "brace"):
            check(all(r["move"] == "None" for r in rows), f"Unwanted follow-up {key}")
        if plan == "brace":
            check(rows[ready]["guard"] == "1" and rows[ready]["parry"] == "0",
                  f"Withdrawal should give a normal held guard {key}")
        end = rows[-1]
        defended = plan in ("brace", "cover")
        check(int(end["deflections"]) == 0 and int(end["blocks"]) == int(defended),
              f"Expected ordinary block only against a held guard {key}")
        check(int(end["loss"]) == 0 and (int(end["otherLoss"]) > 0) == (not defended and plan != "wait"),
              f"Follow-up outcome {key}")
        if plans[plan] == "Kick":
            check(int(end["otherLoss"]) == 210, f"Changed kick damage {key}")
    print(len(records), "post-clash choices on both sides and facings")


def verify_followups(path, control=None):
    """Compare the handoff from recoil at each actual recovery time."""
    rows = read(path / "cross_pose.csv")
    choices = read(path / "cross_choice.csv")
    keys = ("side", "line", "plan")
    def group(records, tick):
        return {tuple(r[k] for k in keys) + (int(r[tick]),): r for r in records}

    inputs = group((r for r in choices if r["me"] == "0"), "after")
    poses = group(rows, "t")
    check(len(poses) == len(rows) == 48 * 35 and poses.keys() == inputs.keys(),
          "Incomplete Wu follow-up capture")
    if control:
        check(choices == read(control / "cross_choice.csv"), "Changed clash or follow-up gameplay")
        previous = group(read(control / "cross_pose.csv"), "t")
        check(previous.keys() == poses.keys(), "Mismatched control")
    for key, r in poses.items():
        check(all(math.isfinite(float(v)) for k, v in r.items() if k not in ("plan", "move")),
              f"Invalid pose {key}")
        check(all(r[k] == inputs[key][k] for k in ("move", "age", "guard", "stun", "stop")),
              f"Wrong input record {key}")
        check(r["face"] == r["side"] and 0 <= float(r["bindError"]) <= .005 and
              all(0 < float(r[k]) < 1 for k in ("viewTipX", "viewTipY")), f"Lost blade {key}")
        check(19 <= float(r["flex"]) <= 100 and 0 <= float(r["wrist"]) <= 32 and
              abs(float(r["roll"])) <= 72.1 and abs(float(r["foreRoll"])) <= 36, f"Arm limit {key}")

    def xyz(row, prefix):
        return tuple(float(row[prefix+k]) - float(row["r"+k]) for k in "xyz")

    def peaks(track, start):
        # Measure relative to the player so the slide off the clash cannot
        # hide a snap in the upper arm. Both endpoints count.
        return [max(math.dist(xyz(track[t-1], bone), xyz(track[t], bone))
                    for t in range(start, start+8)) for bone in "sewht"]

    maxima = {}
    for base in sorted({k[:-1] for k in poses}):
        side, line, plan = base
        track = [poses[base+(t,)] for t in range(35)]
        ready = int(track[0]["stun"]) + 4
        guard = plan == "brace"
        kick = plan in ("change", "last", "late")
        short_kick = kick and int(track[0]["stun"]) < 8
        first = ready-1 if guard else ready
        if control:
            old = [previous[base+(t,)] for t in range(35)]
            # Only the opening of the actual follow-up may differ. Include
            # the last two wind-up samples and the full live contact.
            for i, (before, after) in enumerate(zip(old, track)):
                if (short_kick or guard) and first <= i < first+9:
                    continue
                check(all(math.dist(xyz(before,k), xyz(after,k)) < .002 for k in "sewhbt"),
                      f"Unrelated joint or contact changed {base} t{i}")
        if not kick and not guard:
            continue
        if guard:
            # A lower speed alone could hide a late block or a stalled lift.
            # Require the point to keep rising relative to the heel and the
            # actual guard to be live on the first actionable step.
            check(track[first]["guard"] == "1" and track[first-1]["guard"] == "0",
                  f"Guard timing changed {base}")
            heights = [float(r["ty"]) - float(r["by"]) for r in track[first-1:first+5]]
            check(all(b > a for a,b in zip(heights,heights[1:])), f"Blade stalled {base} {heights}")
            check(all(float(r["ty"]) - float(r["by"]) > 1.40 for r in track[first+4:first+10]),
                  f"Guard not upright {base}")
        label = "guard" if guard else ("late kick" if plan == "late" else "kick")
        values = peaks(track, first)
        maxima[label] = [max(a,b) for a,b in zip(maxima.get(label, values), values)]
        limits = (.215,.215,.19,.19,.50) if guard else (.265,.27,.27,.28,.425)
        if kick and not short_kick:
            limits = (.21,.22,.22,.22,.43)
        check(all(a < b for a,b in zip(values, limits)), f"Follow-up jump {base} {values}")
    for label, stats in maxima.items():
        print(label, "peak shoulder / elbow / wrist / grip / point", *(round(v,4) for v in stats))


def verify_crossing(path):
    tracks = read(path / "cross_input.csv")
    check(len(tracks) == 18, "Missing direction pairs")
    # Costs, time to recover, and retreat speed from each player's side.
    choices = {(0, 0): (48, 6, 1.15), (1, 1): (72, 8, 1.65), (-1, -1): (24, 6, 2.15),
               (1, 0): (64, 4, .35), (0, 1): (68, 9, 2.15), (-1, 1): (16, 4, 1.6),
               (1, -1): (84, 11, 1.4), (0, -1): (36, 4, .5), (-1, 0): (32, 8, 2.35)}
    missing = {(side, a, b) for side in (-1, 1) for a, b in choices}
    for r in tracks:
        key = tuple(int(r[k]) for k in ("side", "a", "b"))
        check(key in missing, f"Duplicate crossing {key}")
        missing.remove(key)
        _, a, b = key
        check([int(r[k]) for k in ("cross", "hp", "foeHP", "stop")] == [1, 0, 0, 3],
              f"Expected a clean crossing {key}")
        for pair, fields in (((a, b), ("guardCost", "stun", "recoil")), ((b, a), ("foeCost", "foeStun", "foeRecoil"))):
            actual = tuple(float(r[k]) for k in fields)
            check(math.dist(actual, choices[pair]) < .001, f"Wrong crossing response {key} {actual}")
    verify_choices(path, choices)
    print("18 clean blade contacts across both facings")


def verify_forward_arc(path):
    rows = read(path / "ward.csv")
    for face in (1, -1):
        cut = [r for r in rows if r["test"] == "forward" and int(r["side"]) == face]
        lead = cut[:15]
        pitch = [math.degrees(math.asin(float(r["bladeUp"]))) for r in lead]
        top = pitch.index(max(pitch))
        check(5 <= top <= 9 and pitch[top] - pitch[-1] > 38, f"Short forward arc {face}")
        check(all((b-a if i < top else a-b) > -1 for i, (a, b) in enumerate(zip(pitch, pitch[1:]))),
              f"Second lift {face}")
        check(float(lead[-1]["edgeDot"]) > .85 and int(lead[-1]["damage"]) == 245,
              f"Lost the forward edge {face}")
        letter = 'R' if face > 0 else 'L'
        for t in range(25):
            check((path / f"lead_{letter}_forward_{t:03}.jpg").is_file(), f"Missing {letter} attack {t}")
        print(face, "forward elevation", round(pitch[top], 1), "to", round(pitch[-1], 1))


def verify(directory, control=None, images=False):
    if (directory / "cross_input.csv").exists() or (directory / "lead_R_forward_024.jpg").exists():
        verify_crossing(directory)
        verify_followups(directory, control if control and (control / "cross_pose.csv").exists() else None)
        verify_forward_arc(directory)
    if control:
        compare(control, directory)
    errors = []
    for side in (1, -1):
        rig, story, hit = data(directory, side)
        check(len(rig) == len(story) == 216, "Expected six 36-tick distances")
        check(len(hit) == 36 and int(hit[14]["hp"]) < int(hit[13]["hp"]) and
              hit[14]["source"].startswith("hit"), f"Missing body hit {side}")
        if control:
            before, events, opened = data(control, side)
            check(len(opened) == len(hit) and all(a["source"] == b["source"] for a, b in zip(opened, hit)),
                  f"Unguarded hit clip changed {side}")
        for index, gap in enumerate((1.30, 1.05, 1.55, 1.80, 2.05, 4.0)):
            span = slice(36*index, 36*(index+1))
            samples, actions = rig[span], story[span]
            near = gap < 4
            label = f"{side:+} {gap:.2f}m"
            for i, (r, a) in enumerate(zip(samples, actions)):
                check(int(r["t"]) == int(a["t"]) == i and float(a["gap"]) == gap, f"Timeline {label}")
                check(int(r["face"]) == side and int(a["crossings"]) == int(near and i >= 14),
                      f"Wrong contact {label} t{i}")
                check(a["hp"] == actions[0]["hp"] and a["otherhp"] == actions[0]["otherhp"],
                      f"Clash damaged fighter {label}")
                check(0 <= float(r["bindError"]) <= .005 and
                      min(float(r[c]) for c in ("guardX", "tipX", "tipY")) > 0,
                      f"Blade {label} t{i}")
                if near and 14 <= i < 23:
                    if a["source"] != "idle" or int(r["guarding"]):
                        errors.append(f"Unexpected {a['source']} {label} t{i}")
                if control and (not near or i < 14):
                    old = before[36*index+i]
                    # Compare clip identity and discrete fields exactly. CSV
                    # samples of Unity rotations vary a few thousandths of a
                    # degree even when the same exchange is run unchanged.
                    for k, value in r.items():
                        if k in ("roll", "foreRoll", "flex", "wrist", "step"):
                            same = abs(float(value)-float(old[k])) <= .01
                        elif k in ("test", "shot", "side", "t", "face", "move", "age", "stop"):
                            same = value == old[k]
                        else:
                            same = abs(float(value)-float(old[k])) <= .001
                        check(same, f"Unrelated motion changed {label} t{i} {k}")
                    check(a["source"] == events[36*index+i]["source"], f"Unrelated clip {label} t{i}")
            if not near:
                continue
            values = excursion(samples, 13, 35)
            print(label, "peak shoulder/wrist/head/tip/arm", *(round(x, 4) for x in values))
            if not all(math.isfinite(v) and v < limit for v, limit in zip(values, (.30, .32, .30, .86, 52))):
                errors.append(f"Rebound spike {label}")
            if images and index == 0:
                direction = "R" if side == 1 else "L"
                for t in range(12, 33):
                    shot = directory / f"rebound_{direction}_{t:03}.jpg"
                    check(shot.is_file() and shot.stat().st_size > 0, f"Missing {shot}")
    check(not errors, f"{len(errors)} issues {errors[:4]}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--control", type=Path)
    parser.add_argument("--images", action="store_true")
    args = parser.parse_args()
    verify(args.directory, args.control, args.images)
