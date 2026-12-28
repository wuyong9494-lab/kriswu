"""Read deployment metadata only. Never fetch a Worker URL, script, secret or D1 row."""
from dataclasses import dataclass
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
from uuid import UUID

from wumind_testflight import RELEASE_HOST, testing_url, FlightError

TEST = "wumind-bulling-gateway-test"
LIVE = "wumind-billing-gateway"
SEARCH = {"TAVILY_API_KEY": "Tavily", "BRAVE_SEARCH_API_KEY": "Brave Search", "SERPER_API_KEY": "Serper"}


@dataclass(frozen=True, repr=False)
class Target:
    origin: str
    account: str
    database: str
    version: str
    bindings: frozenset



def require(condition, message):
    if not condition:
        raise FlightError(message)


def identifier(raw):
    try:
        return str(UUID(str(raw)))
    except ValueError:
        raise FlightError("Unrecognized D1 binding identifier.") from None


def active_version(api, account, worker):
    scripts = api.workers.scripts
    page = scripts.deployments.list(worker, account_id=account)
    deployments = page.result.deployments
    require(bool(deployments), "Missing active Worker deployment.")
    versions = deployments[0]["versions"]
    require(len(versions) == 1 and versions[0].get("percentage") == 100,
            "Worker deployment has ambiguous traffic routing.")
    return versions[0].get("version_id")


def search_state(bindings):
    """Classify binding names/types only. Never log names, provider choice or values."""
    names = {name for name, kind in bindings if isinstance(name, str)}
    if any(name in SEARCH and kind == "secret_text" for name, kind in bindings):
        return "recognized"
    if names & SEARCH.keys():
        return "unexpected binding type"
    if any(re.search(r"TAVILY|BRAVE|SERPER|SERPAPI|EXA_API|BING_SEARCH|SEARCH.*(KEY|TOKEN)", name, re.I)
           for name in names):
        return "unrecognized search-related name"
    return "absent"


def search_providers(bindings):
    # Return only constant vendor labels, never arbitrary Cloudflare data.
    return [label for name, label in SEARCH.items() if (name, "secret_text") in bindings]


def private_search_report(bindings, recipient):
    # The Actions log is public. A one-time recipient can read the allowlisted
    # provider labels without publishing them or sending any credential.
    require(isinstance(recipient, str) and 300 <= len(recipient) <= 1024,
            "Invalid search report recipient.")
    labels = json.dumps(search_providers(bindings)).encode("ascii")
    with tempfile.NamedTemporaryFile() as public:
        public.write(base64.b64decode(recipient, validate=True))
        public.flush()
        result = subprocess.run(
            ["/usr/bin/openssl", "pkeyutl", "-encrypt", "-pubin", "-inkey", public.name,
             "-keyform", "DER", "-pkeyopt", "rsa_padding_mode:oaep", "-pkeyopt", "rsa_oaep_md:sha256"],
            input=labels, env={}, capture_output=True, timeout=5, check=True)
    print("Search provider report (encrypted):", base64.b64encode(result.stdout).decode("ascii"))


def audit_search_history(api, target):
    # Only in the explicit read-only inspection. One bounded page of version
    # metadata includes drafts. Do not claim all these versions received traffic.
    page = api.workers.scripts.versions.list(TEST, account_id=target.account)
    versions = page.result.items[:10]
    counts = {}
    checked = set()
    for item in versions:
        version = item.id
        if version in checked:
            continue
        require(isinstance(version, str) and re.fullmatch(
            r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", version), "Invalid Cloudflare version metadata.")
        checked.add(version)
        path = f"/accounts/{target.account}/workers/scripts/{TEST}/versions/{version}"
        data = api.get(path, cast_to=dict[str, object])["result"]
        bindings = data["resources"].get("bindings")
        require(data.get("id") == version and isinstance(bindings, list), "Invalid Cloudflare binding metadata.")
        state = search_state([(b.get("name"), b.get("type")) for b in bindings])
        if version == target.version:
            print("Cloudflare check active test version search:", state)
        else:
            counts[state] = counts.get(state, 0) + 1
    print("Cloudflare check other test versions:", sum(counts.values()), counts)


def bound_database(api, account, worker):
    version = active_version(api, account, worker)
    settings = api.workers.scripts.script_and_version_settings.get(worker, account_id=account)
    bindings = settings.bindings or []
    if worker == TEST:
        require(all(b.type in {"d1", "plain_text", "secret_text", "json"} for b in bindings),
                "Additional test resource bindings require isolation review.")
        # Cloudflare exposes the name and type of secret bindings, never their values.
        search = [b for b in bindings if b.name in SEARCH]
        require(all(b.type == "secret_text" for b in search),
                "Testing search credentials must use Worker Secrets.")
        print("Cloudflare check test search secret binding", "present" if search else "missing")
    databases = [b for b in bindings if b.type == "d1"]
    require(len(databases) == 1 and databases[0].name == "DB", "Expected exactly one D1 binding named DB.")
    binding = databases[0]
    db_id = identifier(getattr(binding, "database_id", None) or getattr(binding, "id", None))
    # Ask for the database metadata object, without a version-dependent query
    # parameter. The database contents and query APIs are never used.
    db = api.d1.database.get(db_id, account_id=account)
    require(identifier(db.uuid) == db_id and db.name, "D1 binding does not match the account database.")
    return db_id, db.name, version, frozenset((getattr(b, "name", None), b.type) for b in bindings)


def isolated_target(api, env):
    account = env.get("CLOUDFLARE_ACCOUNT_ID")
    if not account:
        accounts = api.accounts.list()
        require(len(accounts.result) == 1 and accounts.result_info.total_count == 1,
                "Select one Cloudflare account with CLOUDFLARE_ACCOUNT_ID.")
        account = accounts.result[0].id
    require(re.fullmatch(r"[0-9a-f]{32}", account), "Invalid Cloudflare account ID.")
    installed = {item.id for item in api.workers.scripts.list(account_id=account).result}
    for worker in (TEST, LIVE):
        if worker not in installed:
            nearby = sorted(name for name in installed if isinstance(name, str)
                            and re.fullmatch(r"wumind-b(?:i|u)lling-gateway(?:-test)?", name))
            raise FlightError(f"Missing expected Worker {worker}. Known matching names: {', '.join(nearby) or 'none'}")
    route = api.workers.scripts.subdomain.get(TEST, account_id=account)
    require(route.enabled is True, "Testing workers.dev route is disabled. Confirm a custom domain separately.")
    domain = api.workers.subdomains.get(account_id=account).subdomain
    require(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", domain or ""),
            "Missing verified Cloudflare account subdomain.")
    candidate = "https://" + TEST + "." + domain + ".workers.dev"
    testing_url(dict(env, WUMIND_TEST_GATEWAY_URL=candidate))
    test_id, test_name, version, bindings = bound_database(api, account, TEST)
    prod_id, prod_name, _, prod_bindings = bound_database(api, account, LIVE)
    require(test_id != prod_id and test_name.casefold() != prod_name.casefold(),
            "Testing D1 is shared with production.")
    # wrangler.toml is a sample (its database_id is a placeholder). Anchor the
    # comparison to the deployed production script in the known account. Avoid
    # treating any other account's similarly named Workers as the reference.
    require(f"{LIVE}.{domain}.workers.dev" == RELEASE_HOST, "Unexpected production account subdomain.")
    nonprod = re.compile(r"(?:^|[-_.])(test(?:ing)?|dev|sandbox|staging)(?:[-_.]|$)", re.I)
    require(not nonprod.search(prod_name), "Unexpected production binding to a test-labelled database.")
    require(nonprod.search(test_name) and test_name.casefold() != "wumind-billing-db",
            "Testing D1 is distinct but not marked for testing. Verify its purpose.")
    print("Cloudflare check independent D1 UUIDs and testing label confirmed.")
    configured = env.get("WUMIND_TEST_GATEWAY_URL", "")
    require(not configured or configured.rstrip("/") == candidate, "Configured testing URL differs from Cloudflare.")
    target = Target(candidate, account, test_id, version, bindings)
    if env.get("INSPECT_SEARCH_BINDINGS") == "true":
        print("Cloudflare check test search metadata:", search_state(bindings))
        print("Cloudflare check reference search metadata:", search_state(prod_bindings))
        recipient = ""
        if env.get("GITHUB_EVENT_NAME") == "workflow_dispatch" and env.get("GITHUB_EVENT_PATH"):
            with open(env["GITHUB_EVENT_PATH"], encoding="utf8") as event:
                recipient = json.load(event).get("inputs", {}).get("search_report_recipient", "")
        if recipient:
            private_search_report(prod_bindings, recipient)
        else:
            audit_search_history(api, target)
    return target


def inspect(api, env):
    return isolated_target(api, env).origin


def check_request(request):
    resources = (
        r"workers/subdomain"
        r"|workers/scripts"
        rf"|workers/scripts/{TEST}/subdomain"
        rf"|workers/scripts/(?:{LIVE}|{TEST})/(?:deployments|settings)"
        rf"|workers/scripts/{TEST}/versions(?:/[a-f0-9-]{{36}})?"
        r"|d1/database/[a-f0-9-]{36}"
    )
    require(request.method == "GET" and request.url.scheme == "https"
            and request.url.host == "api.cloudflare.com"
            and re.fullmatch(r"/client/v4/accounts(?:/[a-f0-9]{32}/(?:" + resources + r"))?/?",
                             request.url.path),
            "Only Cloudflare account metadata GET requests are permitted.")
    path = request.url.path
    action = "D1 metadata" if "/d1/database/" in path else path.rstrip("/").split("/")[-1]
    if "/versions/" in path:
        action = "version metadata"
    role = "test" if TEST in path else "live reference" if LIVE in path else "account"
    print("Cloudflare check", role, action, flush=True)


def status_message(error):
    # Never expose raw provider error messages or request headers in public logs.
    codes = []
    try:
        for item in error.response.json().get("errors", []):
            if type(item.get("code")) is int:
                codes.append(str(item["code"]))
    except (AttributeError, ValueError, TypeError):
        pass
    return f"Cloudflare metadata access failed (HTTP {error.status_code}, codes {','.join(codes) or 'unknown'})."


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
        sys.exit(status_message(error))
    except Exception as error:
        # SDK errors can include raw requests, metadata or credentials.
        sys.exit(f"Cloudflare account or binding metadata could not be verified ({type(error).__name__}).")
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf8") as output:
            print("origin=" + origin, file=output)
    print("Dedicated testing D1 confirmed. Public testing origin", origin)


if __name__ == "__main__":
    main()
