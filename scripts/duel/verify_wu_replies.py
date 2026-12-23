"""Check the real, post-skinning deflection replies, including mirrored buffered taps."""
import csv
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
    clashes = []
    sampled = set()
    for row in rows("reply_steel.csv"):
        key = int(row["side"]), row["test"], int(row["t"])
        sampled.add(key)
        for part in ("blade", "guard", "tail"):
            if int(row[part]):
                clashes.append((key, row["part"], part))
    expected = {"rise": "WeaponUp", "step": "WeaponForward", "sand": "WeaponDown"}
    samples = ("rise", "step", "sand", "riseCancel", "stepCancel", "sandCancel",
               "stepBuffer", "sandBuffer", "sandStand", "sandCrouch", "stepStand", "stepBroken")
    assert set(trials) == {(side, name) for side in (1, -1) for name in samples}
    for (side, name), run in trials.items():
        assert [int(r["t"]) for r in run] == list(range(104)), (side, name)
        assert sum(int(r["press"]) for r in run) == 1, (side, name)
        moves = {r["move"] for r in run if r["move"] != "None"}
        wanted = "Finisher" if name == "stepBroken" else expected[name[:4]]
        assert moves == {wanted}, (side, name, moves)
        assert max(float(r["bind"]) for r in run) < .001, (side, name, "blade mount")
        assert run[-1]["move"] == "None", (side, name, "recovery")
        if not name.endswith("Buffer"):
            assert all((side, name, t) in sampled for t in range(104))
        if name[:4] == name or name.endswith(("Buffer", "Cancel")):
            assert run[-1]["credit"] == "1" and any(r["landed"] == "1" for r in run), (side, name)
        if name in ("sandCrouch", "stepStand", "stepBroken"):
            assert run[-1]["credit"] == "0", (side, name)
        if name == "sandStand":
            assert run[-1]["credit"] == "1", (side, name)
        mirror = trials[-side, name]
        for r, twin in zip(run, mirror):
            for k in ("deflect", "stop", "move", "age", "hp", "foeHP", "credit", "blocks"):
                assert r[k] == twin[k], (side, name, r["t"], k)
            if r["shot"]:
                assert (root / r["shot"]).is_file()
    assert not clashes, (len(clashes), clashes[:4])
    print(f"Wu replies: {len(trials)} exchanges, {len(sampled)} steel samples, no body contacts")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
