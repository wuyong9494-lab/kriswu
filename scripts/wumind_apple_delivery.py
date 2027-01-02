"""ShiftReminder TestFlight operations. Importing the module performs no I/O."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

from wumind_testflight import (BUNDLE, VERSION, FlightError, NoRedirect, beta_groups,
                               delivery_status, find_build, linked_ids, testing_url)


def request_apple(method, path, body=None):
    import jwt

    now = int(time.time())
    signed = jwt.encode({"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600,
                         "aud": "appstoreconnect-v1"}, os.environ["ASC_KEY_P8"],
                        algorithm="ES256", headers={"kid": os.environ["ASC_KEY_ID"]})
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
                                 data=None if body is None else json.dumps(body).encode(),
                                 headers={"Authorization": f"Bearer {signed}", "Content-Type": "application/json"})
    try:
        with urllib.request.build_opener(NoRedirect).open(req, timeout=30) as response:
            data = response.read()
            return json.loads(data) if data else {}
    except urllib.error.HTTPError as error:
        if error.code == 409:
            # Log only the operation and machine error code, never ASC payloads or identifiers.
            resource = path.split("/")[2].split("?")[0]
            operation = {"betaBuildLocalizations": "beta notes", "buildBetaDetails": "notifications",
                         "betaGroups": "group link", "betaAppReviewSubmissions": "beta review"}.get(resource, "build")
            try:
                code = json.loads(error.read(16384))["errors"][0]["code"]
                if not re.fullmatch(r"[A-Z][A-Z0-9_.-]{0,80}", code):
                    code = "UNKNOWN"
            except (ValueError, KeyError, IndexError, TypeError, OSError):
                code = "UNKNOWN"
            print(f"Apple conflict during {operation} ({code}).", file=sys.stderr)
        raise


def get_app(asc):
    apps = asc("GET", f"/v1/apps?filter[bundleId]={BUNDLE}")["data"]
    if len(apps) != 1 or apps[0]["attributes"].get("bundleId") != BUNDLE:
        raise FlightError("Cannot identify one ShiftReminder app.")
    return apps[0]["id"]


def next_build(asc, app):
    beta_groups(asc, app)
    builds = asc("GET", f"/v1/builds?filter[app]={app}&filter[preReleaseVersion.platform]=IOS"
                 "&sort=-uploadedDate&limit=200")["data"]
    numbers = [int(b["attributes"]["version"]) for b in builds
               if re.fullmatch("[0-9]+", b["attributes"]["version"])]
    number = str(max([793] + numbers) + 1)
    if find_build(asc, app, number):
        raise FlightError("Build number already taken. Inspect Apple before uploading.")
    return number


def receipt(env):
    target = env.get("TARGET_BUILD", "")
    if not re.fullmatch("[1-9][0-9]*", target):
        raise FlightError("Expected a numeric build number.")
    return {"bundle": BUNDLE, "version": VERSION, "build": target, "commit": env["GITHUB_SHA"],
            "gateway": hashlib.sha256(testing_url(env).encode()).hexdigest()}


def verify_receipt(env, path):
    """Recover an existing upload after a metadata-only edit on the testing branch.

    The downloaded receipt remains authoritative. Compare complete Git trees, including
    files outside the checkout's working set, before allowing a different notes revision.
    """
    original = json.loads(Path(path).read_text())
    expected = receipt(env)
    if original == expected:
        return
    sha = original.get("commit") if isinstance(original, dict) else None
    if (env.get("GITHUB_ACTIONS") != "true" or env.get("GITHUB_EVENT_NAME") != "workflow_dispatch"
            or env.get("GITHUB_REF") != "refs/heads/codex/yong-reliability-review"
            or env.get("GITHUB_REPOSITORY") != "wuyong9494-lab/kriswu"
            or env.get("TF_UPLOAD_RESULT") or not isinstance(sha, str)
            or not re.fullmatch("[a-f0-9]{40}", sha) or original != dict(expected, commit=sha)):
        raise FlightError("The uploaded Testing receipt does not match this delivery.")
    def git(*args):
        return subprocess.run(["git", *args], capture_output=True, check=True, timeout=90).stdout
    if git("rev-parse", "HEAD").decode().strip() != env["GITHUB_SHA"]:
        raise FlightError("Unexpected TestFlight delivery revision.")
    git("fetch", "--no-tags", "--no-recurse-submodules", "--depth=1", "origin", sha)
    delta = git("diff", "--no-ext-diff", "--no-renames", "--name-only", "-z", sha, "HEAD", "--")
    changes = set(delta.rstrip(b"\0").split(b"\0"))
    allowed = {b"scripts/wumind_testing_notes.txt", b"scripts/wumind_apple_delivery.py",
               b"scripts/test_wumind_apple_delivery.py"}
    if not changes <= allowed or b"scripts/wumind_testing_notes.txt" not in changes:
        raise FlightError("The current revision is not a TestFlight notes-only correction.")
    print("Verified original Testing source, archive receipt and metadata-only changes.", file=sys.stderr)


def details(asc, build_id):
    row = asc("GET", f"/v1/builds/{build_id}/buildBetaDetail").get("data")
    return row or {}


def inspect(asc, app, target):
    # A higher build number can belong to a lower marketing version. Compare
    # actual group membership without printing any group or tester identifiers.
    if target == "inspect":
        page = asc("GET", f"/v1/builds?filter[app]={app}&filter[preReleaseVersion.platform]=IOS"
                   "&include=preReleaseVersion&sort=-uploadedDate&limit=5")
        builds = page["data"]
        versions = {row["id"]: row["attributes"].get("version") for row in page.get("included", [])
                    if row["type"] == "preReleaseVersions"}
        internal, external = beta_groups(asc, app)
        expected = {g["id"] for g in internal + external}
    else:
        build = find_build(asc, app, target)
        if not build:
            raise FlightError("The original build is not indexed yet.")
        builds = [build]
    for build in builds:
        attr = build["attributes"]
        beta = details(asc, build["id"]).get("attributes", {})
        linked = linked_ids(asc, build["id"])
        report = {"build": attr["version"], "processing": attr["processingState"],
                  "expired": attr.get("expired"), "internal": beta.get("internalBuildState"),
                  "external": beta.get("externalBuildState"), "groups": len(linked),
                  "minOS": attr.get("minOsVersion")}
        if target == "inspect":
            ref = build.get("relationships", {}).get("preReleaseVersion", {}).get("data") or {}
            report.update(version=versions.get(ref.get("id")), exactGroups=linked == expected,
                          allInternal=all(g["id"] in linked for g in internal),
                          allExternal=all(g["id"] in linked for g in external))
        else:
            report["version"] = VERSION  # find_build already verified the iOS version.
        print(json.dumps(report))


def framework_sequence(trace):
    """Report system call names only. Drop addresses, arguments, messages and user symbols."""
    frames = []
    for line in trace.splitlines()[:45]:
        parts = line.split()
        if len(parts) < 3 or not parts[0].isdigit():
            continue
        module = parts[1]
        if module not in ("MapKit","SceneKit","VectorKit","CoreGraphics","Foundation",
                          "CoreFoundation","QuartzCore","Metal","MetalKit","UIKitCore","CoreLocation",
                          "GeoServices","SwiftUI","AttributeGraph","SwiftUICore","libswiftCore.dylib",
                          "CoreText","libdispatch.dylib","CoreImage","ImageIO","ShiftReminder",
                          "libsystem_malloc.dylib","libobjc.A.dylib","ARKit","ModelIO","libc++abi.dylib"):
            continue
        method = re.search(r"[-+]\[((?:MK|SCN|VK|NS|CG|CA|UI|MTL|CL|GEO)[A-Za-z0-9_]{1,65}) "
                           r"([A-Za-z0-9_:]{1,96})\]",line)
        if module == "ShiftReminder":
            offset = re.search(r"\+ ([0-9]{1,9})\s*$",line)
            frames.append("App"+("+"+offset[1] if offset else ""))
        else:
            frames.append(module+("."+method[1]+"."+method[2] if method else ""))
    return frames[:30]


def crash_summary(asc, app, number):
    """Read a bounded set of tester-submitted diagnostics. No raw log leaves the runner."""
    build = find_build(asc, app, number)
    if not build or not re.fullmatch(r"[A-Za-z0-9-]+", build["id"]):
        raise FlightError("No unique iOS testing build for crash summaries.")
    page = asc("GET", f"/v1/apps/{app}/betaFeedbackCrashSubmissions?filter[build]={build['id']}"
               "&fields[betaFeedbackCrashSubmissions]=build&include=build&fields[builds]=version&sort=-createdDate&limit=5")
    entries = page["data"]
    print(f"TestFlight crash feedback for {VERSION} ({number}): {len(entries)} in newest five.")
    for item in entries[:5]:
        if ((item.get("relationships",{}).get("build",{}).get("data") or {}).get("id")
                != build["id"]):
            raise FlightError("Unexpected crash build association.")
        if not re.fullmatch(r"[A-Za-z0-9-]+", item["id"]):
            raise FlightError("Invalid crash submission.")
        path = f"/v1/betaFeedbackCrashSubmissions/{item['id']}/crashLog?fields[betaCrashLogs]=logText"
        try:
            data = asc("GET", path).get("data") or {}
            log = data.get("attributes",{}).get("logText")
        except urllib.error.HTTPError as error:
            if error.code != 404:
                raise
            print("Crash classification: unavailable")
            continue
        if not isinstance(log, str):
            print("Crash classification: no text")
            continue
        # Apple reports have both traditional backtraces and structured IPS forms.
        section = re.search(r"(?m)^Thread \d+ Crashed[^\n]*\n((?:[^\n]+\n?){1,40})", log)
        trace = section[1] if section else ""
        if not trace:
            try:
                payload = json.loads(log.split("\n", 1)[-1] if log.startswith('{"app_name"') else log)
                images = payload.get("usedImages", [])
                thread = next((t for t in payload.get("threads", []) if t.get("triggered")), {})
                trace = " ".join(str(images[f["imageIndex"]].get("name", ""))+" "+str(f.get("symbol", ""))
                                 for f in thread.get("frames", [])[:40])
            except (ValueError, IndexError, KeyError, TypeError, AttributeError):
                trace = ""
        flags = [k for k in ("EXC_BAD_ACCESS","SIGABRT","SIGTRAP","EXC_RESOURCE","EXC_BREAKPOINT",
                              "NSInvalidArgumentException","NSRangeException","NSInternalInconsistencyException",
                              "0x8badf00d","JetsamEvent","stack overflow","KERN_PROTECTION_FAILURE") if k in log]
        stack = [k for k in ("DutyGlobe","DutyOrbit","DutyWorld","MapKit","SceneKit","Metal","VectorKit",
                              "SwiftUI","AttributeGraph","libswiftCore","dispatch_assert_queue","malloc",
                              "Array","Dictionary","objc_exception_throw") if k in trace]
        print("Crash classification: " + (", ".join(flags) or "unknown")
              + " | triggered frames: " + (", ".join(stack) or "unsymbolicated"))
        last = re.search(r"(?im)^Last Exception Backtrace:[^\n]*\n((?:[^\n]+\n?){1,45})", log)
        primary = re.search(r"(?im)^Thread 0(?: Crashed)?:[^\n]*\n((?:[^\n]+\n?){1,45})", log)
        for scope, frames in [("Exception",last[1] if last else ""),("Triggered",trace),
                              ("Main",primary[1] if primary else "")]:
            sequence = framework_sequence(frames)
            if sequence:
                print(f"{scope} frameworks: " + " > ".join(sequence[:12]))
                if len(sequence)>12:
                    print(f"{scope} callers: " + " > ".join(sequence[12:24]))
        categories = [k for k in ("SCNGeometry","SCNScene","SCNView","MKMapView","MKOverlay",
                      "MKAnnotation","Metal","MapKit","SceneKit","VectorKit","ImageIO","MetalKit",
                      "setRegion","setCamera","_assertionFailure","CoreGraphics","AGXMetal","uncaught exception",
                      "NSException","NSAssert","Last Exception Backtrace","lastExceptionBacktrace") if k in log]
        print("Diagnostic components (all threads): "+", ".join(categories))


def development_inventory(asc):
    """Only aggregate development signing metadata, never material or identifiers."""
    from datetime import datetime, timezone

    page = asc("GET", "/v1/certificates?filter[certificateType]=DEVELOPMENT,IOS_DEVELOPMENT"
               "&fields[certificates]=certificateType,expirationDate&limit=200")
    active = []
    for item in page["data"]:
        attr = item["attributes"]
        if attr["certificateType"] not in {"DEVELOPMENT", "IOS_DEVELOPMENT"}:
            raise FlightError("Unexpected signing metadata.")
        expires = datetime.fromisoformat(attr["expirationDate"].replace("Z", "+00:00"))
        if expires > datetime.now(timezone.utc):
            active.append(expires)
    if page.get("links", {}).get("next"):
        raise FlightError("Incomplete signing metadata.")
    earliest = min(active).astimezone(timezone.utc).date().isoformat() if active else "none"
    print(f"Unexpired development certificates: {len(active)}. Earliest UTC expiry: {earliest}.")
    # Expiry times can be compared to build windows but are not proof
    # of which device owns a certificate. This operation is GET only.
    recent = sorted(active, reverse=True)[:5]
    if recent:
        stamps = [date.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") for date in recent]
        print("Latest development expiries UTC: " + ", ".join(stamps))


def wait_for_build(asc, app, target, sleep):
    for _ in range(60):
        build = find_build(asc, app, target)
        if build:
            attr = build["attributes"]
            if attr["processingState"] in ("FAILED", "INVALID"):
                raise FlightError("Apple rejected this binary.")
            if attr["processingState"] == "VALID" and attr.get("expired") is False:
                beta = details(asc, build["id"])
                states = [beta.get("attributes", {}).get(s) for s in ("internalBuildState", "externalBuildState")]
                if any(s in ("PROCESSING_EXCEPTION", "EXPIRED", "NOT_APPLICABLE", "BETA_REJECTED") for s in states):
                    raise FlightError("Build cannot be distributed. Inspect TestFlight.")
                if all(s in READY for s in states):
                    return build["id"], beta
        sleep(20)
    raise FlightError("Processing or compliance is pending. Query this build again without uploading.")


ACTIVE = {"IN_BETA_TESTING", "WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW", "BETA_APPROVED"}
READY = ACTIVE | {"READY_FOR_BETA_TESTING", "READY_FOR_BETA_SUBMISSION"}


def set_notes(asc, build_id, notes):
    items = asc("GET", f"/v1/builds/{build_id}/betaBuildLocalizations?limit=200")["data"]
    zh = next((x for x in items if x["attributes"].get("locale") == "zh-Hans"), None)
    data = {"type": "betaBuildLocalizations", "attributes": {"whatsNew": notes}}
    if zh:
        if zh["attributes"].get("whatsNew") != notes:
            data["id"] = zh["id"]
            asc("PATCH", f"/v1/betaBuildLocalizations/{zh['id']}", {"data": data})
    else:
        data["attributes"]["locale"] = "zh-Hans"
        data["relationships"] = {"build": {"data": {"type": "builds", "id": build_id}}}
        asc("POST", "/v1/betaBuildLocalizations", {"data": data})


def link_groups(asc, build_id, groups, sleep):
    linked = linked_ids(asc, build_id)
    for group in groups:
        gid = group["id"]
        if gid in linked or group["attributes"].get("hasAccessToAllBuilds"):
            continue
        try:
            asc("POST", f"/v1/betaGroups/{gid}/relationships/builds",
                {"data": [{"type": "builds", "id": build_id}]})
        except urllib.error.HTTPError as err:
            if err.code != 409:
                raise
    expected = {g["id"] for g in groups}
    for _ in range(6):
        if expected <= linked_ids(asc, build_id):
            return
        sleep(10)
    raise FlightError("Could not confirm this build for every group. External review was not requested.")


def submit_if_ready(asc, build_id):
    state = details(asc, build_id)["attributes"]["externalBuildState"]
    if state != "READY_FOR_BETA_SUBMISSION":
        return
    try:
        existing = asc("GET", f"/v1/builds/{build_id}/betaAppReviewSubmission").get("data")
    except urllib.error.HTTPError as err:
        if err.code != 404:
            raise
        existing = None
    if existing:
        return
    # A timeout here is ambiguous. Only a later read may establish the outcome.
    asc("POST", "/v1/betaAppReviewSubmissions",
        {"data": {"type": "betaAppReviewSubmissions",
                  "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})


def distribute(asc, app, target, notes, sleep=time.sleep):
    internal, external = beta_groups(asc, app)
    build_id, beta = wait_for_build(asc, app, target, sleep)
    set_notes(asc, build_id, notes)
    if beta["attributes"].get("autoNotifyEnabled") is False:
        asc("PATCH", f"/v1/buildBetaDetails/{beta['id']}",
            {"data": {"type": "buildBetaDetails", "id": beta["id"], "attributes": {"autoNotifyEnabled": True}}})
    link_groups(asc, build_id, internal + external, sleep)
    for _ in range(6):
        state = details(asc, build_id)["attributes"]["externalBuildState"]
        if state in ACTIVE or state == "READY_FOR_BETA_SUBMISSION":
            break
        sleep(10)
    submit_if_ready(asc, build_id)
    for _ in range(8):
        final = asc("GET", f"/v1/builds/{build_id}")["data"]
        attr = final["attributes"]
        if (final["id"] != build_id or attr.get("version") != target
                or attr.get("processingState") != "VALID" or attr.get("expired") is not False):
            raise FlightError("Build identity or processing state changed.")
        current = details(asc, build_id)["attributes"]
        if current.get("externalBuildState") in ACTIVE and current.get("internalBuildState") == "IN_BETA_TESTING":
            result = delivery_status(asc, build_id, internal, external, attr, current)
            return f"ShiftReminder {VERSION} ({target}) — {result}. Groups {len(internal)} internal, {len(external)} external."
        sleep(15)
    raise FlightError("Availability unconfirmed. Inspect the original build without uploading again.")


def has_test_push(asc):
    """Look for a pre-existing push capability, never enable one or modify a profile."""
    try:
        found = asc("GET", "/v1/bundleIds?filter[identifier]=" + BUNDLE + "&limit=2")
        items = found["data"]
        if len(items) != 1 or found.get("links", {}).get("next"):
            return False
        bundle = items[0]
        if (bundle["type"] != "bundleIds" or bundle["attributes"]["identifier"] != BUNDLE
                or bundle["attributes"]["platform"] not in ("IOS", "UNIVERSAL")
                or not re.fullmatch(r"[A-Za-z0-9-]{1,64}", bundle["id"])):
            return False
        result = asc("GET", "/v1/bundleIds/" + bundle["id"] + "/bundleIdCapabilities?limit=200")
        return any(item["type"] == "bundleIdCapabilities"
                   and item["attributes"]["capabilityType"] == "PUSH_NOTIFICATIONS"
                   and item["attributes"].get("enabled", True) is True for item in result["data"])
    except (KeyError, ValueError, TypeError, AttributeError, OSError, FlightError):
        return False


def main(action, env, asc=request_apple):
    if action == "next":
        number = next_build(asc, get_app(asc))
        if (env.get("GITHUB_ACTIONS") == "true" and env.get("GITHUB_ENV")
                and env.get("GITHUB_REF") == "refs/heads/codex/yong-reliability-review"):
            available = has_test_push(asc)
            with open(env["GITHUB_ENV"], "a", encoding="utf-8") as out:
                print("DUTY_TEST_APNS_ENABLED=" + ("1" if available else "0"), file=out)
            print("APNs capability " + ("verified for TestFlight." if available
                  else "unconfirmed. Offline testing only."), file=sys.stderr)
        print(number)
        return
    target = env["TARGET_BUILD"]
    if action == "inspect":
        if re.fullmatch(r"crash-summary-[1-9][0-9]{0,8}", target):
            crash_summary(asc, get_app(asc), target.rsplit("-", 1)[1])
            return
        if target == "development-summary":
            inspect(asc, get_app(asc), "inspect")
            development_inventory(asc)
            return
        inspect(asc, get_app(asc), target)
        return
    if action == "unconfirmed":
        app = get_app(asc)
        for _ in range(12):
            if find_build(asc, app, target):
                inspect(asc, app, target)
                raise FlightError("Apple has this number. Verify its origin before distribution.")
            time.sleep(15)
        raise FlightError("Upload unconfirmed. Check the original build before any new upload.")
    if action != "distribute":
        raise FlightError("Unknown operation.")
    proof = Path(env["RUNNER_TEMP"]) / "testing-receipt" / "testing-receipt.json"
    verify_receipt(env, proof)
    notes = Path("scripts/wumind_testing_notes.txt").read_text().strip()
    if not notes or len(notes) > 4000:
        raise FlightError("Check beta release notes.")
    result = distribute(asc, get_app(asc), target, notes)
    print(result)
    with open(env["GITHUB_STEP_SUMMARY"], "a") as report:
        print(result, file=report)


if __name__ == "__main__":
    try:
        main(sys.argv[1], os.environ)
    except FlightError as exc:
        sys.exit(str(exc))
    except urllib.error.HTTPError as exc:
        sys.exit(f"Apple request failed (HTTP {exc.code}). Inspect the original build.")
    except Exception:
        sys.exit("Cannot verify Apple or archive data. Check signing setup and inspect the original build.")
