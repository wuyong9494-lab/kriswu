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
    "link unresolved symbol": "undefined symbols?|symbol.s. not found",
    "link duplicate symbol": "duplicate symbols?",
    "link image size": "out of range|too far away|branch islands?|too large for|section too large|too many sections",
    "link library": "framework .*not found|library .*not found|could not find or use auto-linked|cannot link directly",
    "link assertion": "assertion failed|ld: internal error|linker failed with assertion",
    "link file": "cannot open|could not open|file is not of required architecture|malformed object",
    "developer agreement": "agreement|license|contract",
    "developer portal": "developer portal|communication with apple|apple services|couldn.t communicate",
    "developer access": "not authorized|credentials|access forbidden|authentication failed|permission denied",
    "certificate": "certificate|identity found|signing identities",
    "signer not in profile": r"provisioning profile .*?(?:doesn.t|does not) include (?:the )?signing certificate",
    "certificate quota": r"(?:maximum|limit|too many|already has).{0,100}certificates?|certificates?.{0,100}(?:limit|maximum)",
    "certificate creation": r"(?:failed|unable|cannot|couldn.t) to (?:create|generate) (?:an? )?.{0,30}certificate",
    "signer missing": r"no signing certificate|no valid signing identities|private key.*(?:missing|not found)|missing private key",
    "profile unavailable": r"no profiles for|couldn.t find .{0,40}provisioning profiles|no valid provisioning profile",
    "validity": r"(?:expired|revoked|not yet valid)",
    "provisioning": "provisioning|no profiles|profile for|requires a development team",
    "capability": "entitlement|support the|capabilit",
    "signing": "code ?sign|codesign|signing for",
    "network": "timed out|network connection|internet connection|could not resolve",
    "missing archive team": r"no team|no teamid|team id(?:entifier)? (?:not|is missing)|requires a team",
    "archive signing state": r"unsigned|not signed|must be signed|not code.signed|ad.hoc sign|signing style",
    "distribution identity": r"apple distribution|iphone distribution|ios distribution|distribution certificate",
    "development identity": r"apple development|iphone developer|ios development|development certificate",
    "cloud signing": r"cloud.managed|cloud signing|cloud.signing",
    "export metadata": r"not an ios|not a valid archive|malformed archive|generic xcode archive|exportoptions",
    "build phase": "phasescriptexecution|script phase",
}


def failure_line(line):
    # ld can print a specific reason without an "error:" prefix immediately
    # before clang emits only "linker command failed". Never log its contents.
    return re.search(r"error:|failed with|fatal error|signal [0-9]+|stack dump|^\s*(?:ld: (?!warning:|note:)|undefined symbols?\b|duplicate symbols?\b)", line, re.I)


def categories(lines):
    result = set()
    for line in lines:
        if not failure_line(line):
            continue
        for label, pattern in REASONS.items():
            if re.search(pattern, line, re.I):
                result.add(label)
        source = re.search(r"/(DutyHours(?:Collection|Workbook|Service|View|Style|InvitationCard|TrialReport)|WeeklyPlanner(?:View|Sheets)?|WuMindStore|AppStore(?:\+(?:Reminders|WeeklyPlanner))?|NotificationService|WuMindDutyBridge|ShiftApp|(?:AllFeatures|DepartmentPlanner|Diagnostics|DutyWorkbench|Settings|WorkLog)View)\.swift:(\d{1,6}):(\d{1,5}): error:", line)
        if source:
            result.add("{} line {} column {}".format(*source.groups()))
    return sorted(result) or ["unclassified Xcode failure"]


def only_profile_mismatch(lines):
    # A newly issued development identity may not be in the automatic
    # profile yet. Only this specific pre-export error is retryable.
    mismatch = False
    for line in lines:
        if not failure_line(line):
            continue
        if not re.search(REASONS["signer not in profile"], line, re.I):
            return False
        if set(categories([line])) - {"signer not in profile", "provisioning", "certificate", "signing"}:
            return False
        mismatch = True
    return mismatch


if __name__ == "__main__":
    with Path(sys.argv[1]).open(errors="replace") as build:
        if sys.argv[2:] == ["--profile-mismatch"]:
            sys.exit(0 if only_profile_mismatch(build) else 1)
        print("Testing archive diagnostics - " + ", ".join(categories(build)[:16]))
