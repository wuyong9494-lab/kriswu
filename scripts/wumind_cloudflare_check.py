"""Read deployment metadata only. Never fetch a Worker URL, script, secret or D1 row."""
import os
import re
import sys
from uuid import UUID

from wumind_testflight import testing_url, FlightError

TEST = "wumind-bulling-gateway-test"
LIVE = "wumind-billing-gateway"


def require(condition, message):
    if not condition:
        raise FlightError(message)


def identifier(raw):
    try:
        return str(UUID(str(raw)))
    except ValueError:
        raise FlightError("Unrecognized D1 binding identifier.") from None


def bound_database(api, account, worker):
    scripts = api.workers.scripts
    page = scripts.deployments.list(worker, account_id=account, per_page=1)
    deployments = page.result.deployments
    require(bool(deployments), "Missing active Worker deployment.")
    versions = deployments[0]["versions"]
    require(len(versions) == 1 and versions[0].get("percentage") == 100,
            "Worker deployment has ambiguous traffic routing.")
    settings = scripts.script_and_version_settings.get(worker, account_id=account)
    bindings = settings.bindings or []
    if worker == TEST:
        require(all(b.type in {"d1", "plain_text", "secret_text", "json"} for b in bindings),
                "Additional test resource bindings require isolation review.")
    databases = [b for b in bindings if b.type == "d1"]
    require(len(databases) == 1 and databases[0].name == "DB", "Expected exactly one D1 binding named DB.")
    binding = databases[0]
    db_id = identifier(getattr(binding, "database_id", None) or getattr(binding, "id", None))
    db = api.d1.database.get(db_id, account_id=account, fields=["uuid", "name"])
    require(identifier(db.uuid) == db_id and db.name, "D1 binding does not match the account database.")
    return db_id, db.name


def inspect(api, env):
    account = env.get("CLOUDFLARE_ACCOUNT_ID")
    if not account:
        accounts = api.accounts.list(per_page=2)
        require(len(accounts.result) == 1 and accounts.result_info.total_count == 1,
                "Select one Cloudflare account with CLOUDFLARE_ACCOUNT_ID.")
        account = accounts.result[0].id
    require(re.fullmatch(r"[0-9a-f]{32}", account), "Invalid Cloudflare account ID.")
    route = api.workers.scripts.subdomain.get(TEST, account_id=account)
    require(route.enabled is True, "Testing workers.dev route is disabled. Confirm a custom domain separately.")
    domain = api.workers.subdomains.get(account_id=account).subdomain
    require(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", domain or ""),
            "Missing verified Cloudflare account subdomain.")
    candidate = "https://" + TEST + "." + domain + ".workers.dev"
    testing_url(dict(env, WUMIND_TEST_GATEWAY_URL=candidate))
    test_id, test_name = bound_database(api, account, TEST)
    prod_id, prod_name = bound_database(api, account, LIVE)
    require(prod_name == "wumind-billing-db", "Unexpected production D1. Verify the production reference.")
    require(test_id != prod_id and test_name != prod_name, "Testing D1 is shared with production.")
    configured = env.get("WUMIND_TEST_GATEWAY_URL", "")
    require(not configured or configured.rstrip("/") == candidate, "Configured testing URL differs from Cloudflare.")
    return candidate


def check_request(request):
    resources = (
        r"workers/subdomain"
        rf"|workers/scripts/{TEST}/subdomain"
        rf"|workers/scripts/(?:{LIVE}|{TEST})/(?:deployments|settings)"
        r"|d1/database/[a-f0-9-]{36}"
    )
    require(request.method == "GET" and request.url.scheme == "https"
            and request.url.host == "api.cloudflare.com"
            and re.fullmatch(r"/client/v4/accounts(?:/[a-f0-9]{32}/(?:" + resources + r"))?/?",
                             request.url.path),
            "Only Cloudflare account metadata GET requests are permitted.")


def main():
    import httpx
    from cloudflare import Cloudflare, APIStatusError

    try:
        with Cloudflare(base_url="https://api.cloudflare.com/client/v4", max_retries=0,
                        http_client=httpx.Client(timeout=12, follow_redirects=False,
                                                 event_hooks={"request": [check_request]})) as api:
            origin = inspect(api, os.environ)
    except FlightError as error:
        sys.exit(str(error))
    except APIStatusError as error:
        sys.exit(f"Cloudflare metadata access failed (HTTP {error.status_code}).")
    except Exception:
        # SDK errors can include raw requests, metadata or credentials.
        sys.exit("Cloudflare account or binding metadata could not be verified.")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print("origin=" + origin, file=output)
    print("Dedicated testing D1 confirmed. Public testing origin", origin)


if __name__ == "__main__":
    main()
