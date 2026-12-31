"""Check the Testing app's Swift types without signing, packaging or connecting to a gateway."""
from pathlib import Path
import re
import subprocess
import sys


def app_files():
    # Match the application target's Swift source lists in project.yml.
    for folder in ["App", "Sources/ShiftCore", "Shared"]:
        for path in sorted(Path(folder).rglob("*.swift")):
            if path.name.startswith("Duel") and str(path.parent) in ("App/Services", "App/Views", "Sources/ShiftCore"):
                continue
            yield str(path)


def main():
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], text=True).strip()
    inputs = list(app_files())
    cmd = ["xcrun", "swiftc", "-typecheck", "-whole-module-optimization", "-parse-as-library", "-module-name", "ShiftReminder",
           "-target", "arm64-apple-ios16.2", "-sdk", sdk, "-swift-version", "5", "-suppress-warnings",
           "-strict-concurrency=complete", "-D", "HOURS_CLOUDBASE_TRIAL", "-D", "DUTY_CLOUD_TESTING"]
    print(f"Checking {len(inputs)} Swift files with the iOS SDK.", flush=True)
    result = subprocess.run(cmd + inputs, capture_output=True, text=True)
    if result.returncode:
        # The compiler only receives tracked source files. Suppress source excerpts, paths
        # outside this target, and any diagnostic that could contain literal data.
        for line in result.stderr.splitlines():
            match = re.match(r"(.+?\.swift):([0-9]+):([0-9]+): (?:fatal )?error: (.*)", line)
            if not match or match[1] not in inputs:
                continue
            summary = re.sub(r'"[^"]*"|https?://\S+|[a-zA-Z0-9_./+=-]{45,}', '[omitted]', match[4])[:235]
            print(f"{match[1]}:{match[2]}:{match[3]}: error: {summary}")
        print(f"iOS type checking failed (compiler exit {result.returncode}).")
        sys.exit(1)
    print("iOS type checking passed.")


if __name__ == "__main__":
    main()
