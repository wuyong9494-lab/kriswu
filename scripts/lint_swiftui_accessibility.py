#!/usr/bin/env python3
"""Static lint guard for SwiftUI accessibility identifier cascade hazards.

In SwiftUI (especially iOS 26):
1. Attaching `.accessibilityIdentifier(...)` directly to `GeometryReader` without
   `.accessibilityElement(children: .contain)` overwrites child button/field identifiers.
2. Attaching `.accessibilityIdentifier(...)` to `DisclosureGroup` without
   `.accessibilityElement(children: .contain)` when its expanded body contains
   interactive controls (`Button`, `TextField`, `Toggle`, `Picker`, `NavigationLink`)
   or inner `.accessibilityIdentifier(...)` clobbers those descendant identifiers.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

CONTAINER_START_RE = re.compile(r"\b(GeometryReader|DisclosureGroup)\b")
ACCESSIBILITY_ID_RE = re.compile(r"\.accessibilityIdentifier\s*\(")
ACCESSIBILITY_ELEMENT_RE = re.compile(r"\.accessibilityElement\s*\(")
INTERACTIVE_CHILD_RE = re.compile(
    r"\b(Button|TextField|SecureField|TextEditor|Toggle|Picker|NavigationLink|Slider|Stepper)\b"
    r"|\.accessibilityIdentifier\s*\("
)


def strip_comments_and_strings(line: str) -> str:
    """Remove // line comments and simple string literals for brace balancing."""
    out: list[str] = []
    i = 0
    n = len(line)
    in_str = False
    while i < n:
        ch = line[i]
        if in_str:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == '"':
                in_str = False
            i += 1
            continue
        if ch == "/" and i + 1 < n and line[i + 1] == "/":
            break
        if ch == '"':
            in_str = True
            i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def top_level_segment(line: str) -> str:
    """Return only characters at brace depth 0 so `.toolbar { Button... }` isn't misread."""
    out: list[str] = []
    depth = 0
    for ch in line:
        if ch == "{":
            depth += 1
            continue
        if ch == "}":
            depth = max(0, depth - 1)
            continue
        if depth == 0:
            out.append(ch)
    return "".join(out)


def lint_swift_source(text: str, filename: str = "<memory>") -> list[str]:
    lines = text.splitlines()
    violations: list[str] = []
    n = len(lines)
    i = 0

    while i < n:
        raw = lines[i]
        stripped = strip_comments_and_strings(raw)
        match = CONTAINER_START_RE.search(stripped)
        if not match:
            i += 1
            continue

        container_kind = match.group(1)
        start_line = i + 1

        # Find the opening '{' and matching '}' of this container view's body closure
        brace_depth = 0
        opened = False
        body_lines: list[str] = []
        j = i
        while j < n:
            s = strip_comments_and_strings(lines[j])
            scan_start = match.end() if j == i else 0
            if j > i:
                body_lines.append(s)
            for ch in s[scan_start:]:
                if ch == "{":
                    brace_depth += 1
                    opened = True
                elif ch == "}":
                    brace_depth -= 1
                    if opened and brace_depth == 0:
                        break
            if opened and brace_depth == 0:
                break
            if not opened and j > i + 4:
                break
            j += 1

        if not (opened and brace_depth == 0):
            i += 1
            continue

        body_text = "\n".join(body_lines)
        close_indent = len(lines[j]) - len(lines[j].lstrip(" "))
        has_id = False
        id_line = 0
        has_element_boundary = False

        after_close = top_level_segment(strip_comments_and_strings(lines[j]).rsplit("}", 1)[-1])
        if ACCESSIBILITY_ELEMENT_RE.search(after_close):
            has_element_boundary = True
        if ACCESSIBILITY_ID_RE.search(after_close):
            has_id = True
            id_line = j + 1

        k = j + 1
        mod_brace_depth = 0
        while k < n:
            line_k = lines[k]
            s_k = strip_comments_and_strings(line_k).strip()
            if not s_k:
                break
            if mod_brace_depth > 0:
                mod_brace_depth += s_k.count("{") - s_k.count("}")
                k += 1
                continue
            if not s_k.startswith("."):
                break
            k_indent = len(line_k) - len(line_k.lstrip(" "))
            if k_indent < close_indent:
                break
            tl = top_level_segment(s_k)
            if ACCESSIBILITY_ELEMENT_RE.search(tl):
                has_element_boundary = True
            if ACCESSIBILITY_ID_RE.search(tl):
                has_id = True
                id_line = k + 1
            mod_brace_depth += s_k.count("{") - s_k.count("}")
            k += 1

        if has_id and not has_element_boundary:
            is_hazardous = (
                container_kind == "GeometryReader"
                or INTERACTIVE_CHILD_RE.search(body_text) is not None
            )
            if is_hazardous:
                violations.append(
                    f"{filename}:{id_line}: `{container_kind}` (line {start_line}) attaches "
                    f"`.accessibilityIdentifier(...)` without `.accessibilityElement(children: .contain)`, "
                    f"which overwrites descendant interactive identifiers on iOS 26."
                )

        i += 1

    return violations


def lint_directory(root: Path) -> list[str]:
    violations: list[str] = []
    for path in sorted(root.rglob("*.swift")):
        violations.extend(lint_swift_source(path.read_text(encoding="utf-8"), str(path)))
    return violations


def main(argv: list[str]) -> int:
    targets = [Path(p) for p in argv[1:]] if len(argv) > 1 else [Path("App/Views")]
    violations: list[str] = []
    for target in targets:
        if target.is_file():
            violations.extend(lint_swift_source(target.read_text(encoding="utf-8"), str(target)))
        elif target.is_dir():
            violations.extend(lint_directory(target))
    if violations:
        print("SwiftUI accessibility identifier cascade lint FAILED:", file=sys.stderr)
        for v in violations:
            print(f"  - {v}", file=sys.stderr)
        return 1
    print(f"SwiftUI accessibility lint passed ({', '.join(str(t) for t in targets)}).")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
