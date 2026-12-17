# CST Traversal Idioms

Loom exposes three ways to walk a CST. Picking the right one avoids accidental bugs with stale offsets or lost incremental caching.

| Goal | Use | Package |
|------|-----|---------|
| Source offsets, typed kinds, diagnostics, or local edits | **`SyntaxNode` direct queries** | `dowdiness/seam` |
| Incremental CST → AST lowering without offsets | **`CstFold[Ast]`** | `dowdiness/loom` |
| Offset-free structural checks or unparsing (rare) | **`CstElement` combinators** | `dowdiness/seam` |

Default to the first two.

## 1. `SyntaxNode` Direct Queries

Use `SyntaxNode` whenever you need absolute UTF-16 offsets, `parent()` links, or typed kind lookups (AST lowering with spans, diagnostics, rename, hover, highlighting):

```mbt nocheck
match node.token_of_kind(AtxHeadingMarkerToken) {
  Some(prefix) => handle_atx(prefix.start(), prefix.end())
  None => ()
}
```

Use `child_query(kind)` / `token_query(kind)` when you want cardinality errors (`ProjectionShapeError`) instead of silently skipping unexpected shapes.

## 2. `CstFold[Ast]`

Use `@loom.CstFold[Ast]` for CST → AST lowering that should skip unchanged subtrees across edits:

```mbt nocheck
let folder = @loom.CstFold(fn(node, recurse) {
  // Pattern-match node.kind(); call recurse(child) on child CstNodes
  ...
})
let ast = folder.fold(snap.syntax.cst_node())
let stats = folder.stats() // FoldStats { reused, recomputed }
```

The algebra receives `@seam.CstNode` instead of `@seam.SyntaxNode` on purpose. Because cache hits return the prior `Ast` verbatim without shifting offsets, the type system prevents the algebra from baking `node.start()` or `parent()` coordinates into a cached result.

If your output needs absolute source offsets, walk `SyntaxNode` directly (idiom 1).

## 3. `CstElement` Combinators

`CstElement` provides `each`, `iter`, `fold`, `transform`, `transform_fold`, and `map` over raw offset-free nodes (`RawKind`, no positions).

- `each` / `iter` are handy for quick structural searches in tests.
- Avoid `fold` / `transform` for AST lowering or memoized attributes: `CstFold` already handles incremental caching cleanly.

See [Seam Two-Tree Model](../architecture/seam-model.md) for the underlying green/red tree split.
