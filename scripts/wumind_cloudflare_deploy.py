"""Plan or deploy one reviewed Testing module, never an arbitrary Worker or script."""
from dataclasses import replace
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
from wumind_testflight import (FlightError, TEST_ORIGIN, verify_test_worker, read_json,
                               validate_health, validate_config)

BUNDLE = Path(__file__).resolve().parents[1] / "Services/WuMindGateway/Testing-5dd01aa.txt"
DIGEST = "608550e86cd21251ca660a0b56c85ae1efbf56a33c1a385b1f5f70c06c54b302"
API = "https://api.cloudflare.com/client/v4"
TAG = "WuMind Testing " + DIGEST[:16]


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


def version_info(reader, target, expected):
    require(target.origin == TEST_ORIGIN, "Unverified test origin.")
    version = version_id(expected)
    versions = reader.workers.scripts.versions.list(TEST, account_id=target.account).result.items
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
    db = [b for b in bindings if b["type"] == "d1"]
    require(len(db) == 1 and db[0]["name"] == "DB"
            and identifier(db[0].get("id") or db[0].get("database_id")) == target.database,
            "Test version database mismatch.")
    runtime = resources.get("script_runtime") or {}
    require(not runtime.get("migration_tag"), "Unexpected migration on test Worker.")
    return data["number"], runtime, (data.get("annotations") or {}).get("workers/message") == TAG


def stage(writer, target, runtime, module):
    metadata = {
        "main_module": "worker.js",
        "annotations": {"workers/message": TAG},
        "bindings": [{"type": "inherit", "name": name} for name, _ in sorted(target.bindings)],
        "compatibility_date": runtime.get("compatibility_date") or "2026-01-01",
        "compatibility_flags": runtime.get("compatibility_flags") or [],
    }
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


def readiness(origin, fetch=read_json):
    require(origin == TEST_ORIGIN, "Unverified test origin.")
    try:
        verify_test_worker({"WUMIND_TEST_GATEWAY_URL": origin}, fetch)
    except FlightError as exc:
        print("Testing preflight:", str(exc))
        return False
    return True


def update(reader, writer, env, target, previous, module, fetch=read_json, sleep=time.sleep):
    require(("DUTY_HOURS_ADMIN_IDS", "secret_text") in target.bindings,
            "Enroll verified hours organizers on the isolated test Worker before deployment.")
    number, runtime, already = previous
    if already:
        print("Testing Worker already has the reviewed revision. Skipping upload.")
        return readiness(target.origin, fetch)
    require(sha256(module).hexdigest() == DIGEST and target.origin == TEST_ORIGIN, "Unverified update.")
    candidate = stage(writer, target, runtime, module)
    require(candidate != target.version, "Unexpected duplicate test version.")
    new_number, _, _ = version_info(reader, target, candidate)
    require(new_number == number + 1 and isolated_target(reader, env) == target,
            "Testing deployment changed while staging. No traffic switched.")
    require(version_info(reader, target, candidate)[0] == new_number, "Staged version changed.")
    print("Testing candidate verified. Changing only the test Worker deployment.", flush=True)
    # Never retry an ambiguous POST. Confirm the active version before a probe or rollback.
    try:
        activate(writer, target, candidate)
    except Exception:
        if active_version(reader, target.account, TEST) != candidate:
            raise FlightError("Deployment receipt uncertain. Check active version before retrying.") from None
    expected = replace(target, version=candidate)
    search_bound = any(name in SEARCH for name, _ in target.bindings)
    try:
        require(isolated_target(reader, env) == expected, "Unexpected test resources after activation.")
        for wait in (1, 3, 6):
            sleep(wait)
            try:
                validate_health(fetch(target.origin + "/v1/health"))
                config = fetch(target.origin + "/v1/public/config")
                if (not search_bound and config.get("searchConfigured") is False
                        and config.get("appleIAPProductionEnabled") is False):
                    print("Testing code active. Search Secret required. Distribution blocked.")
                    return False
                validate_config(config)
                require(fetch(target.origin + "/v1/hours/ready").get("organizerPolicy") == "enrolled-v1",
                        "Testing organizer policy not ready.")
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
        require(sys.argv[1:] in (["deploy"], ["plan"]), "Expected plan or deploy.")
        plan = sys.argv[1] == "plan"
        if plan:
            print("Testing dedicated deploy credential configured:", os.getenv("DEPLOY_CONFIGURED") == "true")
        module = module_bytes()
        with client(check_request) as reader:
            target = isolated_target(reader, os.environ)
            previous = version_info(reader, target, target.version)
            print("Testing version, bindings, module and independent D1 verified.")
            if plan:
                print("Testing gateway admin binding configured:", ("ADMIN_SECRET", "secret_text") in target.bindings)
                print("Testing organizer binding configured:", ("DUTY_HOURS_ADMIN_IDS", "secret_text") in target.bindings)
                print("Testing gateway currently ready:", readiness(target.origin))
                return
            require(os.getenv("GITHUB_REPOSITORY") == "wuyong9494-lab/kriswu"
                    and os.getenv("GITHUB_REF") == "refs/heads/codex/yong-reliability-review"
                    and os.getenv("GITHUB_EVENT_NAME") == "workflow_dispatch"
                    and os.getenv("GITHUB_RUN_ATTEMPT") == "1", "Unexpected deployment context.")
            require(os.getenv("WUMIND_TEST_WORKER_DEPLOY_TOKEN"), "Testing deploy credential missing.")
            with client(lambda r: write_guard(r, target.account),
                        api_token=os.environ["WUMIND_TEST_WORKER_DEPLOY_TOKEN"]) as writer:
                require(update(reader, writer, os.environ, target, previous, module),
                        "Testing gateway not ready. Distribution remains disabled.")
    except FlightError as exc:
        sys.exit(str(exc))
    except APIStatusError as exc:
        sys.exit(status_message(exc).replace("metadata access", "operation"))
    except Exception as exc:
        sys.exit(f"Testing operation stopped ({type(exc).__name__}).")


if __name__ == "__main__":
    main()
