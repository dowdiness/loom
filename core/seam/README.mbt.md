# `dowdiness/seam`

`dowdiness/seam` stores lossless concrete syntax trees (CSTs) without tying them to any specific language.

It separates structure from position into two layers:

- **`CstNode` (green tree)**: immutable, offset-free nodes that can be shared across edits even when earlier text shifts.
- **`SyntaxNode` (red view)**: lightweight positioned views built on demand to query UTF-16 offsets and parent links.

## Basic Usage

Build a green tree with `TreeBuilder`, then wrap the root in `SyntaxNode` when you need positions:

```mbt check
///|
test "seam basic usage" {
  let root_kind = @seam.RawKind(0)
  let expr_kind = @seam.RawKind(1)
  let ident_kind = @seam.RawKind(2)
  let whitespace = @seam.RawKind(3)
  let error_node = @seam.RawKind(4)

  let policy = @seam.SyntaxPolicy(trivia_kinds=[whitespace], error_kinds=[
    error_node,
  ])
  let builder = @seam.TreeBuilder(root_kind, policy~)
  builder.node(expr_kind, () => builder.token(ident_kind, "x"))

  let cst = builder.finish()
  let syntax = @seam.SyntaxNode(cst)
  assert_eq(syntax.node_at(0).map(n => n.kind()), Some(expr_kind))
  assert_eq(syntax.text(), "x")
}
```

## When You Need More

- **Sharing repeated tokens or subtrees**: pass `interning=@seam.Interning::Tokens(@seam.TokenInterner())` or `Interning::Full(...)` to `TreeBuilder`.
- **Incremental reuse**: call `builder.reuse_node(existing_cst)` to splice an unchanged `CstNode` in $O(1)$.
- **Validated CST lowering**: use `syntax.query_children(kind)` / `query_tokens(kind)` (`ElementQuery`) to enforce exact child cardinality (`expect_one`, `expect_optional`, `expect_many`, `expect_none`), or `syntax.split_by(sep)` for separator-delimited lists.

## Migration Guide (Token & Walk Traversal)

The token traversal APIs are unified across both `CstNode` and `SyntaxNode`:

| Previous API | New API | Note |
|---|---|---|
| `node.tokens()` | `node.direct_tokens()` | **Semantic change:** `tokens()` now walks the entire subtree |
| `node.all_tokens()` | `node.tokens()` | `SyntaxNode` also accepts optional half-open UTF-16 bounds: `syntax.tokens(start?, end?)` |
| `root.walk(visitor)` | `root.walk(visitor, start?, end?)` | Optional range pruning; `enter_node` and `visit_token` return `WalkControl` |

## Guides

- [Seam Two-Tree Model](../../docs/architecture/seam-model.md) — invariants, syntax policies, and backing spans vs. structural offsets
- [CST Traversal Idioms](../../docs/guides/cst-traversal-idioms.md) — choosing between `SyntaxNode`, `SyntaxVisitor`, and `CstElement`
- [`pkg.generated.mbti`](pkg.generated.mbti) — generated public signatures
