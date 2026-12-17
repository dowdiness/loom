# Seam Two-Tree Model

If syntax nodes store absolute offsets, inserting one character at offset 0 invalidates every node in the file. `dowdiness/seam` avoids that rebuild by splitting the CST into an offset-free green tree and a positioned red view, following `rowan`.

| Layer | Types | Stores | Lifetime |
|-------|-------|--------|----------|
| Green | `@seam.CstNode`, `@seam.CstToken`, `@seam.CstElement` | `RawKind`, `text_len`, `token_count`, `has_any_error`, hash, children | Shared across revisions |
| Red | `@seam.SyntaxNode`, `@seam.SyntaxToken`, `@seam.SyntaxElement` | Green node + absolute UTF-16 `offset` + `parent` | Created on demand |

## Green Tree Invariants

A `@seam.CstNode` caches four facts at construction time:

- `kind()` — a `@seam.RawKind(Int32)` chosen by the grammar.
- `text_len()` — total UTF-16 length of all descendant tokens, including trivia.
- `token_count()` — count of non-trivia tokens in the subtree.
- `has_any_error()` — whether any descendant carries the error or incomplete kind.

Structural `Eq` and `Hash` compare policy domain, `kind`, and children. Two subtrees with identical tokens compare equal even if they came from different positions or buffers.

When a node has more than eight direct children, `CstNode` caches cumulative child end offsets. That keeps `locate_child`, `SyntaxNode::find_at`, and `SyntaxNode::token_at_offset` at $O(\log B)$ instead of a linear scan.

### Metadata Domains (`CstMetadataPolicy`)

`token_count()` and `has_any_error()` depend on which kinds count as trivia or errors. `@seam.CstMetadataPolicy` fixes those sets up front.

Policies match by value semantics (the unordered trivia set plus error and incomplete kinds), not by object identity. Splicing a node from another policy domain raises `@seam.TreeBuilderError::ReusePolicyMismatch` before mutating the builder or interner. For language-agnostic trees, pass `CstMetadataPolicy::unclassified()`.

### Source-Backed vs. Synthetic Tokens

Every `@seam.CstToken` holds a `RawKind`, a `StringView` slice, and provenance:

- **Source-backed tokens** come from input text (`is_source_backed() == true`).
- **Synthetic zero-width tokens** come from `TreeBuilder::synthetic_zero_width_token` during error recovery (`is_source_backed() == false`), keeping them distinct from real zero-width lexer tokens.

Watch out for one trap with interning: when `Interning::Tokens` deduplicates two `";"` tokens into one `CstToken`, its `start_offset()` points to the first interned slice, not to the second occurrence's document position. Always read document offsets from `SyntaxNode` or `SyntaxToken`.

## Building Green Trees

`@seam.TreeBuilder` constructs green trees bottom-up:

- `start_node(kind)` / `finish_node()` open and close frames. Mismatched calls raise `UnbalancedStart` or `UnbalancedFinish`.
- `token(kind, slice)` appends a leaf (interned when `Interning::Tokens` or `Interning::Full` is enabled).
- `reuse_node(existing)` splices a compatible `CstNode` in $O(1)$.

## Navigating Positioned Views

Wrapping a green root in `@seam.SyntaxNode(cst)` anchors it at offset `0`. Iterating `syntax.children()` computes child offsets lazily by summing `text_len()`. `SyntaxNode` values are cheap; build them when querying and discard them across edits.

Useful query helpers on `SyntaxNode`:

- `find_at(offset)` / `find_at_checked(offset)` finds the tightest node covering `offset`.
- `token_at_offset(offset)` returns `@seam.TokenAtOffset`: `None`, `Single(tok)`, or `Between(left, right)` on a boundary.
- `tight_span(trivia_kind?)` trims leading and trailing trivia from a node's range.
- `child_query(kind)` / `token_query(kind)` returns an `@seam.ElementQuery` (`required`, `optional`, `required_many`, `expect_none`) that raises `@seam.ProjectionShapeError` if a CST shape breaks during lowering.
- `element_groups_by(separator_kind, trivia_kind?)` partitions delimited lists into `N + 1` `@seam.ElementGroup` slots around `N` separators, preserving empty slots for diagnostics.
