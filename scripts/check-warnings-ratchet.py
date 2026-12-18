#!/usr/bin/env python3
"""Fail-closed CI guard rejecting `#warnings(...)` in non-test MoonBit code.

Production `.mbt` files across the repository must compile cleanly under
`--deny-warn` without suppressing compiler warnings via `#warnings(...)`.
Test files (`*_test.mbt`, `*_wbtest.mbt`), generated files, and submodules
under `vendor/` are excluded.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path

SCRIPTS_DIR = str(Path(__file__).resolve().parent)
if SCRIPTS_DIR not in sys.path:
    sys.path.insert(0, SCRIPTS_DIR)

from moonbit_scan import iter_mbt_files, strip_comments_and_strings

WARNINGS_ATTR_RE = re.compile(r"(?<![A-Za-z0-9_])(#warnings\s*\()")


@dataclass(frozen=True, order=True)
class WarningSuppression:
    path: str
    line: int
    text: str


def find_warning_suppressions_in_text(
    rel_path: str, source: str
) -> list[WarningSuppression]:
    cleaned = strip_comments_and_strings(source)
    raw_lines = source.splitlines()
    found: list[WarningSuppression] = []
    for match in WARNINGS_ATTR_RE.finditer(cleaned):
        line = cleaned.count("\n", 0, match.start(1)) + 1
        line_text = (
            raw_lines[line - 1].strip() if line <= len(raw_lines) else "#warnings(...)"
        )
        found.append(WarningSuppression(path=rel_path, line=line, text=line_text))
    return found


def scan_repository(root: Path) -> list[WarningSuppression]:
    found: list[WarningSuppression] = []
    for rel_path, text in iter_mbt_files(root, include_tests=False):
        found.extend(find_warning_suppressions_in_text(rel_path, text))
    return sorted(found)


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Enforce strictly zero `#warnings(...)` attributes in non-test MoonBit files."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=default_root,
        help="Repository root directory to scan (default: parent of scripts/).",
    )
    args = parser.parse_args(argv)

    root = args.root.resolve()
    if not root.is_dir():
        print(f"error: root directory does not exist: {root}", file=sys.stderr)
        return 2

    try:
        violations = scan_repository(root)
    except RuntimeError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2

    if violations:
        print(
            "Warnings guard failed: `#warnings(...)` is not allowed in non-test MoonBit files.",
            file=sys.stderr,
        )
        print(
            "Fix the underlying warning, remove dead code, or move test-only helpers to `*_wbtest.mbt`:",
            file=sys.stderr,
        )
        for item in violations:
            print(f"  - {item.path}:{item.line}: {item.text}", file=sys.stderr)
        return 1

    print(
        "Warnings guard passed (0 `#warnings(...)` attributes in non-test `.mbt` files)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
