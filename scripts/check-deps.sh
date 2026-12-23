#!/usr/bin/env bash
# check-deps.sh — enforce loom package-dependency boundary rules
# Run from repo root: bash scripts/check-deps.sh
#
# Rules enforced:
#   1. Engine packages (loom, loom_reactive) MUST NOT import loom/projection.
#      Prevents the layering inversion from recurring (see docs/analysis/2026-06-20-architecture-restructuring.md §5).
#   1b. dowdiness/loom (core/loom) MUST NOT depend on dowdiness/incr or dowdiness/loom_reactive.
#   1c. Pure grammar modules MUST NOT depend on dowdiness/incr or dowdiness/loom_reactive.
#   2. seam MUST NOT import dowdiness/loom.
#      Keeps the CST model usable by packages above it.
#      Note: seam importing example packages (dowdiness/json etc.) is already
#      enforced at compile time — moon resolves it as a circular dependency.
#   3. diagnostic production code MUST depend only on MoonBit core packages.
#      Keeps structured diagnostics independent from Loom and parser policy.
#   4. diagnostic-pretty production code MUST depend exactly on diagnostic,
#      pretty, and moji. Keeps the optional adapter narrow and format-neutral.

set -euo pipefail

errors=0

ok()   { printf "  \033[32m✓\033[0m %s\n" "$*"; }
fail() { printf "  \033[31m✗\033[0m %s\n" "$*"; errors=$((errors + 1)); }

repo_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_root"

if [[ ! -f "README.md" || ! -d "core/loom" ]]; then
  echo "Repository root not found (expected README.md and core/loom/ in $repo_root)."
  exit 1
fi

echo "Dependency boundary check"
echo "-------------------------"
echo ""

# --- Rule 1: engine must not import projection ---
echo "Rule 1: engine packages must not import dowdiness/loom/projection"

ENGINE_PKGS=(
  "core/loom"
  "core/reactive"
)

for pkg in "${ENGINE_PKGS[@]}"; do
  pkg_file="$pkg/moon.pkg"
  if [[ ! -f "$pkg_file" ]]; then
    fail "$pkg_file not found — package layout changed, update this script"
    continue
  fi
  if grep -q '"dowdiness/loom/projection"' "$pkg_file"; then
    fail "$pkg_file imports dowdiness/loom/projection — this violates the engine/projection boundary rule"
  else
    ok "$pkg/moon.pkg: no projection import"
  fi
done

echo ""
echo "Rule 1b: dowdiness/loom must not depend on dowdiness/incr or dowdiness/loom_reactive"
if grep -qE '"dowdiness/(incr|loom_reactive)' "core/loom/moon.mod"; then
  fail "core/loom/moon.mod depends on dowdiness/incr or dowdiness/loom_reactive — reactive integration belongs in dowdiness/loom_reactive"
else
  ok "core/loom/moon.mod: no incr or loom_reactive dependency"
fi

LOOM_PKGS=$(find core/loom -name "moon.pkg" 2>/dev/null)
while IFS= read -r pkg_file; do
  if grep -qE '"dowdiness/(incr|loom_reactive)' "$pkg_file"; then
    fail "$pkg_file imports dowdiness/incr or dowdiness/loom_reactive"
  else
    ok "$pkg_file: no incr or loom_reactive import"
  fi
done <<< "$LOOM_PKGS"

echo ""
echo "Rule 1c: pure grammar modules must not depend on dowdiness/incr or dowdiness/loom_reactive"
PURE_GRAMMAR_MODS=(
  "grammars/css"
  "grammars/html"
  "grammars/json"
  "grammars/jsx"
  "grammars/markdown"
  "grammars/moonbit"
)
for mod in "${PURE_GRAMMAR_MODS[@]}"; do
  mod_file="$mod/moon.mod"
  if [[ ! -f "$mod_file" ]]; then
    fail "$mod_file not found — module layout changed, update this script"
    continue
  fi
  if grep -qE '"dowdiness/(incr|loom_reactive)' "$mod_file"; then
    fail "$mod_file depends on dowdiness/incr or dowdiness/loom_reactive — keep pure grammars reactive-free (put reactive integration tests in tests/reactive_integration)"
  else
    ok "$mod/moon.mod: no incr or loom_reactive dependency"
  fi
done

echo ""
echo "Rule 2: seam must not import dowdiness/loom"

# Find all moon.pkg files under seam/
SEAM_PKGS=$(find core/seam -name "moon.pkg" 2>/dev/null)
if [[ -z "$SEAM_PKGS" ]]; then
  fail "No moon.pkg files found under core/seam/ — check the path"
else
  while IFS= read -r pkg_file; do
    if grep -q '"dowdiness/loom' "$pkg_file"; then
      fail "$pkg_file imports a dowdiness/loom package — seam must not depend on loom"
    else
      ok "$pkg_file: no loom import"
    fi
  done <<< "$SEAM_PKGS"
fi

echo ""
echo "Rule 3: diagnostic production dependencies must be MoonBit core only"

if [[ ! -f "libs/diagnostic/core/moon.mod" || ! -f "libs/diagnostic/core/moon.pkg" ]]; then
  fail "libs/diagnostic/core manifests not found — package layout changed, update this script"
else
  if grep -q '^import[[:space:]]*{' libs/diagnostic/core/moon.mod; then
    fail "libs/diagnostic/core/moon.mod declares module dependencies — production must use MoonBit core only"
  else
    ok "libs/diagnostic/core/moon.mod: no external module dependencies"
  fi

  invalid_diagnostic_imports=$(grep -E '^[[:space:]]*"' libs/diagnostic/core/moon.pkg | grep -Ev '"moonbitlang/core/' || true)
  if [[ -n "$invalid_diagnostic_imports" ]]; then
    fail "libs/diagnostic/core/moon.pkg imports a non-core package: $invalid_diagnostic_imports"
  else
    ok "libs/diagnostic/core/moon.pkg: package imports are MoonBit core only"
  fi

  nested_diagnostic_packages=$(find libs/diagnostic/core -mindepth 2 -name moon.pkg -print)
  if [[ -n "$nested_diagnostic_packages" ]]; then
    fail "libs/diagnostic/core contains an unexpected nested package: $nested_diagnostic_packages"
  else
    ok "libs/diagnostic/core: no hidden nested production packages"
  fi
fi

echo ""
echo "Rule 4: diagnostic-pretty production dependencies are exactly diagnostic, pretty, and moji"

if [[ ! -f "libs/diagnostic/pretty/moon.mod" || ! -f "libs/diagnostic/pretty/moon.pkg" ]]; then
  fail "libs/diagnostic/pretty manifests not found — package layout changed, update this script"
else
  expected_pretty_deps=$(printf '%s\n' \
    'dowdiness/diagnostic' \
    'dowdiness/moji' \
    'dowdiness/pretty' | sort)
  actual_pretty_mod_deps=$(grep -oE '"dowdiness/[^"@]+@' libs/diagnostic/pretty/moon.mod | tr -d '"@' | sort)
  actual_pretty_pkg_deps=$(grep -oE '"dowdiness/[^" ]+"' libs/diagnostic/pretty/moon.pkg | tr -d '"' | sort)
  if [[ "$actual_pretty_mod_deps" == "$expected_pretty_deps" ]]; then
    ok "libs/diagnostic/pretty/moon.mod: exact adapter module dependencies"
  else
    fail "libs/diagnostic/pretty/moon.mod dependencies differ from diagnostic, moji, pretty"
  fi
  if [[ "$actual_pretty_pkg_deps" == "$expected_pretty_deps" ]]; then
    ok "libs/diagnostic/pretty/moon.pkg: exact adapter package imports"
  else
    fail "libs/diagnostic/pretty/moon.pkg imports differ from diagnostic, moji, pretty"
  fi
fi

echo ""
echo "-------------------------"
if [[ "$errors" -gt 0 ]]; then
  echo "  $errors error(s) found."
  exit 1
else
  echo "  All dependency boundary rules pass."
fi
