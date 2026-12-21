"""Check free play between the in-engine rival and player-side spectator."""
import csv
import math
import json
import sys
from pathlib import Path

from verify_court_timing import allowed, heroes, read_traces


def audit(root):
    failures = []
    for hero in heroes:
        with (root / f"trial_{hero}.jsonl").open(encoding="utf-8-sig") as packets:
            start, earned, end, reset = map(json.loads, packets)
        for hud in (start, earned, end, reset):
            count = int(hud is earned or hud is end)
            if not (hud["courtRules"] and not hud["p1AutoPilotActive"] and hud["roundNumber"] == 1
                    and hud["precisionP1"] == hud["replyHitsP1"] == count
                    and hud["p1Wins"] == int(hud is end) and hud["p2Wins"] == 0
                    and hud["matchOver"] == (hud is end) and (hud is not end or hud["winnerIndex"] == 0)):
                failures.append((hero, "invalid trial transition"))
        traces = read_traces(root / f"round_{hero}.csv")
        with (root / f"spar_{hero}.csv").open() as stream:
            all_rows = list(csv.DictReader(stream))
        for side in (1, -1):
            rows = [r for r in all_rows if int(r["side"]) == side]
            def check(ok, reason):
                if not ok:
                    failures.append((hero, side, reason))
            check(len(rows) >= 240 and all(int(r["t"]) == t for t, r in enumerate(rows)),
                  "short or discontinuous bout")
            if not rows:
                continue
            moves = [{r[who] for r in rows} - {"None"} for who in ("a", "b")]
            check(all(m and m <= allowed for m in moves), "idle fighter or invalid move")
            check(not any(int(r["legacy"]) for r in rows), "legacy power")
            distances = [float(r["gap"]) for r in rows]
            check(all(math.isfinite(d) for d in distances) and min(distances) < 2.2, "never engaged")
            room = [float(r["room"]) for r in rows]
            check(all(abs(x) < .315 for x in room) and max(room) > .05, "display separation missing or excessive")
            check(all(abs(x-y) < .043 for x, y in zip(room, room[1:])), "abrupt display separation")
            hp = lambda r: int(r["hp"]) + int(r["otherhp"])
            damage = hp(rows[0]) - min(map(hp, rows))
            counts = [int(rows[-1][key]) for key in ("blocks", "parries", "clashes")]
            check(damage > 0 or sum(counts) > 0, "no contact")
            check((root / f"spar_{hero}_{side}.jpg").is_file(), "no combat frame")
            if hero != "WuYong":
                def peak(key):
                    return max(r["ward"] for r in traces[side, key, 1.3])
                check(0 < peak("block") < peak("shadow") < peak("strong") <= 1, "guard layers")
                reply = traces[side, "reply", 1.3]
                check(all(r["ward"] == 0 for r in reply if r["otherhp"] < reply[0]["otherhp"]),
                      "residual guard during confirmed hit")
            print(hero, side, "moves", *[len(x) for x in moves], "damage", damage,
                  "blocks/parries/clashes", counts, "catches", sum(int(r["catch"]) for r in rows))
    print("sparring errors", len(failures), failures[:16])
    return int(bool(failures))


if __name__ == "__main__":
    sys.exit(audit(Path(sys.argv[1])))
