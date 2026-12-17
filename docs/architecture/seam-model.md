# Seam Two-Tree Model

Storing absolute source offsets inside every syntax tree node makes cursor queries trivial, and it makes incremental reuse nearly impossible. Insert one character at offset 0 and every offset in the tree becomes stale, forcing a full-tree clone even when 99% of the file is untouched.

`dowdiness/seam` resolves that trade-off with a two-tree representation modeled after `rowan`: an immutable, offset-free **green tree** for sharing, and an ephemeral, positioned **red tree** for navigation.

| Layer | Types | Stores | Lifetime |
|-------|-------|--------|----------|
| Green | `@seam.CstNode`, `@seam.CstToken`, `@seam.CstElement` | `RawKind`, `text_len`, `token_count`, `has_any_error`, hash, children | Shared across revisions |
| Red | `@seam.SyntaxNode`, `@seam.SyntaxToken`, `@seam.SyntaxElement` | Green node + absolute UTF-16 `offset` + optional `parent` | Created on demand |

## Green Trees (`CstNode` and `CstToken`)

A `@seam.CstNode` records only intrinsic properties of its subtree:

- **`kind()`**: a `@seam.RawKind(Int32)` chosen by the grammar.
- **`text_len()`**: total UTF-16 code-unit length of all descendant tokens (including trivia).
- **`token_count()`**: count of non-trivia tokens in the subtree, classified by the node's `@seam.CstMetadataPolicy`.
- **`has_any_error()`**: whether any descendant has the policy's error or incomplete kind.
- **Structural equality and hashing**: `Eq` and `Hash` compare policy domain, `kind`, and children recursively, with a cached hash for fast rejection. Two nodes with identical structure and token text compare equal regardless of where they appeared in the file.

For nodes with more than eight direct children, `CstNode` caches a cumulative array of child end offsets. That keeps `locate_child`, `SyntaxNode::find_at`, and `SyntaxNode::token_at_offset` at $O(\log B)$ instead of scanning siblings linearly, without changing the visible tree shape.

### Source-Backed vs. Synthetic Tokens

Every `@seam.CstToken` carries a `RawKind` and a `StringView` slice, plus provenance:

- **Source-backed tokens** come from the input string. `tok.is_source_backed()` is `true`, and `start_offset()` / `end_offset()` name its slice inside the backing source buffer.
- **Synthetic zero-width tokens** are created via `TreeBuilder::synthetic_zero_width_token` when the parser recovers from a missing token. `tok.is_source_backed()` is `false`, distinguishing recovery placeholders from real zero-width lexer tokens (such as automatic semicolon insertion).

Notice a subtle consequence of interning: if `Interning::Tokens` deduplicates two occurrences of `";"` into one `CstToken`, its `start_offset()` points to whichever occurrence was interned first, not to the second occurrence's position in the document. Always use `SyntaxNode::start()` / `end()` or `SyntaxToken::start()` / `end()` for document positions.

## Constructing Trees with `TreeBuilder`

Green trees are constructed bottom-up via `@seam.TreeBuilder`:

```mbt nocheck
let policy = @seam.CstMetadataPolicy(
  [WHITESPACE],
  error_kind=Some(ERROR_NODE),
)
let builder = @seam.TreeBuilder(
  SOURCE_FILE,
  policy~,
  interning=@seam.Interning::Tokens(@seam.Interner()),
)
builder.start_node(LET_STMT)
builder.token(LET_KW, "let")
builder.token(WHITESPACE, " ")
builder.token(IDENT, "x")
builder.finish_node()
let cst = builder.finish()
```

Three operations cover all construction patterns:

- `start_node(kind)` / `finish_node()` open and close a node frame. Unbalanced calls raise `@seam.TreeBuilderError::UnbalancedFinish` or `UnbalancedStart`.
- `token(kind, slice)` appends a leaf token (interned if `Interning::Tokens` or `Interning::Full` is active); `synthetic_zero_width_token(kind)` appends a non-source-backed placeholder.
- `reuse_node(existing)` attaches an already-built `CstNode` in $O(1)$. If `existing` was built under an incompatible `CstMetadataPolicy`, `reuse_node` raises `@seam.TreeBuilderError::ReusePolicyMismatch` before mutating the builder or interner.

`CstMetadataPolicy` is checked by value semantics (the unordered set of trivia kinds plus the error and incomplete kinds), not by object identity. Two independently constructed policies with the same sets belong to the same metadata domain.

## Positioned Views (`SyntaxNode` and `SyntaxToken`)

Wrapping a green root in `@seam.SyntaxNode(cst)` anchors it at UTF-16 offset `0`:

```mbt nocheck
let syntax = @seam.SyntaxNode(cst)
let full_start = syntax.start()
let full_end = syntax.end()
let (tight_start, tight_end) = syntax.tight_span(trivia_kind=Some(WHITESPACE))

for child in syntax.children() {
  // child.start(), child.end(), child.kind(), child.parent()
}
```

Child offsets are computed lazily as you iterate by summing each preceding element's `text_len()`. `SyntaxNode` values are cheap to create and discard; do not cache them across edits.

### Cursor Lookups and Shape Queries

Common editor queries live directly on `SyntaxNode`:

- `find_at(offset)` / `find_at_checked(offset)` descends to the tightest `SyntaxNode` covering `offset`.
- `token_at_offset(offset)` returns `@seam.TokenAtOffset`: `None`, `Single(tok)`, or `Between(left, right)` when the cursor sits directly on a token boundary.
- `child_query(kind)` / `token_query(kind)` returns an `@seam.ElementQuery` with `required`, `optional`, `required_many`, and `expect_none`, raising `@seam.ProjectionShapeError` with exact node kinds and offsets if the CST shape deviates from what a lowering pass expects.
- `element_groups_by(separator_kind, trivia_kind?)` splits a delimited list into `N + 1` `@seam.ElementGroup` slots around `N` separators, preserving empty slots for diagnostics and recovery.

## Language Independence

`seam` contains no grammar logic, no lexer, and no knowledge of what any `RawKind` integer means. A language binds its enum to `seam` by implementing `@seam.ToRawKind` (and optionally `@seam.FromRawKind`), keeping the CST layer reusable across every grammar in the workspace.
