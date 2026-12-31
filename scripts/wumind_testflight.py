"""Guard the WuMind test archive and verify the exact iOS build before beta changes."""
import json
import math
import os
from pathlib import Path
import plistlib
import re
import sys
import urllib.error
import urllib.request

from validate_wumind_gateway_build import RELEASE_HOST, address

BUNDLE = "com.kriswu.shiftreminder"
VERSION = "2.0"
DUTY_URL = "https://cgtelemetrymobile.jl1.cn/duty/"
WECHAT_URL = "https://causal-kiwi-d1gnar819bb5e9a9b-1302433079.ap-shanghai.app.tcloudbase.com/collect"
TEST_ORIGIN = "https://wumind-bulling-gateway-test.wuyong9494.workers.dev"
ENROLLED_POLICY = "enrolled-v1"
GATEWAY_ADMIN_POLICY = "gateway-admin-v1"


class FlightError(Exception):
    pass


def testing_url(env):
    raw = env.get("WUMIND_TEST_GATEWAY_URL", "")
    try:
        parsed = address(raw)
        release = address(env.get("WUMIND_PRODUCTION_GATEWAY_URL", ""))
    except ValueError:
        raise FlightError("Invalid public gateway configuration.") from None
    if (not parsed or parsed[0] == RELEASE_HOST or (release and parsed[0] == release[0])
            or not re.fullmatch(r"[a-z][a-z0-9-]+", parsed[0].rsplit(".", 1)[-1])
            or parsed[0].endswith((".internal", ".local", ".lan"))):
        raise FlightError("A verified, separate WUMIND_TEST_GATEWAY_URL is required.")
    if not re.fullmatch(r"https://[A-Za-z0-9.-]+(?::\d+)?(?:/[A-Za-z0-9_.~-]+)*/?", raw):
        raise FlightError("Only a public HTTPS origin and optional base path are accepted.")
    return raw.rstrip("/")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        raise FlightError("The configured test API must not redirect.")


def read_json(url):
    try:
        request = urllib.request.Request(url, headers={
            "Accept": "application/json", "User-Agent": "WuMind-Testing-Preflight/1.0",
        })
        with urllib.request.build_opener(NoRedirect).open(request, timeout=15) as reply:
            if reply.getcode() != 200 or reply.headers.get_content_type() != "application/json":
                raise FlightError("The test API did not return JSON.")
            result = json.loads(reply.read(2_000_001))
        if not isinstance(result, dict):
            raise FlightError("Invalid gateway response.")
        return result
    except urllib.error.HTTPError as error:
        endpoint = ("health" if url.endswith("/v1/health") else
                    "hours organizer policy" if url.endswith("/v1/hours/ready") else "public config")
        raise FlightError(f"Failed to read the test {endpoint} endpoint (HTTP {error.code}).") from None
    except (OSError, ValueError):
        raise FlightError("Failed to read the test API. Verify deployment and public routes.") from None


def validate_health(health):
    if (health.get("service") != "wumind-billing-gateway" or health.get("ok") is not True
            or health.get("appleProductionIAPEnabled") is not False
            or type(health.get("projectBudgetVersion")) is not int or health["projectBudgetVersion"] != 1):
        raise FlightError("Test worker is missing project budgets or has unsafe payment settings.")


def validate_config(config):
    if config.get("searchConfigured") is not True or config.get("appleIAPProductionEnabled") is not False:
        raise FlightError("Verify built-in search and test payment configuration on the test worker.")


def validate_model_catalog(config):
    """Ensure the isolated release offers distinct routes without making paid probes."""
    rows = config.get("callableModels")
    if not isinstance(rows, list):
        raise FlightError("Testing model directory is missing.")
    seen = set()
    counts = {"chat": 0, "text_to_image": 0, "video": 0, "realtime_voice": 0}
    def positive(value):
        return type(value) in (int, float) and math.isfinite(value) and value > 0
    for row in rows:
        if not isinstance(row, dict):
            raise FlightError("Testing model directory entry is invalid.")
        name = row.get("id")
        caps = row.get("capabilities")
        if (not isinstance(name, str) or not name.strip() or name in seen
                or not isinstance(caps, list) or row.get("enabled") is not True
                or row.get("deprecated") is True or row.get("pricingStatus") != "priced"
                or row.get("probeStatus") not in ("verified", "unverified")):
            raise FlightError("Testing model directory contains ambiguous or unavailable routes.")
        seen.add(name)
        valid_price = (positive(row.get("inputPricePerMillion")) or positive(row.get("outputPricePerMillion"))
                       if row.get("pricingMode") == "token" else positive(row.get("unitPriceYuan")))
        if not valid_price or ("chat" in caps and row.get("pricingMode") != "token"):
            raise FlightError("Testing model directory contains an invalid price.")
        for capability in counts:
            counts[capability] += int(capability in caps)
    if counts["chat"] < 2 or not all(counts.values()):
        raise FlightError("Testing catalog incomplete. Check upstream listing before archiving.")
    return counts


def check_gateway(env, fetch=read_json):
    base = testing_url(env)
    validate_health(fetch(base + "/v1/health"))
    config = fetch(base + "/v1/public/config")
    validate_config(config)
    if env.get("REQUIRE_MODEL_CATALOG") == "true":
        print("Testing catalog by capability", validate_model_catalog(config))


def check_anonymous_access():
    # No user tokens, credentials or automatic redirects, even on error.
    url = TEST_ORIGIN + "/v1/hours/access"
    request = urllib.request.Request(url, data=b"{}", method="POST", headers={
        "Content-Type": "application/json", "Accept": "application/json",
        "User-Agent": "WuMind-Testing-Preflight/1.0",
    })
    try:
        with urllib.request.build_opener(NoRedirect).open(request, timeout=15):
            raise FlightError("Anonymous hours access was not rejected.")
    except urllib.error.HTTPError as error:
        error.close()
        if error.code != 401 or error.geturl() != url:
            raise FlightError("Unconfirmed anonymous hours rejection.") from None
    except (OSError, ValueError):
        raise FlightError("Cannot verify anonymous hours rejection.") from None


def verify_organizer_policy(fetch=read_json, expected=None, *, require_duty=False):
    result = fetch(TEST_ORIGIN + "/v1/hours/ready")
    mode = result.get("organizerPolicy")
    if require_duty and (result.get("dutyAdmin") is not True or mode != ENROLLED_POLICY):
        raise FlightError("Testing hours administrator sign-in is not ready.")
    if mode not in (ENROLLED_POLICY, GATEWAY_ADMIN_POLICY) or (expected is not None and expected != mode):
        raise FlightError("The test Worker has no matching active hours organizer policy.")
    if mode == GATEWAY_ADMIN_POLICY:
        check_anonymous_access()


def verify_test_worker(env, fetch=read_json, expected=None):
    # Only contact the Worker previously identified as a test deployment. Do not guess a domain.
    base = testing_url(env)
    if base != TEST_ORIGIN:
        raise FlightError("The configured Worker needs independent confirmation before a network check.")
    check_gateway(env, fetch)
    verify_organizer_policy(fetch, expected, require_duty=env.get("REQUIRE_DUTY_ADMIN") == "true")


def check_archive(env, path):
    base = testing_url(env)
    build = env.get("TARGET_BUILD", "")
    if not re.fullmatch("[1-9][0-9]*", build):
        raise FlightError("Invalid target build.")
    with Path(path).open("rb") as f:
        info = plistlib.load(f)
    if (info.get("CFBundleIdentifier") != BUNDLE or info.get("CFBundleShortVersionString") != VERSION
            or info.get("DefaultSiteURL") != DUTY_URL
            or (base == TEST_ORIGIN and info.get("DutyHoursWeChatURL") != WECHAT_URL)
            or info.get("CFBundleVersion") != build or info.get("WuMindGatewayURL") not in (base, base + "/")
            or (env.get("GITHUB_SHA") and info.get("ArenaCommitSHA") != env["GITHUB_SHA"])):
        raise FlightError("Signed archive identity, duty site or test gateway differs from the requested build.")


def find_build(asc, app_id, target):
    if not re.fullmatch("[1-9][0-9]*", target):
        raise FlightError("Invalid target build.")
    page = asc("GET", f"/v1/builds?filter[app]={app_id}&filter[version]={target}&include=preReleaseVersion&limit=200")
    if page.get("links", {}).get("next"):
        raise FlightError("Ambiguous Apple build query.")
    versions = {entry["id"]: entry["attributes"] for entry in page.get("included", [])
                if entry.get("type") == "preReleaseVersions"}
    matches = []
    for build in page["data"]:
        attrs = build["attributes"]
        if attrs.get("version") != target:
            continue
        link = build.get("relationships", {}).get("preReleaseVersion", {}).get("data") or {}
        version = versions.get(link.get("id"))
        if not version and attrs.get("processingState") == "PROCESSING":
            return None
        if not version:
            raise FlightError("Missing Apple platform or version evidence.")
        if version.get("platform") != "IOS" or version.get("version") != VERSION:
            continue
        if attrs.get("expired") is True:
            raise FlightError("The selected build has expired.")
        matches.append(build)
    if len(matches) > 1:
        raise FlightError("Ambiguous iOS release. No distribution changes made.")
    return matches[0] if matches else None


def beta_groups(asc, app_id):
    response = asc("GET", f"/v1/apps/{app_id}/betaGroups?limit=200")
    groups = response["data"]
    if response.get("links", {}).get("next") or len({g["id"] for g in groups}) != len(groups):
        raise FlightError("Incomplete or duplicate beta group information.")
    internal = [g for g in groups if g["attributes"].get("isInternalGroup") is True]
    external = [g for g in groups if g["attributes"].get("isInternalGroup") is False]
    if not internal or not external or len(groups) != len(internal) + len(external):
        raise FlightError("Both internal and external TestFlight groups must be identifiable.")
    return internal, external


def linked_ids(asc, build_id):
    response = asc("GET", f"/v1/betaGroups?filter[builds]={build_id}&limit=200")
    if response.get("links", {}).get("next"):
        raise FlightError("Incomplete group membership evidence.")
    return {g["id"] for g in response["data"]}


def delivery_status(asc, build_id, internal, external, attrs, details):
    if attrs.get("processingState") != "VALID" or attrs.get("expired") is not False:
        raise FlightError("Apple has not confirmed a valid, unexpired build.")
    if not internal or not external:
        raise FlightError("Cannot verify both tester groups.")
    if details.get("internalBuildState") != "IN_BETA_TESTING":
        raise FlightError("Internal testing is not active yet.")
    if not {g["id"] for g in internal + external} <= linked_ids(asc, build_id):
        raise FlightError("Apple has not confirmed the exact build for each group.")
    state = details.get("externalBuildState")
    if state == "IN_BETA_TESTING":
        return "Internal and external testing active"
    if state in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW"):
        return "Internal testing active. External review pending"
    if state == "BETA_APPROVED":
        return "Internal testing active. External review approved, availability unconfirmed"
    raise FlightError("External testing or review not confirmed.")


if __name__ == "__main__":
    try:
        if sys.argv[1:] == ["verify-test-worker"]:
            verify_test_worker(os.environ)
        elif sys.argv[1:] == ["preflight"]:
            check_gateway(os.environ)
        elif len(sys.argv) == 3 and sys.argv[1] == "archive":
            check_archive(os.environ, sys.argv[2])
        else:
            raise FlightError("Use preflight or archive <Info.plist>.")
    except FlightError as exc:
        sys.exit(str(exc))
