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
# From core/reactive/
moon test -p dowdiness/loom_reactive

# From grammars/lambda/
moon test -p dowdiness/lambda
moon test -p dowdiness/lambda -f cst_tree_test.mbt
```

## Package Map

**Monorepo** — no root `moon.mod.json`. Modules are grouped in dependency DAG order (`libs/` ← `core/` ← `grammars/` / `examples/` / `packages/`):

- **`libs/`** — parser-independent supporting libraries:
  - `libs/moji/` (`dowdiness/moji`): UAX #29 grapheme cluster + word boundary segmentation, UTF-16 indexed
  - `libs/pretty/` (`dowdiness/pretty`): Wadler-Lindig pretty-printer
  - `libs/viz/` (`dowdiness/loom_viz`): standalone DOT graph renderer (`DotNode` trait)
  - `libs/diagnostic/core/` (`dowdiness/diagnostic`), `libs/diagnostic/moji/` (`dowdiness/diagnostic_moji`), `libs/diagnostic/pretty/` (`dowdiness/diagnostic_pretty`), `libs/diagnostic/text_change/` (`dowdiness/diagnostic_text_change`)
- **`core/`** — Loom parser engine & CST primitives:
  - `core/seam/` (`dowdiness/seam`): language-agnostic lossless CST (`CstNode`, `SyntaxNode`, `SyntaxPolicy`, `TreeExportSpec`, `FlatTree`)
  - `core/loom/` (`dowdiness/loom`): parser framework (`core/loom/` root, `core/loom/projection/`, `core/loom/testing/`, no `dowdiness/incr` dependency)
  - `core/reactive/` (`dowdiness/loom_reactive`): reactive parser integration (`@loom_reactive.Parser`, `Draft`, `LastGood`, `EditHistory`) built on `dowdiness/incr`
- **`tools/`** — developer tooling:
  - `tools/loomgen/` (`dowdiness/loomgen`): code generator for `#loom.*` annotated grammars
- **`packages/`** — editor integration packages:
  - `packages/codemirror/` (`@dowdiness/loom-codemirror`): CodeMirror 6 / `@lezer/common` bridge (`FlatTreeCursor`, `parseMixed`, `lint`, `utf16`)
- **`grammars/`** — language parser grammars (`lambda`, `markdown`, `json`, `moonbit`, `css`, `html`, `jsx`)
- **`examples/`** — application & integration examples (`json-settings`, `graph-dsl`, `codemirror-json`)
- **`tests/`** — consumer fixtures (`tests/fixtures/diagnostic_consumer`, `tests/fixtures/diagnostic_pretty_consumer`) and cross-grammar tests (`tests/reactive_integration`: reactive integration, incremental/full parse parity)
- **`vendor/`** — external git submodules (`vendor/incr`, `vendor/egraph`, `vendor/egglog`)

## Architecture

**Layered parser & reactive pipeline:** `@loom.Parser` owns the incremental parse session (`apply_changes`, `draft_changes`, `replace_source`, `snapshot`) without depending on `dowdiness/incr`. `@loom_reactive.Parser` in `core/reactive/` layers `@cells.Input` / `@cells.Derived` cells (`source`, `syntax_tree`, `diagnostics`, `state`), `Draft` staging with `O(1)` commit promotion, and `keep_last_good` semantic attachment on top.

**CST traversal primitives (`core/seam/cst_traverse.mbt`; see `docs/performance/2026-03-30-cst-traversal-tiers.md`):** closure methods `transform`, `fold`, `transform_fold`, `each`, `iter`, `map`, plus `token_count`. ROADMAP tracks deferred extensions (`#59`, `#60`, `children_iter`). **Do not claim "no CST traversal abstraction exists" — it does.**

**Two-tree model & coordinate-frame purity:** `CstNode` (immutable, 0-relative, position-independent, structurally shareable) + `SyntaxNode` (ephemeral positioned facade). `core/seam` and `core/loom` stay strictly 0-relative; host-document projection lives in `libs/diagnostic` (`TextProjection`, `OffsetProjection`, `Diagnostic::project`).

**Incremental lexer & rollback soundness:** `LexCursor` tracks read extents with sparse `extra_lookaheads` and `O(log k)` rewind. `RawEvent::WrapStart` enables rollback without losing prior `forward_parent` links, `Recover` unwinds preserve consumed tokens as diagnostic-marked partial nodes, and `last_completed_marker_id` enforces `wrap()` boundary validity in `O(1)` with zero allocation.

**Validated CST subtree reuse:** `ReuseCursor` protocol (kind + leading token context + trailing token context + no damage overlap). This is structural reuse, not stable parser-owned token/subtree identity. `O(depth)` per lookup via stateful frame stack.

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
- `TokenStage` memo: removed 2026-02-27, reintroduced 2026-03-15, removed again in Stage 6 (2026-04-17) — neither `@loom.Parser` nor `@loom_reactive.Parser` uses it
- `ReuseCursor` uses trailing-context check (Option B) to prevent false reuse
- `SyntaxContext[T, K, S, N]` is generic over token, syntax kind, parser state, and node key — grammars plug in via `Language[T, K]` and `@seam.SyntaxPolicy`
- CST traversal lives in `core/seam/cst_traverse.mbt` — check there before proposing new traversal work

## Constructor Conventions

All primary constructors MUST use MoonBit custom constructors (`fn Type::Type(...) -> Type`, called as `Type(...)`) rather than `fn Type::new(...) -> Type` (or a descriptive named factory such as `with_parent` / `from_offsets` for secondary constructors).

- **CI guard:** `python3 scripts/check-constructor-ratchet.py` enforces strictly zero `fn Type::new(...)` definitions across the repository (no legacy allowlist).
- **Compatibility aliases:** Where external compatibility is ever required, attach `#alias(new, deprecated="Use Type(...) instead")` to the `Type::Type` custom constructor (permitted by the guard) rather than defining `fn Type::new(...)`.
