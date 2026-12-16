# CLAUDE.md

Guidance for Claude Code when working in this repository.

@~/.claude/moonbit-base.md

## Commands

The repo-root `moon.work` makes every module a workspace member — read it for
the current member list. `moon test` / `moon check` run from **any** member
directory cover the whole workspace, not just that module:

```bash
moon check && moon test    # entire workspace, from any member directory
```

Scope to a single module's packages with `-p` (see "Run a single package or
file" below). Do not quote test counts from memory — run the command.

Before every commit (in the module you edited):
```bash
moon info && moon fmt   # regenerate .mbti interfaces + format
```

Validate docs hierarchy from repo root:
```bash
bash scripts/check-docs.sh
```

Benchmarks (always `--release`):
```bash
cd grammars/lambda && moon bench --release
```

Run a single package or file:
```bash
# From core/loom/
moon test -p dowdiness/loom
moon test -p dowdiness/loom/reactive

# From grammars/lambda/
moon test -p dowdiness/lambda
moon test -p dowdiness/lambda -f cst_tree_test.mbt
```

## Package Map

**Monorepo** — no root `moon.mod.json`. Modules are grouped by architectural layer:

- **`core/`** — parser engine & CST primitives:
  - `core/loom/` (`dowdiness/loom`): parser framework (`core/loom/` root, `core/loom/projection/`, `core/loom/reactive/`, `core/loom/testing/`)
  - `core/seam/` (`dowdiness/seam`): language-agnostic CST (`CstNode`, `SyntaxNode`)
  - `core/text-change/` (`dowdiness/text_change`): pure contiguous text-change utilities (deps: `dowdiness/moji`)
- **`libs/`** — reusable supporting libraries:
  - `libs/diagnostic/core/` (`dowdiness/diagnostic`), `libs/diagnostic/moji/` (`dowdiness/diagnostic_moji`), `libs/diagnostic/pretty/` (`dowdiness/diagnostic_pretty`)
  - `libs/moji/` (`dowdiness/moji`): UAX #29 grapheme cluster + word boundary segmentation, UTF-16 indexed
  - `libs/pretty/` (`dowdiness/pretty`): Wadler-Lindig pretty-printer
  - `libs/viz/` (`dowdiness/loom_viz`): standalone DOT graph renderer (`DotNode` trait)
- **`tools/`** — developer tooling:
  - `tools/loomgen/` (`dowdiness/loomgen`): code generator for `#loom.*` annotated grammars
- **`grammars/`** — first-class reference grammars:
  - `grammars/lambda/` (`dowdiness/lambda`): lambda calculus reference grammar (`src/token/`, `src/syntax/`, `src/lexer/`, `src/ast/`, `src/`, `src/benchmarks/`)
  - `grammars/json/` (`dowdiness/json`), `grammars/markdown/` (`dowdiness/markdown`), `grammars/moonbit/` (`dowdiness/moonbit`)
- **`examples/`** — focused feature demonstrations (`css`, `html`, `jsx`, `json-settings`, `graph-dsl`)
- **`tests/fixtures/`** — integration test consumer fixtures (`diagnostic_consumer`, `diagnostic_pretty_consumer`)
- **`vendor/`** — external git submodules (`vendor/incr`, `vendor/egraph`, `vendor/egglog`)

## Architecture

**Unified pipeline (post Stage 6, 2026-04-17):** `Parser[Ast]` wraps `ImperativeParser` and publishes source + syntax + AST + diagnostics as `@incr.Input` / `@incr.Derived` cells. `ReactiveParser` was removed in commit d85d5ff; prior ADRs about `TokenStage` (2026-02-27, 2026-03-15) and the two-parser design (2026-03-02) are superseded by `docs/decisions/2026-04-17-unified-parser-proposal.md`.

**CST traversal primitives (`core/seam/cst_traverse.mbt`; see `docs/performance/2026-03-30-cst-traversal-tiers.md`):** closure methods `transform`, `fold`, `transform_fold`, `each`, `iter`, `map`, plus `token_count`. ROADMAP #59/#60 cover remaining extensions. **Do not claim "no CST traversal abstraction exists" — it does.**

**Two-tree model:** `CstNode` (immutable, position-independent, structurally shareable) +
`SyntaxNode` (ephemeral positioned facade). All callers use `SyntaxNode`; `.cst` is private.

**Edit protocol:** `Edit { start, old_len, new_len }` — lengths not endpoints.
`pub trait Editable { start/old_len/new_len }` implemented by `Edit`.
`TextDelta (Retain|Insert|Delete)` → `.to_edits()` → `[Edit]` (planned).

**Validated CST subtree reuse:** `ReuseCursor` protocol (kind + leading token
context + trailing token context + no damage overlap). Parser-owned edit paths
construct it with `ReuseCursor::new_with_edit`; raw-coordinate
`ReuseCursor::new` is a low-level escape hatch for tests/infrastructure. This is
structural reuse, not stable parser-owned token/subtree identity. O(depth) per
lookup via stateful frame stack.

Full architecture: `docs/architecture/` | Design decisions: `docs/decisions/`

## Docs Rules

**Where files belong:**

| Type | Location |
|------|----------|
| Active / future plan | `docs/plans/` |
| Completed plan | `docs/archive/completed-phases/` |
| Architecture explanation | `docs/architecture/` |
| API reference | `docs/api/` |
| Correctness / testing | `docs/correctness/` |
| Benchmarks / performance | `docs/performance/` |
| Stale status docs, research notes | `docs/archive/` |
| Top-level navigation | `README.md` (≤60 lines) · `ROADMAP.md` (≤450 lines) |

**Three rules:**

1. **Navigation stays current.** Any commit that adds, moves, or removes a `.md` file
   must update `docs/README.md` in the same commit. The index is the entry point for
   AI agents — an unlisted file is effectively invisible.

2. **Archive on completion.** When a plan's last task is done:
   - Add `**Status:** Complete` near the top of the plan file
   - Add a `Decision record:` note:
     - link a new/updated ADR for major plan closures
     - or write `No ADR needed:` with a short reason for mechanical archival
   - `git mv docs/plans/<plan>.md docs/archive/completed-phases/<plan>.md`
   - Update `docs/README.md` (move entry from Active Plans → Archive)
   - `bash scripts/check-docs.sh` should show no warnings before committing
   Do this in the same commit that marks the plan complete, not later.

3. **Follow the agent docs protocol.** For ADR thresholds and closure workflow,
   read `docs/development/agent-docs-protocol.md`.

4. **Top-level docs stay slim.** `README.md` and `ROADMAP.md` are summaries with links,
   not detail documents. Extract any section >20 lines into a sub-doc and link to it.

## Key Design Decisions

- `Edit` stores lengths (`old_len`, `new_len`), not endpoints — matches Loro/Quill/diamond-types
- `TokenStage` memo: removed 2026-02-27, reintroduced 2026-03-15, removed again as part of Stage 6 ReactiveParser deletion 2026-04-17 — the unified `Parser[Ast]` does not use it
- `ReuseCursor` uses trailing-context check (Option B) to prevent false reuse
- `ParserContext` is generic `[T, K]` — any grammar can plug in via `LanguageSpec`
- CST traversal lives in `core/seam/cst_traverse.mbt` — check there before proposing new traversal work

## Constructor Conventions

All primary constructors MUST use MoonBit custom constructors (`fn Type::Type(...) -> Type`, called as `Type(...)`) rather than `fn Type::new(...) -> Type` (or a descriptive named factory such as `with_parent` / `from_offsets` for secondary constructors).

- **CI guard:** `python3 scripts/check-constructor-ratchet.py` enforces strictly zero `fn Type::new(...)` definitions across the repository (no legacy allowlist).
- **Compatibility aliases:** Where external compatibility is ever required, attach `#alias(new, deprecated="Use Type(...) instead")` to the `Type::Type` custom constructor (permitted by the guard) rather than defining `fn Type::new(...)`.
