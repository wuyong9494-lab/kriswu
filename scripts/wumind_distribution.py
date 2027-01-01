"""Testing archive preparation and independent checks on the exported IPA.

Only Xcode can produce the distribution package. Local ad-hoc signatures are
build metadata carriers for a runner with no Development signing identity.
They must never pass verify_ipa or be uploaded.
"""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

from wumind_testflight import BUNDLE, FlightError, check_archive

GROUP = "group.com.kriswu.shiftreminder"
FILES = {
    BUNDLE + ".widget": "Widget/ShiftWidget.entitlements",
    BUNDLE + ".tendershare": "TenderShareExtension/TenderShareExtension.entitlements",
    BUNDLE: "App/ShiftReminder.entitlements",
}
CAPABILITIES = {
    "com.apple.developer.game-center",
    "com.apple.developer.usernotifications.communication",
    "com.apple.developer.usernotifications.time-sensitive",
}


def require(ok, reason):
    if not ok:
        raise FlightError(reason)


def command(*args):
    result = subprocess.run(args, capture_output=True, timeout=240)
    require(result.returncode == 0, "Local signature, entitlement or package inspection failed.")
    return result


def bundles(app):
    extensions = list((app / "PlugIns").glob("*.appex"))
    result = {}
    for bundle in [*extensions, app]:
        require(bundle.is_dir() and not bundle.is_symlink(), "Invalid archive bundle.")
        attributes = plistlib.loads((bundle / "Info.plist").read_bytes())
        identifier = attributes["CFBundleIdentifier"]
        require(identifier in FILES and identifier not in result, "Unrecognized app or extension.")
        require((bundle == app) == (identifier == BUNDLE), "Invalid app role.")
        result[identifier] = bundle
    require(set(result) == set(FILES), "Missing Widget or Share extension.")
    return result


def signed_test_push(identifier):
    return (identifier == BUNDLE and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("GITHUB_REF") == "refs/heads/codex/yong-reliability-review"
            and os.environ.get("DUTY_TEST_APNS_ENABLED") == "1")


def check_permissions(values, identifier, team):
    require(values.get("com.apple.security.application-groups") == [GROUP],
            "The shared App Group must be preserved.")
    if identifier == BUNDLE:
        require(all(values.get(c) is True for c in CAPABILITIES), "Missing app capabilities.")
    if signed_test_push(identifier):
        require(values.get("aps-environment") == "production", "Expected the TestFlight APNs entitlement.")
    require(values.get("application-identifier") == team + "." + identifier and
            values.get("com.apple.developer.team-identifier") == team, "Unexpected team or application identifier.")
    require(not values.get("get-task-allow"), "Debug permissions are prohibited.")


def check_authority(details, team):
    lines = details.splitlines()
    require("TeamIdentifier=" + team in lines and
            any(line.startswith(("Authority=Apple Distribution:", "Authority=iPhone Distribution:")) for line in lines)
            and not any(line.startswith("Signature=adhoc") for line in lines),
            "Expected an Apple distribution signature on every target.")


def prepare(app, team):
    check_archive(os.environ, app / "Info.plist")
    with tempfile.TemporaryDirectory() as temp:
        for identifier, bundle in bundles(app).items():
            for code in (bundle / "Frameworks").glob("*"):
                if code.suffix in {".framework", ".dylib"}:
                    command("codesign", "--force", "--sign", "-", "--timestamp=none", code)
            values = plistlib.loads(Path(FILES[identifier]).read_bytes())
            values["application-identifier"] = team + "." + identifier
            values["com.apple.developer.team-identifier"] = team
            values["get-task-allow"] = False
            # Apple uses its distribution APNs entitlement for TestFlight. Only
            # the temporary test archive is signed, no app service is enabled.
            if signed_test_push(identifier):
                values["aps-environment"] = "production"
            check_permissions(values, identifier, team)
            entitlements = Path(temp) / "permissions.plist"
            entitlements.write_bytes(plistlib.dumps(values))
            command("codesign", "--force", "--sign", "-", "--timestamp=none",
                    "--generate-entitlement-der", "--entitlements", entitlements, bundle)
        command("codesign", "--verify", "--deep", "--strict", app)
    print("Testing archive has the expected app, extensions and entitlements. Distribution signing required.")


def verify_ipa(ipa, team):
    require(ipa.suffix == ".ipa" and ipa.is_file() and not ipa.is_symlink(), "Expected one Apple export.")
    with tempfile.TemporaryDirectory() as temp:
        command("ditto", "-x", "-k", ipa, temp)
        apps = list((Path(temp) / "Payload").glob("*.app"))
        require(len(apps) == 1, "Unexpected IPA payload.")
        app = apps[0]
        check_archive(os.environ, app / "Info.plist")
        command("codesign", "--verify", "--deep", "--strict", app)
        for identifier, bundle in bundles(app).items():
            attrs = plistlib.loads((bundle / "Info.plist").read_bytes())
            require(attrs["CFBundleVersion"] == os.environ["TARGET_BUILD"], "Extension build number mismatch.")
            details = command("codesign", "-dv", "--verbose=4", bundle).stderr.decode(errors="replace")
            check_authority(details, team)
            signed = command("codesign", "-d", "--entitlements", "-", "--xml", bundle)
            check_permissions(plistlib.loads(signed.stdout), identifier, team)
    print("Verified Apple distribution signatures, team, gateway, build, extensions and capabilities.")


if __name__ == "__main__":
    try:
        team = os.environ["APPLE_TEAM_ID"]
        require(re.fullmatch(r"[A-Z0-9]{10}", team), "Missing Apple team.")
        require(os.environ.get("GITHUB_REPOSITORY") == "wuyong9494-lab/kriswu" and
                os.environ.get("GITHUB_REF") == "refs/heads/codex/yong-reliability-review" and
                os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch" and
                os.environ.get("GITHUB_RUN_ATTEMPT") == "1", "Unexpected Testing invocation.")
        op, path = sys.argv[1:]
        require(op in ("prepare", "verify"), "Invalid distribution operation.")
        (prepare if op == "prepare" else verify_ipa)(Path(path), team)
    except FlightError as exc:
        sys.exit(str(exc))
    except Exception as exc:
        sys.exit(f"Stopped during Testing code-sign checks ({type(exc).__name__}).")
