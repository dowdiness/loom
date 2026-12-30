# Architecture Overview

Loom is an incremental, lossless parser workspace organized into three core layers. Dependencies flow strictly downward so lower packages stay small and reusable.

1. **CST storage (`core/seam`)**: immutable, 0-relative syntax trees, `SyntaxPolicy`, `TreeExportSpec`, and positioned views.
2. **Parser engine (`core/loom`) and reactive layer (`core/reactive`)**: edit-aware lexing (`LexCursor`), subtree reuse, lossless error recovery, and incremental `@cells` caching (`Draft` / `LastGood`).
3. **Grammars, examples, and editor bridges (`grammars/`, `examples/`, `packages/`)**: concrete languages built on `Language[T, K]` and CodeMirror 6 integration (`@dowdiness/loom-codemirror`).

Small standalone libraries (`libs/` and `vendor/incr`) sit underneath to provide diagnostics (`TextProjection`, `OffsetProjection`), text edits, Unicode segmentation, pretty-printing, and reactive cells.

## How the Layers Fit Together

### 1. CST Storage (`core/seam`)

Storing absolute offsets inside tree nodes breaks sharing whenever earlier text changes. `seam` splits the tree into offset-free, 0-relative green nodes (`@seam.CstNode`) and on-demand positioned views (`@seam.SyntaxNode`). Unchanged subtrees survive edits without copying. `TreeExportSpec` and `FlatTree` export 0-relative CSTs to editor parse trees (such as Lezer / CodeMirror 6).

### 2. Incremental Engine (`core/loom`) & Reactive Layer (`core/reactive`)

A language provides one `@loom.Language[T, K]` combining a `@loom.Lexer[T]` and a parse function over `@loom.SyntaxContext[T, K, S, N]` with `@seam.SyntaxPolicy`. From that definition, Loom runs edit-aware lexing, $O(1)$ subtree reuse, and lossless error recovery, returning a coherent `@loom.ParseSnapshot`.

Optional layers sit on top of the engine:

- `dowdiness/loom_reactive` (`core/reactive/`): `@loom_reactive.Parser` connects `@loom.Parser` to `dowdiness/incr` so downstream analyses skip work when structural `Eq` holds, supports `Draft` staging with `O(1)` commit promotion, and `keep_last_good` retains a last-good model during syntax errors.
- `dowdiness/loom/projection`: `IdentityBaseline[Id]` preserves stable IDs on projected leaves across edits.

### 3. Grammars (`grammars/`), Examples (`examples/`), and Editor Bridges (`packages/`)

Each grammar demonstrates a different Loom capability, from simple stateless lexing (`json`, `lambda`) to chunked stateful lexing (`markdown`), external batch lexers (`moonbit`), and truncation recovery (`jsx`). `packages/codemirror` (`@dowdiness/loom-codemirror`) bridges `FlatTree` buffers into CodeMirror 6 and `@lezer/common` (including `parseMixed`), demonstrated end-to-end by `examples/codemirror-json`.

## Verification Boundaries

- `scripts/check-deps.sh` enforces downward-only imports across all modules.
- `@testing.assert_changes_match_full_parse` verifies that incremental parses match full reparses in both CST and diagnostics, and checks the full reparse with `@testing.assert_snapshot_covers_source`.

## Workspace Reference

```
packages/  codemirror (@dowdiness/loom-codemirror)
examples/  json-settings, graph-dsl, codemirror-json
grammars/  lambda, json, markdown, moonbit, css, html, jsx
tools/     loomgen
   │
   ▼
core/      reactive (dowdiness/loom_reactive) → loom (engine, projection, testing) → seam (CST, SyntaxPolicy, TreeExportSpec)
   │
   ▼
libs/      diagnostic/{core,moji,pretty,text_change}, moji, pretty, viz
vendor/    incr
```

## Next Steps

- [Parse Pipeline](pipeline.md) — trace one edit from `ChangeSet` to `ParseSnapshot`
- [Seam Two-Tree Model](seam-model.md) — green/red tree invariants and edge cases
- [Generic Parser Core](../guides/writing-a-grammar.md) — writing a `Language[T, K]`
- [Choosing a Parser](../guides/choosing-a-parser.md) — `parse_once` vs. `@loom.Parser` vs. `@loom_reactive.Parser`

## Scope & Non-Goals

- **Unambiguous incremental grammars**: Hand-written recursive descent over `SyntaxContext` is the production path; `tools/loomgen` stays scoped to mechanical code generation (`SyntaxKind::all_kinds()`, typed views, export specs). GLR/Earley generalized parsing is out of scope.
- **No speculative CST traits**: New traversal traits require a concrete consumer with a measured performance wall.
- **No built-in LSP or evaluator**: Language servers, type checkers, and evaluators sit downstream over typed `SyntaxNode` views, `core/reactive`, and `libs/diagnostic`.

## References

- **Red-Green CSTs**: [Roslyn's Red-Green Trees](https://ericlippert.com/2012/06/08/red-green-trees/) · [rust-analyzer Architecture](https://github.com/rust-lang/rust-analyzer/blob/master/docs/dev/syntax.md) · [swift-syntax](https://github.com/apple/swift-syntax)
- **Incremental Parsing**: Wagner & Graham (1998) [Efficient and Flexible Incremental Parsing](https://harmonia.cs.berkeley.edu/papers/twagner-parsing.pdf) · [Lezer](https://lezer.codemirror.net/) · [Tree-sitter](https://tree-sitter.github.io/)
- **Error Recovery**: [Error Recovery in Recursive Descent Parsers](https://www.cs.tufts.edu/~nr/cs257/archive/donn-seeley/repair.pdf)
- **CRDT & Collaborative Editing**: [eg-walker](https://arxiv.org/abs/2409.14252) · [diamond-types](https://github.com/josephg/diamond-types) · [Loro](https://loro.dev)
