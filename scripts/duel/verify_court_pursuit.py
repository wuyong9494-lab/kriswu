#!/usr/bin/env python3
"""Check the choice after losing a heavy crossing in the real court simulation."""
import argparse
import math
from pathlib import Path

if __package__:
    from .verify_wu_brace import check, read
else:
    from verify_wu_brace import check, read

MOVES = {
    "hold": "Heavy", "brace": "None", "kick": "Kick", "back": "DashBack",
    "close": "DashForward", "catch": "None", "bait": "None", "change": "None",
    "cancel": "None", "return": "Jab",
}
FILMED = ("hold", "brace", "back", "catch")


def verify(root):
    samples = read(root / "pursuit.csv")
    check(len(samples) == 2*len(MOVES)*43, "Incomplete pursuit study")
    for side in (1, -1):
        records = {}
        for plan, expected in MOVES.items():
            label = f"side {side} {plan}"
            seq = [r for r in samples if int(r["side"]) == side and r["plan"] == plan]
            check([int(r["t"]) for r in seq] == list(range(43)), f"Missing ticks {label}")
            records[plan] = seq
            for t, r in enumerate(seq):
                tag = f"{label} t{t}"
                check(math.isfinite(float(r["gap"])) and float(r["gap"]) > 0, f"Invalid gap {tag}")
                if "ink" in r:
                    check(0 <= float(r["ink"]) < .01, f"Full screen flash on ordinary pursuit {tag}")
                if plan in FILMED and t <= 34:
                    fn = f"pursuit_{side}_{plan}_{t:02}.jpg"
                    check(r["shot"] == fn and (root/fn).stat().st_size > 1024, f"Missing shot {tag}")
                check(int(r["timer"]) == int(t == 10 and plan != "back"), f"Missing timer {tag}")
                if t < 14:
                    # Three ticks of shared stop, then a full ten / four ticks of recoil.
                    check(int(r["clashes"]) == 1 and int(r["stop"]) == max(3-t,0), f"Hit stop {tag}")
                    check(int(r["stun"]) == 10-max(0,t-3) and
                          int(r["otherStun"]) == max(4-max(0,t-3),0), f"Changed advantage {tag}")
                    check(r["move"] == "None" and not any(int(r[k]) for k in
                          ("catchTicks", "cooldown", "loss", "otherLoss", "parry")), f"Early action {tag}")
                if plan != "hold" and t >= 14:
                    check(r["move"] != "Heavy", f"Delayed timer stole action {tag}")
            check(seq[1]["blade"] == seq[1]["held"] == "1", f"No original press {label}")
            check(seq[8]["otherMove"] == ("None" if plan == "bait" else "Jab"), f"Wrong chase {label}")
            first = seq[14]
            check(first["move"] == expected, f"Wrong choice {label}: {first['move']}")
            braced = plan in ("brace", "cancel")
            catch = plan in ("catch", "bait", "change")
            check(int(first["guarding"]) == int(braced) and int(first["parry"]) == 0,
                  f"Missing guard or free parry {label}")
            check((int(first["catchTicks"]), int(first["cooldown"])) ==
                  ((15, 65) if catch else (0, 0)), f"Wrong catch/cooldown {label}")
            if braced:
                check(seq[13]["guard"] == "1", f"Guard not held {label}")
            if plan == "back":
                check(int(seq[5]["stick"]) == -side and seq[5]["step"] == "1" and
                      seq[14]["stick"] == "0", f"Back step did not retain its direction {label}")
            if plan == "change":
                check(seq[5]["step"] == seq[13]["catch"] == "1", f"Missing late switch {label}")
            if plan in ("return", "cancel"):
                check(seq[5]["catch"] == seq[13]["blade" if plan == "return" else "guard"] == "1",
                      f"Missing withdrawn catch {label}")
            if plan == "bait":
                check(seq[29]["catchTicks"] == "0" and int(seq[29]["lockout"]) > 0
                      and int(seq[29]["cooldown"]) > 0, f"No whiff risk {label}")
            result = seq[-1]
            if braced:
                check((result["blocks"], result["deflects"], result["loss"]) == ("1", "0", "0"),
                      f"Guard lost or converted into a parry {label}")
            if plan in ("change", "catch"):
                check((result["blocks"], result["deflects"], result["loss"]) == ("0", "1", "0"),
                      f"Catch failed against the chase {label}")
            if plan == "hold":
                check(int(result["loss"]) > 0 and result["otherLoss"] == "0", f"Free heavy {label}")
            if plan == "back":
                check(float(result["gap"]) > float(first["gap"]) + .4, f"Step did not retreat {label}")
            print(label, expected, "guard / catch / block / deflect / loss",
                  first["guarding"], first["catchTicks"], *(seq[-1][k] for k in ("blocks", "deflects", "loss")))
        for a, b in (("change", "catch"), ("cancel", "brace")):
            for t in range(14, 43):
                for k in ("move", "guarding", "catchTicks", "cooldown", "blocks", "deflects", "loss", "otherLoss"):
                    check(records[a][t][k] == records[b][t][k], f"Late change differs {side} {a} t{t} {k}")
    print("PASS 20 pursuit cases, both facings, late changes and whiff recovery")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    verify(parser.parse_args().directory)
