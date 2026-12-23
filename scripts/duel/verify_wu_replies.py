"""Check post-skinning Wu deflection replies against real combat and buffered inputs."""
import csv
import math
import sys
from collections import defaultdict
from pathlib import Path


def verify(root):
    def rows(name):
        with (root / name).open(encoding="utf-8-sig", newline="") as stream:
            yield from csv.DictReader(stream)

    trials = defaultdict(list)
    for row in rows("replies.csv"):
        trials[int(row["side"]), row["test"]].append(row)
    expected = {"rise": ("WeaponUp", 15), "step": ("WeaponForward", 14), "sand": ("WeaponDown", 16)}
    samples = ("rise", "step", "sand", "riseCancel", "stepCancel", "sandCancel", "riseTap",
               "stepBuffer", "sandBuffer", "sandStand", "sandCrouch", "stepStand", "stepBroken")
    assert set(trials) == {(side, name) for side in (1, -1) for name in samples}
    shots = set()
    peak = 0.
    for (side, name), run in trials.items():
        key = (side, name)
        assert [int(r["t"]) for r in run] == list(range(104)), key
        assert sum(int(r["press"]) for r in run) == 1, key
        assert run[-1]["deflect"] == "1" and run[-1]["hp"] == run[0]["hp"], key
        moves = [r for r in run if r["move"] != "None"]
        broken = name == "stepBroken"
        wanted, startup = ("Finisher", 16) if broken else expected[name[:4]]
        assert {r["move"] for r in moves} == {wanted}, key
        assert int(moves[0]["age"]) == 0 and run[-1]["move"] == "None", (key, "recovery")
        assert all(0 <= float(r["bind"]) < .001 and 0 < float(r["vx"]) < 1 and
                   0 < float(r["vy"]) < 1 for r in run), (key, "mount or camera")
        assert all(0 <= float(r["wrist"]) < 32 and 0 <= float(r["elbow"]) < 132 for r in run), key
        # Look for the actual hit/block freeze, not the press or the frame before it.
        contacts = [r for prev, r in zip(run, run[1:]) if r["move"] != "None"
                    and int(r["stop"]) > int(prev["stop"])]
        assert len(contacts) == 1 and int(contacts[0]["age"]) == startup, (key, "timing")
        hit = contacts[0]
        assert float(hit["edge"]) > (.75 if name == "sandCrouch" else .80), (key, hit["edge"])
        # A high catch can replace the startup, but it must still lead to
        # a full stroke. Sample the ordinary finish before any guard cancel.
        if name in expected:
            load, follow, elbow, wrist = {
                "rise": (7, 14, .10, .30),
                "step": (8, 17, .20, .32),
                "sand": (6, 20, .14, .21),
            }[name]
            a, b = (next(r for r in moves if int(r["age"]) == age) for age in (load, follow))
            for axis, minimum in (("ey", elbow), ("wy", wrist)):
                drop = float(a[axis]) - float(b[axis])
                assert drop >= minimum, (key, axis, "short stroke", drop)
        blocked = name in ("sandCrouch", "stepStand")
        if name.endswith(("Stand", "Crouch")):
            prior = run[int(hit["t"]) - 1]
            assert prior["foeGuard"] == "1" and (prior["foeLow"] == "1") == name.endswith("Crouch"), key
        assert (int(run[-1]["foeHP"]) < int(run[0]["foeHP"])) != blocked, (key, "damage")
        credit = int(not blocked and not broken)
        assert int(run[-1]["credit"]) == credit and max(int(r["landed"]) for r in run) == credit, key
        if not broken:
            assert int(moves[0]["reply"]) == 1
            if name.endswith("Buffer"):
                assert int(moves[0]["t"]) == 1 + next(int(r["t"]) for r in run if r["press"] == "1")
            if name.endswith("Cancel") or name == "riseTap":
                normal_end = max(int(r["t"]) for r in trials[side, name[:4]] if r["move"] != "None")
                assert int(moves[-1]["t"]) == normal_end - (27 if name.startswith("rise") else 0), key
                assert any(r["guard"] == "1" for r in run[int(moves[-1]["t"])+1:]), key
        mirror = trials[-side, name]
        for r, twin in zip(run, mirror):
            for k in ("deflect", "stop", "move", "age", "hp", "foeHP", "credit", "blocks"):
                assert r[k] == twin[k], (side, name, r["t"], k)
            if r["shot"]:
                assert (root / r["shot"]).stat().st_size > 1024
                shots.add((side, name, int(r["t"])))
        wrists = [[float(r["w" + c]) for c in "xyz"] for r in run]
        speed = max(math.dist(a, b) for a, b in zip(wrists, wrists[1:]))
        assert speed < .27, (key, "wrist jump", speed)
        peak = max(peak, speed)
    if shots or "--require-images" in sys.argv:
        assert shots == {(s, k, t) for s in (-1, 1) for k in expected for t in range(0, 92, 2)}
    # The contact renderer sees the resolved outcome for both facings.
    # Deflections, blocks and posture breaks must never borrow Wu's hit motif.
    bursts = defaultdict(list)
    for r in rows("reply_bursts.csv"):
        bursts[int(r["side"]), r["test"]].append(r)
    assert set(bursts) == set(trials)
    stills = set()
    replies = 0
    for (side, name), run in trials.items():
        key = (side, name)
        data = bursts[key]
        assert [int(r["t"]) for r in data] == list(range(len(run))), key
        contact = next(i for i in range(1, len(run)) if run[i]["move"] != "None"
                       and int(run[i]["stop"]) > int(run[i-1]["stop"]))
        profile = expected[name[:4]][0] if run[-1]["credit"] == "1" else "None"
        hit = data[contact]
        assert int(hit["serial"]) == int(data[contact-1]["serial"]) + 1, key
        assert all(r["serial"] == hit["serial"] for r in data[contact:]), (key, "duplicate impact")
        assert all(r["profile"] == "None" for r in data[:contact]), (key, "premature trail")
        assert all(r["profile"] == profile for r in data[contact:]), (key, "wrong strike")
        if profile != "None":
            replies += 1
            assert hit["kind"] == "Reply" and 0 < float(hit["u"]) < 1 and 0 < float(hit["v"]) < 1, key
            assert all(math.isfinite(float(r["sweep"])) and r["sweep"] == hit["sweep"]
                       for r in data[contact:]), (key, "direction drift")
            assert all(0 < int(r["vertices"]) <= 640 for r in data[contact:contact+8]), key
            assert int(data[-1]["vertices"]) == 0, (key, "effect at rest")
            assert all(float(r["age"]) <= .03334 for r, p in zip(data[contact:], run[contact:])
                       if int(p["stop"]) > 0), (key, "advanced during stop")
        else:
            assert hit["kind"] == ("Break" if name == "stepBroken" else "Guard"), key
        for r in data:
            if not r["still"]:
                continue
            elapsed = int(r["t"]) - contact
            stills.add((side, name, elapsed))
            shot = (root / r["still"]).read_bytes()
            assert len(shot) > 1024
            if elapsed != 14:
                assert shot != (root / ("old_" + r["still"])).read_bytes()
                assert shot != (root / ("clean_" + r["still"])).read_bytes()
    if stills or "--sparks" in sys.argv:
        assert stills == {(s, k, t) for s in (-1, 1) for k in expected for t in (0, 10, 14)}
    print(f"Wu impacts: {replies} confirmed replies, {len(stills)} live views")
    surfaces, clashes = defaultdict(set), []
    for row in rows("reply_steel.csv"):
        key = int(row["side"]), row["test"], int(row["t"])
        if row["part"] == "offHand" and "offHand" in surfaces[key]:
            raise ValueError(f"Multiple empty gloves at {key}")
        surfaces[key].add(row["part"])
        assert int(row["triangles"]) > 0
        for section in ("blade", "guard", "tail"):
            if int(row[section]):
                clashes.append((key, row["part"], section))
    assert set(surfaces) == {(s, k, t) for s, k in trials for t in range(104)}
    for key, parts in surfaces.items():
        assert {"body", "top", "legs", "armor", "details", "offHand"} <= parts, key
    assert not clashes, (len(clashes), clashes[:6])
    print(f"Wu: {len(trials)} exchanges, {len(surfaces)} steel samples, {len(shots)} shots, "
          f"max wrist step {peak:.3f} m, no body contacts")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
