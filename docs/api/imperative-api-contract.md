# `@loom.Parser` API Contract

`@loom.Parser` is Loom's imperative incremental parser. It retains the previous token stream and green CST across edits so unchanged subtrees are reused without a reactive runtime.

For exact generated signatures, see [`core/loom/pkg.generated.mbti`](../../core/loom/pkg.generated.mbti).

## Basic Usage

```mbt nocheck
let source_id = @diagnostic.SourceId("editor.src")
let parser = @loom.Parser("(x) => x", language, source_id~)

let snap1 = parser.apply_changes(changes)     // incremental edit
let snap2 = parser.replace_source("(z) => z")  // full reparse
let latest = parser.snapshot()                // read without reparsing
```

## Public API

| Method | Behavior |
|--------|----------|
| `Parser::Parser(source, language, source_id~)` | Runs the initial parse under `source_id` (defaults to `"<input>"`) and stores the resulting state. |
| `Parser::apply_changes(changes)` | Validates `changes` against the current source length, re-lexes the damaged span, reuses untouched `CstNode` subtrees, and returns a new `ParseSnapshot`. Raises `SourceMismatch` without mutating state if the change set does not match. |
| `Parser::replace_source(source)` | Discards incremental reuse state and performs a full parse under the same `source_id`, advancing `revision`. |
| `Parser::snapshot()` | Returns the latest `ParseSnapshot` without running the parser. |
| `Parser::source_id()` | Returns the stable `SourceId` supplied at construction. |

## Invariants

- **Atomic snapshot updates**: every `ParseSnapshot` pairs one `source_id`, `source`, `syntax : @seam.SyntaxNode`, `diagnostics : DiagnosticSet`, `reuse_count`, and `revision`. Readers never mix state from different revisions.
- **No mutation on `SourceMismatch`**: if `apply_changes` rejects a `ChangeSet`, the previous source, tree, diagnostics, and revision stay intact.
- **Recovery over failure**: malformed language syntax still returns a recovered `ParseSnapshot` with structured diagnostics.
- **Stable source identity**: keep the same `SourceId` across edits and `replace_source` calls for the same document. Create a new `Parser` when switching documents.
- **Private internals**: token buffers, reuse cursors, and CST caches are private.

## Pairing with `CstFold`

When you want memoized AST construction without `dowdiness/incr`, fold `snap.syntax.cst_node()` through `@loom.CstFold[Ast]`. Reused green subtrees hit the fold cache and skip recomputation.

For reactive derived views and `keep_last_good`, use `@reactive.ReactiveParser` instead. See [Choosing a Parser](choosing-a-parser.md).
