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
    return bool(errors)


if __name__ == "__main__":
    sys.exit(verify(Path(sys.argv[1])))
