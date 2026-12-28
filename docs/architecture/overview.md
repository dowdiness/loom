# Architecture Overview

Loom is an incremental, lossless parser workspace organized into three core layers. Dependencies flow strictly downward so lower packages stay small and reusable.

1. **CST storage (`core/seam`)**: immutable, offset-free syntax trees and positioned views.
2. **Parser engine (`core/loom`)**: edit-aware lexing, subtree reuse, error recovery, and reactive caching.
3. **Grammars and apps (`grammars/`, `examples/`)**: concrete languages built on `Language[T, K]`.

Small standalone libraries (`libs/` and `vendor/incr`) sit underneath to provide diagnostics, text edits, Unicode segmentation, pretty-printing, and reactive cells.

## How the Layers Fit Together

### 1. CST Storage (`core/seam`)

Storing absolute offsets inside tree nodes breaks sharing whenever earlier text changes. `seam` splits the tree into offset-free green nodes (`@seam.CstNode`) and on-demand positioned views (`@seam.SyntaxNode`). Unchanged subtrees survive edits without copying.

### 2. Incremental Engine (`core/loom`)

A language provides one `@loom.Language[T, K]` combining a `@loom.Lexer[T]` and a parse function over `@loom.SyntaxContext[T, K, S, N]`. From that definition, Loom runs edit-aware lexing, $O(1)$ subtree reuse, and error recovery, returning a coherent `@loom.ParseSnapshot`.

Two optional subpackages sit on top of the engine:

- `dowdiness/loom_reactive`: `@loom_reactive.Parser` connects `Parser` to `dowdiness/incr` so downstream analyses skip work when structural `Eq` holds, and `keep_last_good` retains a last-good model during syntax errors, re-analyzing on every edit.
- `dowdiness/loom/projection`: `IdentityBaseline[Id]` preserves stable IDs on projected leaves across edits.

### 3. Grammars (`grammars/`) and Examples (`examples/`)

Each grammar demonstrates a different Loom capability, from simple stateless lexing (`json`, `lambda`) to chunked stateful lexing (`markdown`), external batch lexers (`moonbit`), and truncation recovery (`jsx`).

## Verification Boundaries

- `scripts/check-deps.sh` enforces downward-only imports across all modules.
- `@testing.assert_changes_match_full_parse` verifies that incremental parses match full reparses in both CST and diagnostics, and checks the full reparse with `@testing.assert_snapshot_covers_source`.

## Workspace Reference

```
grammars/  lambda, json, markdown, moonbit, css, html, jsx
examples/  json-settings, graph-dsl
tools/     loomgen
   │
   ▼
core/      loom (engine, reactive, projection, testing) → seam (CST)
   │
   ▼
libs/      diagnostic/{core,moji,pretty}, text-change, moji, pretty, viz
vendor/    incr
```

## Next Steps

- [Parse Pipeline](pipeline.md) — trace one edit from `ChangeSet` to `ParseSnapshot`
- [Seam Two-Tree Model](seam-model.md) — green/red tree invariants and edge cases
- [Generic Parser Core](generic-parser.md) — writing a `Language[T, K]`
- [Choosing a Parser](../api/choosing-a-parser.md) — `parse_once` vs. `Parser` vs. `@loom_reactive.Parser`
