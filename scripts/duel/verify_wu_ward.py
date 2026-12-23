#!/usr/bin/env python3
"""Check real, post-animation Wu defence and response traces from CaptureCourt."""
import csv
from pathlib import Path
import sys


def verify(source):
    errors = []
    contacts = set()
    maximum = dict.fromkeys(["roll","foreRoll","flex","wrist","step"],0.)
    with source.open() as f:
        for row in csv.DictReader(f):
            key = (int(row["side"]), row["test"])
            fields = {k:float(v) for k,v in row.items() if k not in ("test","shot")}
            for name,limit in (("roll",80),("foreRoll",36),("flex",100),("wrist",32),("step",90)):
                value = abs(fields[name])
                maximum[name] = max(maximum[name],value)
                if not value <= limit:
                    errors.append((key,row["t"],name,value))
            if fields["flex"] < 19 or fields["tipY"] < 0:
                errors.append((key,row["t"],"elbow or blade floor"))
            if key in contacts or not (fields["deflects"] or fields["blocks"]):
                continue
            contacts.add(key)
            x, point = fields["guardX"],fields["tipX"]
            rise = fields["tipY"] - fields["baseY"]
            print("contact",*key, "base, tip, rise", round(x,3), round(point,3), round(rise,3))
            if not (x>0 and point>0 and rise>.18):
                errors.append((key,row["t"],"blade not braced in front"))
    if contacts != {(side,test) for side in (-1,1) for test in ("block","tap","reply","shadow","break")}:
        errors.append("missing defensive contact")
    print("maxima", maximum, "errors", len(errors), errors[:8])
    # Only the linked-cut capture records the extra mesh probes. A single
    # missing side must still fail, without changing older defence captures.
    if source.name == "ward.csv" and any((source.parent / f"turn_{side}.csv").exists()
                                         for side in (1, -1)):
        if __package__:
            from .verify_wu_cut_entry import verify as verify_entry
            from .verify_wu_turn import verify as verify_turn
        else:
            from verify_wu_cut_entry import verify as verify_entry
            from verify_wu_turn import verify as verify_turn
        verify_turn(source.parent)
        verify_entry(source.parent)
        if any(source.parent.glob("grip_*.csv")):
            if __package__:
                from .verify_wu_grip import verify as verify_grip
            else:
                from verify_wu_grip import verify as verify_grip
            verify_grip(source.parent, control=source.parent)
        if any(source.parent.glob("lead_*.jpg")):
            if __package__:
                from .verify_wu_lead import verify as verify_lead
            else:
                from verify_wu_lead import verify as verify_lead
            verify_lead(source.parent, images=True)
        if any(source.parent.glob("rebound_*.jpg")):
            if __package__:
                from .verify_wu_rebound import verify as verify_rebound
            else:
                from verify_wu_rebound import verify as verify_rebound
            verify_rebound(source.parent, images=True)
        if (source.parent / "release_input.csv").exists() or any(source.parent.glob("return_*.jpg")):
            if __package__:
                from .verify_wu_release import verify as verify_release
            else:
                from verify_wu_release import verify as verify_release
            verify_release(source.parent, images=True)
    if (source.parent / "form_steel.csv").is_file() or any(source.parent.glob("form_*.jpg")):
        if __package__:
            from .verify_wu_steel import verify as verify_steel
        else:
            from verify_wu_steel import verify as verify_steel
        if verify_steel(source):
            errors.append("Unsafe sword sweep")
    if any(source.parent.glob("flinch_*.csv")):
        if __package__:
            from .verify_wu_flinch import verify as verify_flinch
        else:
            from verify_wu_flinch import verify as verify_flinch
        verify_flinch(source.parent)
    return bool(errors)


if __name__ == "__main__":
    sys.exit(verify(Path(sys.argv[1])))
