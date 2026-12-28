"""Classify an unsuccessful archive without printing the private build log."""
import re
import sys
from pathlib import Path

# Never copy free-form build messages, paths, IDs, source text or build flags.
REASONS = {
    "gateway selection": "invalid wumind gateway selection",
    "disk space": "no space left on device|not enough space",
    "memory pressure": "signal 9|killed: 9|out of memory|memory allocation|memory pressure",
    "compiler crash": "signal 11|signal 6|stack dump|segmentation fault|please submit a bug",
    "compiler timeout": "unable to type-check",
    "Swift isolation": "actor.isolated|isolated context|nonisolated context",
    "Swift name lookup": "cannot find|has no member|no such module",
    "Swift availability": "only available|is unavailable",
    "Swift types": "ambiguous|does not conform|cannot convert|could not be inferred|initializer|no exact matches",
    "Swift compilation": "swiftcompile|swift compiler|swiftemitmodule",
    "SDK or destination": "unable to find a destination|platform is not installed|unavailable destination",
    "missing inputs": "cannot be found|no such file|file not found",
    "asset catalog": "assetcatalog|actool|app icon",
    "link": "linker command|undefined symbols|duplicate symbol",
    "developer agreement": "agreement|license|contract",
    "developer portal": "developer portal|communication with apple|apple services|couldn.t communicate",
    "developer access": "not authorized|credentials|access forbidden|authentication failed|permission denied",
    "certificate": "certificate|identity found|signing identities",
    "provisioning": "provisioning|no profiles|profile for|requires a development team",
    "capability": "entitlement|support the|capabilit",
    "signing": "code ?sign|codesign|signing for",
    "network": "timed out|network connection|internet connection|could not resolve",
    "build phase": "phasescriptexecution|script phase",
}


def categories(lines):
    result = set()
    for line in lines:
        if not re.search(r"error:|failed with|fatal error|signal [0-9]+|stack dump", line, re.I):
            continue
        for label, pattern in REASONS.items():
            if re.search(pattern, line, re.I):
                result.add(label)
        source = re.search(r"/(DutyHours(?:Collection|Workbook|Service|View)|WeeklyPlannerView|WuMindStore)\.swift:(\d{1,6}):(\d{1,5}): error:", line)
        if source:
            result.add("{} line {} column {}".format(*source.groups()))
    return sorted(result) or ["unclassified Xcode failure"]


if __name__ == "__main__":
    with Path(sys.argv[1]).open(errors="replace") as build:
        print("Testing archive diagnostics - " + ", ".join(categories(build)[:16]))
