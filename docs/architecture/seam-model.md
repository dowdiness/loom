# Seam Two-Tree Model

Storing absolute offsets inside syntax tree nodes breaks sharing whenever earlier text shifts. `dowdiness/seam` splits the CST in two, following `rowan`:

- **Green tree (`@seam.CstNode`, `@seam.CstToken`)**: immutable, offset-free, shared across edits.
- **Red tree (`@seam.SyntaxNode`, `@seam.SyntaxToken`)**: ephemeral positioned views built on demand.

## Green Trees (`CstNode`)

A `@seam.CstNode` stores only intrinsic facts of its subtree: `kind()`, cumulative UTF-16 `text_len()`, non-trivia `token_count()`, `has_any_error()`, children, and a structural hash.

Because offsets are absent, two subtrees with identical tokens compare equal (`Eq`) and hash equal (`Hash`) even from different positions or buffers. When a node has more than eight direct children, `CstNode` caches cumulative child end offsets so offset lookups run in $O(\log B)$.

`@seam.TreeBuilder` builds green trees bottom-up with `start_node`, `token`, `finish_node`, and `reuse_node` ($O(1)$ splice). Mismatched frames raise `UnbalancedStart` or `UnbalancedFinish`.

## Red Views (`SyntaxNode`)

Wrapping a green root in `@seam.SyntaxNode(cst)` anchors it at UTF-16 offset `0`. Iterating `children()` computes child offsets lazily by summing `text_len()`. Create `SyntaxNode` views when querying and discard them across edits.

Common cursor and span queries:

- `find_at(offset)` — tightest node covering `offset`, or `None` when out of bounds.
- `token_at_offset(offset)` — `@seam.TokenAtOffset` (`None`, `Single(tok)`, or `Between(left, right)`).
- `tight_span()` — trims leading and trailing trivia classified by the tree's `CstMetadataPolicy`.

## Edge Cases and Advanced Details

### Metadata Domains (`CstMetadataPolicy`)

`token_count()` and `has_any_error()` depend on which kinds count as trivia or errors. `@seam.CstMetadataPolicy` fixes those sets up front. Policies match by value semantics (the unordered trivia set plus error/incomplete kinds), not by object identity. Splicing a node from another domain raises `@seam.TreeBuilderError::ReusePolicyMismatch`. Pass `CstMetadataPolicy::unclassified()` for language-agnostic trees.

### Source-Backed vs. Synthetic Tokens

- **Source-backed tokens** slice the input string (`is_source_backed() == true`).
- **Synthetic zero-width tokens** come from `TreeBuilder::synthetic_zero_width_token` during recovery (`is_source_backed() == false`), keeping them distinct from real zero-width lexer tokens.

With `Interning::Tokens`, two identical `";"` tokens share one `CstToken`, so `CstToken::start_offset()` points to whichever slice was interned first. Always read document offsets from `SyntaxNode` or `SyntaxToken`.

### Validated Projection Queries

When lowering a CST into an AST or IR:

- `child_query(kind)` / `token_query(kind)` returns an `@seam.ElementQuery` (`required`, `optional`, `required_many`, `expect_none`) that raises `@seam.ProjectionShapeError` if the CST shape changes unexpectedly.
- `element_groups_by(separator_kind, include_trivia?)` splits delimited lists into `N + 1` `@seam.ElementGroup` slots around `N` separators, excluding policy trivia by default and preserving empty slots for diagnostics.
