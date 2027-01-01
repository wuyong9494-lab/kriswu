"""Reproduce the Testing device link without signing or contacting Apple services."""
from pathlib import Path
import re
import subprocess
import sys
import tempfile


def diagnostics(lines):
    # Only compile-time identifiers and fixed diagnostics from an unsigned,
    # credential-free build. Never echo arguments, environment, or source text.
    inside = False
    seen = set()
    for line in lines:
        if re.search(r'undefined symbols|duplicate symbol|ld: |clang: error:|linker command|[.]swift:\d+:\d+: error:', line, re.I):
            inside = True
        if not inside:
            continue
        if re.search(r'^\S', line) and not re.search(r'undefined symbols|duplicate symbol|ld: |clang: error:|linker command|[.]swift:\d+:\d+: error:', line, re.I):
            inside = False
            continue
        if re.search(r'(?i)https?://|password|token=|secret|key=|bearer |cookie|authorization:|[.]p8|^\s*(?:cd |export |/\S+/clang )', line):
            continue
        text = re.sub(r'(?:/[\w.-]+)+/', '', line.strip())
        text = re.sub(r'\b[A-Z0-9]{10,}\b', '[omitted]', text)[:430]
        if text and text not in seen:
            seen.add(text)
            yield text
            if len(seen) == 36:
                break


def main():
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "log"
        with log.open('w') as fh:
            result = subprocess.run([
                "xcodebuild", "archive", "-jobs", "2", "CODE_SIGNING_ALLOWED=NO",
                "CODE_SIGNING_REQUIRED=NO", "CODE_SIGN_IDENTITY=", "-project",
                "ShiftReminder.xcodeproj", "-scheme", "WuMindTesting", "-configuration",
                "Testing", "-destination", "generic/platform=iOS", "-archivePath",
                str(Path(tmp) / "ShiftReminder.xcarchive"), "MARKETING_VERSION=2.0"
            ], stdout=fh, stderr=subprocess.STDOUT)
        if result.returncode:
            with log.open(errors='replace') as stream:
                for line in diagnostics(stream):
                    print(line)
            sys.exit("Unsigned device archive failed")
        print("Unsigned Testing device archive passed")


if __name__ == "__main__":
    main()
