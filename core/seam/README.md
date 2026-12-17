# `dowdiness/seam`

`dowdiness/seam` stores lossless concrete syntax trees (CSTs) without tying them to any specific language.

It separates structure from position into two layers:

- **`CstNode` (green tree)**: immutable, offset-free nodes that can be shared across edits even when earlier text shifts.
- **`SyntaxNode` (red view)**: lightweight positioned views built on demand to query UTF-16 offsets and parent links.

## Basic Usage

Build a green tree with `TreeBuilder`, then wrap the root in `SyntaxNode` when you need positions:

```mbt nocheck
let policy = @seam.CstMetadataPolicy([WHITESPACE], error_kind=Some(ERROR_NODE))
let builder = @seam.TreeBuilder(ROOT_KIND, policy~)

builder.start_node(EXPR_KIND)
builder.token(IDENT_KIND, "x")
builder.finish_node()

let cst : @seam.CstNode = builder.finish()
let syntax = @seam.SyntaxNode(cst)
let at_cursor = syntax.find_at(0)
```

## When You Need More

- **Sharing repeated tokens or subtrees**: pass `interning=@seam.Interning::Tokens(@seam.Interner())` or `Interning::Full(...)` to `TreeBuilder`.
- **Incremental reuse**: call `builder.reuse_node(existing_cst)` to splice an unchanged `CstNode` in $O(1)$.
- **Validated CST lowering**: use `syntax.child_query(kind)` / `token_query(kind)` (`ElementQuery`) to enforce exact child cardinality, or `syntax.element_groups_by(sep)` for separator-delimited lists.

## Guides

- [Seam Two-Tree Model](../../docs/architecture/seam-model.md) — invariants, metadata domains, and backing spans vs. structural offsets
- [CST Traversal Idioms](../../docs/api/cst-traversal-idioms.md) — choosing between `SyntaxNode`, `CstFold`, and `CstElement`
- [`pkg.generated.mbti`](pkg.generated.mbti) — generated public signatures
