"""Plan or deploy one reviewed Testing module, never an arbitrary Worker or script."""
from dataclasses import replace
import base64
import subprocess
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import sys
import time
from uuid import UUID

from wumind_cloudflare_check import (SEARCH, TEST, active_version, check_request, identifier,
                                     isolated_target, require, status_message)
from wumind_testflight import (ENROLLED_POLICY, GATEWAY_ADMIN_POLICY, FlightError, TEST_ORIGIN,
                               verify_test_worker, verify_organizer_policy, read_json,
                               validate_health, validate_config)

BUNDLE = Path(__file__).resolve().parents[1] / "Services/WuMindGateway/Testing-5dd01aa.txt"
DIGEST = "ccaeeebbac5a0b2050142748e8f9402b93c9e3a1f1697332fbf4e002a6d74bc8"
API = "https://api.cloudflare.com/client/v4"
TAG = "WuMind Testing " + DIGEST[:16]
SIGNER = "DUTY_HOURS_SIGNING_KEY_V1"
SIGNER_BINDING = (SIGNER, "secret_text")
SELECTOR = "DUTY_HOURS_AUTH_MODE"
SELECTOR_BINDING = (SELECTOR, "plain_text")
# Exact prior/candidate/module tuple confirmed by read-only run 52494524358.
# Any new upload or intervening deployment invalidates this recovery.
REVIEWED_SELECTOR_STAGE = "86e5ac44d5409042008b2aea7ff4f9b68f33681efd5df2384e7c2d50089b0524"


def organizer_policy(target, allow_new_selector=False):
    names = dict(target.bindings)
    require(len(names) == len(target.bindings), "Duplicate test Worker bindings.")
    if SELECTOR in names:
        require(names[SELECTOR] == "plain_text", "Unexpected hours policy binding type.")
    if "DUTY_HOURS_EXTRA_ORGANIZER" in names:
        require(names["DUTY_HOURS_EXTRA_ORGANIZER"] == "secret_text" and "DUTY_HOURS_ADMIN_IDS" in names,
                "Additional organizer requires a secret and a primary roster.")
    if "DUTY_HOURS_ADMIN_IDS" in names:
        require(names["DUTY_HOURS_ADMIN_IDS"] == "secret_text",
                "Hours organizers must be configured as a Secret.")
        return ENROLLED_POLICY
    require(names.get("ADMIN_SECRET") == "secret_text" and (SELECTOR in names or allow_new_selector),
            "No verified hours organizers or authorized gateway administrator policy.")
    return GATEWAY_ADMIN_POLICY


def module_bytes():
    data = BUNDLE.read_bytes()
    require(sha256(data).hexdigest() == DIGEST, "Testing module checksum mismatch.")
    return data


def script_path(account):
    require(re.fullmatch("[0-9a-f]{32}", account), "Invalid Cloudflare account ID.")
    return f"/accounts/{account}/workers/scripts/{TEST}"


def write_guard(request, account):
    # Neither arbitrary destinations nor redirects are permissible with the write token.
    base = API + script_path(account)
    require(request.method == "POST" and str(request.url) in {
        base + "/versions?bindings_inherit=strict", base + "/deployments"
    }, "Refusing a write outside the test version and deployment endpoints.")


def version_id(value):
    try:
        if str(UUID(str(value))) == value:
            return value
    except ValueError:
        pass
    raise FlightError("Invalid test version identifier.")


def version_info(reader, target, expected, *, staged_after=None):
    require(target.origin == TEST_ORIGIN, "Unverified test origin.")
    version = version_id(expected)
    versions = reader.workers.scripts.versions.list(TEST, account_id=target.account).result.items
    if staged_after:
        require(len(versions) >= 2 and versions[0].id == staged_after and versions[1].id == version,
                "Unexpected draft sequence on the test Worker.")
    else:
        require(versions and versions[0].id == version, "Unpublished or concurrent test Worker changes detected.")
    # The typed version-details model cannot decode all D1 binding shapes.
    data = reader.get(script_path(target.account) + "/versions/" + version,
                      cast_to=dict[str, object])["result"]
    require(data.get("id") == version and type(data.get("number")) is int,
            "Incomplete test version metadata.")
    resources = data["resources"]
    bindings = resources.get("bindings") or []
    require(len(bindings) == len(target.bindings) == len({b["name"] for b in bindings})
            and frozenset((b["name"], b["type"]) for b in bindings) == target.bindings,
            "Test version binding mismatch.")
    for binding in bindings:
        if binding["name"] == SELECTOR:
            # Cloudflare may return only binding names/types. Always enforce the
            # actual effective policy via the public readiness check as well.
            require(binding["type"] == "plain_text" and
                    ("text" not in binding or binding["text"] == GATEWAY_ADMIN_POLICY),
                    "Unknown hours policy selector.")
    db = [b for b in bindings if b["type"] == "d1"]
    require(len(db) == 1 and db[0]["name"] == "DB"
            and identifier(db[0].get("id") or db[0].get("database_id")) == target.database,
            "Test version database mismatch.")
    runtime = resources.get("script_runtime") or {}
    require(not runtime.get("migration_tag"), "Unexpected migration on test Worker.")
    return data["number"], runtime, (data.get("annotations") or {}).get("workers/message") == TAG


def staged_selector(reader, target):
    """Allow read-only identification of our single interrupted selector introduction."""
    versions = reader.workers.scripts.versions.list(TEST, account_id=target.account).result.items
    require(versions, "No testing versions.")
    candidate = version_id(versions[0].id)
    if candidate == target.version:
        return None
    require(target.origin == TEST_ORIGIN and len(versions) >= 2 and versions[1].id == target.version,
            "Unrelated unpublished test versions.")
    prior = replace(target, bindings=target.bindings - {SELECTOR_BINDING})
    require(organizer_policy(prior, True) == GATEWAY_ADMIN_POLICY, "Unrelated testing policy.")
    after = replace(prior, version=candidate, bindings=prior.bindings | {SELECTOR_BINDING})
    previous = version_info(reader, prior, target.version, staged_after=candidate)
    number, _, tagged = version_info(reader, after, candidate)
    require(number == previous[0] + 1 and tagged, "Unrecognized staged test revision.")
    fingerprint = sha256((target.version + "/" + candidate + "/" + DIGEST).encode()).hexdigest()
    return prior, previous, candidate, fingerprint


def new_issuer():
    """Generate only inside the ephemeral runner. Never read a provisioned key."""
    def openssl(*args, source=b""):
        return subprocess.run(["openssl", *args], input=source, check=True, capture_output=True, timeout=15).stdout
    pem = openssl("genpkey", "-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:prime256v1")
    secret = openssl("pkcs8", "-topk8", "-nocrypt", "-outform", "DER", source=pem)
    public = openssl("pkey", "-pubout", "-outform", "DER", source=pem)
    return base64.b64encode(secret).decode(), base64.b64encode(public).decode()


EXTRA = "DUTY_HOURS_EXTRA_ORGANIZER"

def verify_enrollment(reader, target, organizer):
    require(target.origin == TEST_ORIGIN and organizer_policy(target) == ENROLLED_POLICY
            and SIGNER_BINDING in target.bindings and EXTRA not in dict(target.bindings)
            and re.fullmatch(r"WM-[0-9]{6}", organizer), "Testing prerequisite missing.")
    data = reader.get(script_path(target.account) + "/versions/" + version_id(target.version),
                      cast_to=dict[str, object])["result"]
    require(data["id"] == target.version and
            data.get("annotations", {}).get("workers/message") == "WuMind Testing 4ef1f5fe96af6d7f",
            "Wrong prior Testing revision.")
    require(readiness(target.origin, expected=ENROLLED_POLICY), "Testing prerequisite missing.")
    # Exactly one read-only, parameterized aggregate on the verified test DB.
    # No account fields, wallet details, tokens, or submissions are returned.
    import httpx
    database = identifier(target.database)
    path = f"{API}/accounts/{target.account}/d1/database/{database}/query"
    sql = ("SELECT COUNT(*) AS eligible FROM users WHERE id = ? "
           "AND registered_role IN ('user','rosterMember','admin') "
           "AND NOT EXISTS (SELECT 1 FROM app_users WHERE wumind_user_id = ? AND role='externalUser')")
    response = httpx.post(path, timeout=15, trust_env=False, follow_redirects=False,
                          headers={"Authorization": "Bearer " + os.environ["CLOUDFLARE_API_TOKEN"]},
                          json={"sql":sql, "params":[organizer,organizer]})
    require(response.status_code not in (401,403), "Account check restricted by provider.")
    require(response.status_code == 200, "Read-only account verification failed.")
    envelope = response.json()
    require(envelope.get("success") is True and len(envelope["result"]) == 1, "unexpected test account result.")
    summary = envelope["result"][0]
    require(summary.get("success") is True and summary["results"] == [{"eligible":1}]
            and not summary["meta"].get("changes") and not summary["meta"].get("rows_written"),
            "No eligible current account.")
    print("Eligible test account verified.", flush=True)


def stage(writer, target, runtime, module, *, add_selector=False, issuer=None, organizer=None):
    metadata = {
        "main_module": "worker.js",
        "annotations": {"workers/message": TAG},
        "bindings": [{"type": "inherit", "name": name} for name, _ in sorted(target.bindings)],
        "compatibility_date": runtime.get("compatibility_date") or "2026-01-01",
        "compatibility_flags": runtime.get("compatibility_flags") or [],
    }
    if add_selector:
        require(SELECTOR_BINDING not in target.bindings and
                organizer_policy(target, allow_new_selector=True) == GATEWAY_ADMIN_POLICY,
                "Unexpected organizer selector addition.")
        metadata["bindings"].append({"name": SELECTOR, "type": "plain_text", "text": GATEWAY_ADMIN_POLICY})
    if issuer:
        require(not add_selector and organizer_policy(target) == ENROLLED_POLICY and SIGNER not in dict(target.bindings),
                "Refusing to replace an existing Testing issuer.")
        metadata["bindings"].append({"type": "secret_text", "name": SIGNER, "text": issuer})
    if organizer is not None:
        require(not add_selector and not issuer and organizer_policy(target) == ENROLLED_POLICY
                and target.origin == TEST_ORIGIN and SIGNER_BINDING in target.bindings
                and EXTRA not in dict(target.bindings) and re.fullmatch(r"WM-[0-9]{6}", organizer),
                "Refusing to overwrite an existing organizer or change policy.")
        metadata["bindings"].append({"name": EXTRA, "type":"secret_text", "text":organizer})
    if runtime.get("limits"):
        metadata["limits"] = runtime["limits"]
    result = writer.post(script_path(target.account) + "/versions", cast_to=dict[str, object],
                         files={"metadata": (None, json.dumps(metadata), "application/json"),
                                "worker.js": ("worker.js", module, "application/javascript+module")},
                         options={"headers": {"Content-Type": "multipart/form-data"},
                                  "params": {"bindings_inherit": "strict"}})
    return version_id(result["result"]["id"])


def activate(writer, target, version):
    writer.workers.scripts.deployments.create(TEST, account_id=target.account, strategy="percentage",
                                              versions=[{"version_id": version_id(version), "percentage": 100}])


def readiness(origin, fetch=read_json, expected=None):
    require(origin == TEST_ORIGIN, "Unverified test origin.")
    try:
        verify_test_worker({"WUMIND_TEST_GATEWAY_URL": origin}, fetch, expected)
    except FlightError as exc:
        print("Testing preflight:", str(exc))
        return False
    return True


def update(reader, writer, env, target, previous, module, fetch=read_json, sleep=time.sleep,
           *, allow_new_selector=False, reviewed_stage=None, provision=False, organizer=None):
    policy = organizer_policy(target, allow_new_selector)
    add_selector = policy == GATEWAY_ADMIN_POLICY and SELECTOR_BINDING not in target.bindings
    number, runtime, already = previous
    issuer = public = None
    if provision:
        require(policy == ENROLLED_POLICY and not reviewed_stage and target.origin == TEST_ORIGIN,
                "A registered Testing organizer is required.")
        if SIGNER not in dict(target.bindings):
            issuer, public = new_issuer()
        else:
            require(SIGNER_BINDING in target.bindings, "Unexpected Testing issuer binding.")
            public = fetch(TEST_ORIGIN + "/v1/hours/wx-issuer").get("publicKey")
            require(isinstance(public, str) and len(public) == 124, "Existing Testing issuer unavailable.")
    if organizer is not None:
        require(provision and not already and not reviewed_stage and not issuer, "Testing prerequisite missing.")
        verify_enrollment(reader, target, organizer)
        require(isolated_target(reader, env) == target and version_info(reader,target,target.version) == previous,
                "Testing revision changed before enrollment.")
    if already and not add_selector and not issuer:
        print("Testing Worker already has the reviewed revision. Skipping upload.")
        return readiness(target.origin, fetch, policy)
    require(sha256(module).hexdigest() == DIGEST and target.origin == TEST_ORIGIN, "Unverified update.")
    if reviewed_stage:
        require(add_selector, "Invalid staged policy change.")
        staged = staged_selector(reader, isolated_target(reader, env))
        require(staged and staged[0] == target and staged[1] == previous and staged[3] == reviewed_stage,
                "Staged test revision changed before recovery.")
        candidate = staged[2]
        print("Reusing the verified staged Testing version without a new upload.")
    else:
        candidate = stage(writer, target, runtime, module, add_selector=add_selector, issuer=issuer, organizer=organizer)
    require(candidate != target.version, "Unexpected duplicate test version.")
    bindings = target.bindings | {SELECTOR_BINDING} if add_selector else target.bindings
    if issuer:
        bindings = bindings | {SIGNER_BINDING}
    if organizer is not None:
        bindings = bindings | {(EXTRA, "secret_text")}
    expected = replace(target, version=candidate, bindings=bindings)
    new_number, _, _ = version_info(reader, expected, candidate)
    # Cloudflare settings may reflect the newest uploaded version while the
    # deployment endpoint still reports the old version at 100% traffic.
    # Only the explicit selector or first signing binding may be added.
    current = isolated_target(reader, env)
    require(new_number == number + 1 and current in (target, replace(target, bindings=bindings)),
            "Testing deployment changed while staging. No traffic switched.")
    require(version_info(reader, expected, candidate)[0] == new_number, "Staged version changed.")
    print("Testing candidate verified. Changing only the test Worker deployment.", flush=True)
    # Never retry an ambiguous POST. Confirm the active version before a probe or rollback.
    try:
        activate(writer, target, candidate)
    except Exception:
        if active_version(reader, target.account, TEST) != candidate:
            raise FlightError("Deployment receipt uncertain. Check active version before retrying.") from None
    search_bound = any(name in SEARCH for name, _ in target.bindings)
    try:
        require(isolated_target(reader, env) == expected, "Unexpected test resources after activation.")
        for wait in (1, 3, 6):
            sleep(wait)
            try:
                validate_health(fetch(target.origin + "/v1/health"))
                config = fetch(target.origin + "/v1/public/config")
                verify_organizer_policy(fetch, policy)
                if provision:
                    require(fetch(TEST_ORIGIN + "/v1/hours/wx-issuer").get("publicKey") == public,
                            "Testing issuer verification failed.")
                if (not search_bound and config.get("searchConfigured") is False
                        and config.get("appleIAPProductionEnabled") is False):
                    print("Testing code active. Search Secret required. Distribution blocked.")
                    return False
                validate_config(config)
                if organizer is not None:
                    require(version_info(reader, expected, candidate)[2], "Additional revision not active.")
                    print("Extra organizer binding verified.")
                print("Testing deployment and gateway checks passed.")
                return True
            except FlightError:
                continue
    except Exception:
        print("Testing activation could not be confirmed.")
    require(active_version(reader, target.account, TEST) == candidate,
            "Test deployment changed externally. No rollback attempted.")
    activate(writer, target, target.version)
    require(active_version(reader, target.account, TEST) == target.version,
            "Rollback not confirmed. Check test deployments.")
    raise FlightError("Testing failed health checks. Prior Worker version restored.")


def main():
    import httpx
    from cloudflare import Cloudflare, APIStatusError

    def client(hook, **kwargs):
        return Cloudflare(base_url=API, max_retries=0,
                          http_client=httpx.Client(timeout=20, follow_redirects=False, trust_env=False,
                                                   event_hooks={"request": [hook]}), **kwargs)
    try:
        require(sys.argv[1:] in (["deploy"], ["plan"], ["enroll"]), "Expected plan or deploy.")
        plan = sys.argv[1] == "plan"
        if plan:
            print("Testing dedicated deploy credential configured:", os.getenv("DEPLOY_CONFIGURED") == "true")
        module = module_bytes()
        with client(check_request) as reader:
            target = isolated_target(reader, os.environ)
            pending = staged_selector(reader, target)
            recovery = None
            if pending:
                print("Verified staged test fingerprint:", pending[3])
                print("Testing selector visible before activation:", SELECTOR_BINDING in target.bindings)
                if plan:
                    return
                require(pending[3] == REVIEWED_SELECTOR_STAGE, "A staged revision needs explicit review.")
                target, previous, _, recovery = pending
            else:
                previous = version_info(reader, target, target.version)
            print("Testing version, bindings, module and independent D1 verified.")
            if plan:
                print("Testing gateway admin binding configured:", ("ADMIN_SECRET", "secret_text") in target.bindings)
                print("Testing organizer binding configured:", ("DUTY_HOURS_ADMIN_IDS", "secret_text") in target.bindings)
                try:
                    policy = organizer_policy(target)
                except FlightError:
                    print("Testing gateway currently ready: False (organizer policy not configured)")
                else:
                    print("Testing gateway currently ready:", readiness(target.origin, expected=policy))
                return
            require(os.getenv("GITHUB_REPOSITORY") == "wuyong9494-lab/kriswu"
                    and os.getenv("GITHUB_REF") == "refs/heads/codex/yong-reliability-review"
                    and os.getenv("GITHUB_EVENT_NAME") == "workflow_dispatch"
                    and os.getenv("GITHUB_RUN_ATTEMPT") == "1", "Unexpected deployment context.")
            require(os.getenv("WUMIND_TEST_WORKER_DEPLOY_TOKEN"), "Testing deploy credential missing.")
            organizer = None
            if sys.argv[1] == "enroll":
                require(not pending and os.environ["GITHUB_ACTOR"] == "wuyong9494-lab"
                        and os.environ["GITHUB_TRIGGERING_ACTOR"] == "wuyong9494-lab", "Testing prerequisite missing.")
                organizer = sys.stdin.buffer.read(16).decode("ascii")
                require(re.fullmatch(r"WM-[0-9]{6}",organizer), "Testing prerequisite missing.")
            with client(lambda r: write_guard(r, target.account),
                        api_token=os.environ["WUMIND_TEST_WORKER_DEPLOY_TOKEN"]) as writer:
                # Only this explicit first-attempt deployment can introduce the
                # public selector. Inherit the administrator secret itself.
                require(update(reader, writer, os.environ, target, previous, module,
                               allow_new_selector=organizer is None, reviewed_stage=recovery, provision=True, organizer=organizer),
                        "Testing gateway not ready. Distribution remains disabled.")
    except FlightError as exc:
        sys.exit(str(exc))
    except APIStatusError as exc:
        sys.exit(status_message(exc).replace("metadata access", "operation"))
    except Exception as exc:
        sys.exit(f"Testing operation stopped ({type(exc).__name__}).")


if __name__ == "__main__":
    main()
