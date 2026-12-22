#!/usr/bin/env python3
"""Fail-closed CI guard rejecting `fn Type::new(...)` constructor definitions.

MoonBit custom constructors (`fn Type::Type(...) -> Type`, called as `Type(...)`)
are the project convention for primary constructors. This script enforces strictly
zero `fn Type::new(...)` definitions across the repository while permitting
`Type::Type(...)`, `#alias(new, deprecated="Use Type(...) instead")` on a
`Type::Type` constructor, named alternate factories, and call sites.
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

# Matches MoonBit function definitions of the form:
#   [pub[(all|open)] | priv] [async] fn [type_params] Type::new [type_params] (
FN_NEW_DEF_RE = re.compile(
    r"(?:^|(?<=\n))[ \t]*"
    r"(?:(?:pub(?:\([^)]*\))?|priv)\s+)?"
    r"(?:async\s+)?"
    r"fn(?:\s*\[[^\]]*\])?"
    r"\s+([A-Z][A-Za-z0-9_]*)::new"
    r"(?:\s*\[[^\]]*\])?"
    r"\s*\(",
)


@dataclass(frozen=True, order=True)
class ConstructorDef:
    path: str
    receiver: str
    line: int


def find_new_definitions_in_text(rel_path: str, source: str) -> list[ConstructorDef]:
    cleaned = strip_comments_and_strings(source)
    defs: list[ConstructorDef] = []
    for match in FN_NEW_DEF_RE.finditer(cleaned):
        receiver = match.group(1)
        line = cleaned.count("\n", 0, match.start(1)) + 1
        defs.append(ConstructorDef(path=rel_path, receiver=receiver, line=line))
    return defs


def scan_repository(root: Path) -> list[ConstructorDef]:
    found: list[ConstructorDef] = []
    for rel_path, text in iter_mbt_files(root, include_tests=True):
        found.extend(find_new_definitions_in_text(rel_path, text))
    return sorted(found)


def main(argv: list[str] | None = None) -> int:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Enforce strictly zero MoonBit `fn Type::new(...)` constructor definitions."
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
            "Constructor guard failed: `fn Type::new(...)` definitions are not allowed.",
            file=sys.stderr,
        )
        print(
            'Define a MoonBit custom constructor `fn Type::Type(...)` instead '
            '(with `#alias(new, deprecated="Use Type(...) instead")` if compatibility is required):',
            file=sys.stderr,
        )
        for item in violations:
            print(f"  - {item.path}:{item.line}: {item.receiver}::new", file=sys.stderr)
        return 1

    print("Constructor guard passed (0 `fn Type::new(...)` definitions).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
