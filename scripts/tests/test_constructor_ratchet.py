#!/usr/bin/env python3
"""Unit tests for scripts/check-constructor-ratchet.py (issue #857)."""

from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
SCRIPT_PATH = REPO_ROOT / "scripts" / "check-constructor-ratchet.py"

spec = importlib.util.spec_from_file_location("check_constructor_ratchet", SCRIPT_PATH)
assert spec is not None and spec.loader is not None
ratchet = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = ratchet
spec.loader.exec_module(ratchet)


class ConstructorRatchetTests(unittest.TestCase):
    def _make_repo(self, files: dict[str, str], allowlist: str) -> tuple[Path, Path]:
        tmpdir = tempfile.TemporaryDirectory()
        self.addCleanup(tmpdir.cleanup)
        root = Path(tmpdir.name)
        for rel_path, content in files.items():
            target = root / rel_path
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(content, encoding="utf-8")
        allowlist_path = root / "scripts" / "constructor-ratchet-allowlist.txt"
        allowlist_path.parent.mkdir(parents=True, exist_ok=True)
        allowlist_path.write_text(allowlist, encoding="utf-8")
        return root, allowlist_path

    def test_allowlisted_legacy_definition_passes(self) -> None:
        root, allowlist = self._make_repo(
            {
                "pkg/legacy.mbt": (
                    "struct Legacy {}\n"
                    "pub fn Legacy::new() -> Legacy { Legacy::{} }\n"
                ),
            },
            "pkg/legacy.mbt Legacy\n",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_new_definition_fails(self) -> None:
        cases = [
            "fn Foo::new() -> Foo { Foo::{} }\n",
            "pub fn Foo::new(x : Int) -> Foo { Foo::{} }\n",
            "priv fn Foo::new() -> Foo { Foo::{} }\n",
            "pub(all) fn[T] Foo::new(x : T) -> Foo[T] { Foo::{} }\n",
            "fn[T : Eq, K] Foo::new(\n  x : T,\n) -> Foo[T, K] { Foo::{} }\n",
        ]
        for snippet in cases:
            with self.subTest(snippet=snippet):
                root, allowlist = self._make_repo({"pkg/foo.mbt": snippet}, "")
                rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
                self.assertEqual(rc, 1)

    def test_custom_constructor_passes(self) -> None:
        root, allowlist = self._make_repo(
            {
                "pkg/modern.mbt": (
                    "struct Modern {}\n"
                    "pub fn Modern::Modern() -> Modern { Modern::{} }\n"
                    "pub fn[T] Generic::Generic(x : T) -> Generic[T] { Generic::{} }\n"
                ),
            },
            "",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_deprecated_alias_on_custom_constructor_passes(self) -> None:
        root, allowlist = self._make_repo(
            {
                "pkg/compat.mbt": (
                    "struct Compat {}\n"
                    '#alias(new, deprecated="Use Compat(...) instead")\n'
                    "pub fn Compat::Compat() -> Compat { Compat::{} }\n"
                ),
            },
            "",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_removing_allowlisted_definition_passes(self) -> None:
        root, allowlist = self._make_repo(
            {
                "pkg/migrated.mbt": (
                    "struct Migrated {}\n"
                    "pub fn Migrated::Migrated() -> Migrated { Migrated::{} }\n"
                ),
            },
            "pkg/migrated.mbt Migrated\n",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_calls_comments_strings_and_alternate_factories_pass(self) -> None:
        root, allowlist = self._make_repo(
            {
                "pkg/misc.mbt": (
                    "// pub fn Commented::new() -> Commented\n"
                    "/// fn DocCommented::new() -> DocCommented\n"
                    'let s = "pub fn InString::new() -> InString"\n'
                    "let m =\n"
                    "  #|pub fn InMultiline::new() -> InMultiline\n"
                    "pub fn Factory::from_baseline() -> Factory { Factory::{} }\n"
                    "pub fn Factory::new_with_edit() -> Factory { Factory::{} }\n"
                    "fn caller() -> Unit {\n"
                    "  let _ = @other.Thing::new()\n"
                    "  let _ = Factory::new()\n"
                    "}\n"
                ),
            },
            "",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_excludes_generated_build_cache_and_submodules(self) -> None:
        bad = "pub fn Ignored::new() -> Ignored { Ignored::{} }\n"
        root, allowlist = self._make_repo(
            {
                "_build/a.mbt": bad,
                ".mooncakes/a.mbt": bad,
                "incr/a.mbt": bad,
                "pkg/pkg.generated.mbti": bad,
                "pkg/foo_generated_wbtest.mbt": bad,
                "pkg/gen.mbt": "// Generated by tool, DO NOT EDIT\n" + bad,
            },
            "",
        )
        rc = ratchet.main(["--root", str(root), "--allowlist", str(allowlist)])
        self.assertEqual(rc, 0)

    def test_missing_or_malformed_allowlist_fails_closed(self) -> None:
        root, allowlist = self._make_repo({"pkg/a.mbt": "fn ok() -> Unit {}\n"}, "")
        allowlist.unlink()
        self.assertEqual(
            ratchet.main(["--root", str(root), "--allowlist", str(allowlist)]), 2
        )

        allowlist.write_text("malformed_only_one_column\n", encoding="utf-8")
        self.assertEqual(
            ratchet.main(["--root", str(root), "--allowlist", str(allowlist)]), 2
        )

    def test_real_repository_passes(self) -> None:
        rc = ratchet.main(["--root", str(REPO_ROOT)])
        self.assertEqual(rc, 0)


if __name__ == "__main__":
    unittest.main()
