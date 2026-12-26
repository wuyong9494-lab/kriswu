"""Check the actual XCTest methods in a simulator result, without exporting logs or inputs."""
import argparse
import json
import os
from pathlib import Path
import re
import sys


def select_device(catalog, family):
    if family not in ("iPhone", "iPad"):
        raise ValueError("Unsupported device family")
    choices = []
    for identifier, devices in catalog["devices"].items():
        match = re.search(r"\.iOS-(\d+(?:-\d+)*)$", identifier)
        if not match:
            continue
        runtime = tuple(int(x) for x in match[1].split("-"))
        for device in devices:
            model = device["name"]
            if not device.get("isAvailable") or not model.startswith(family + " "):
                continue
            # Prefer a narrow phone or a regular 11-inch tablet over Max/13-inch only checks.
            size = (not any(x in model for x in ("Max", "Plus", "13-inch", "12.9-inch")),
                    "11-inch" in model if family == "iPad" else "Pro" not in model)
            choices.append((runtime, size, model, device["udid"]))
    if not choices:
        raise ValueError(f"No available iOS simulator for {family}")
    return max(choices)


def selectors_for(target, requested, root=Path("Tests")):
    """Expand class selectors for this project's XCTestCase files and their extensions."""
    if target not in {"SiteTests", "ArenaFlowTests"} or not requested:
        raise ValueError("Missing XCTest target or selectors")
    catalog = {}
    for source in (root / target).glob("*.swift"):
        owner = None
        for line in source.read_text().splitlines():
            decl = re.match(r"^\s*(?:@\w+\s+)*(?:final\s+)?(?:class|extension)\s+(\w+Tests)\b", line)
            if decl:
                owner = decl[1]
            method = re.match(r"^\s*(?:@\w+\s+)*func\s+(test\w+)\s*\(\s*\)", line)
            if method and owner:
                catalog.setdefault(owner, set()).add(f"{owner}/{method[1]}")
    expected = set()
    for selection in requested:
        methods = catalog.get(selection.split("/")[0], set())
        if not methods or ("/" in selection and selection not in methods):
            raise ValueError(f"Unknown XCTest selection in {target}: {selection}")
        expected.update([selection] if "/" in selection else methods)
    return expected


def outcomes(tree, target, expected):
    results = {case: [] for case in expected}

    def visit(node, suite=None, bundle=None):
        kind = node.get("nodeType", "").lower()
        name = node.get("name", "")
        if kind.endswith("test bundle"):
            bundle = name.removesuffix(".xctest")
        if kind == "test suite":
            suite = name.split(".")[-1]
        if kind == "test case" and bundle in (None, target):
            identity = node.get("nodeIdentifier") or name
            parts = identity.removesuffix("()").split("/")
            method = parts[-1]
            cls = parts[-2].split(".")[-1] if len(parts) > 1 else suite
            case = f"{cls}/{method}"
            if case in results:
                results[case].append(node.get("result"))
        for child in node.get("children", []):
            visit(child, suite, bundle)

    for node in tree.get("testNodes", []):
        visit(node)
    return {case: ("missing" if not states else
                   "passed" if all(s == "Passed" for s in states) else
                   "skipped" if "Skipped" in states else "not passed")
            for case, states in sorted(results.items())}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--device", choices=["iPhone", "iPad"])
    parser.add_argument("--target", choices=["SiteTests", "ArenaFlowTests"])
    parser.add_argument("--report", type=Path)
    parser.add_argument("cases", nargs="*")
    options = parser.parse_args()
    if options.device:
        runtime, _, name, device = select_device(json.load(sys.stdin), options.device)
        print(f"{name} / iOS {'.'.join(map(str, runtime))}", file=sys.stderr)
        print(device)
        return
    expected = selectors_for(options.target, options.cases)
    if not options.report:
        print(f"{options.target}: {len(expected)} test methods selected")
        return
    rows = outcomes(json.load(sys.stdin), options.target, expected)
    passed = sum(state == "passed" for state in rows.values())
    heading = f"{options.target} — {passed}/{len(rows)} passed"
    report = [heading, "", "| XCTest | Result |", "|---|---|"]
    report.extend(f"| {case} | {state} |" for case, state in rows.items())
    options.report.write_text("\n".join(report) + "\n")
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            print("\n".join(report), file=summary)
    print(heading)
    if passed != len(rows):
        raise ValueError("Expected XCTest methods are missing, skipped or unsuccessful. See the report.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError) as error:
        sys.exit(str(error))
