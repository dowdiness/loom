# Seam Two-Tree Model

Storing absolute offsets inside syntax tree nodes breaks sharing whenever earlier text shifts. `dowdiness/seam` splits the CST in two, following `rowan`:

- **Green tree (`@seam.CstNode`, `@seam.CstToken`)**: immutable, offset-free, shared across edits.
- **Red tree (`@seam.SyntaxNode`, `@seam.SyntaxToken`)**: ephemeral positioned views built on demand.

## Green Trees (`CstNode`)

A `@seam.CstNode` stores only intrinsic facts of its subtree: `kind()`, cumulative UTF-16 `text_len()`, non-trivia `token_count()`, `contains_error()`, children, and a structural hash.

Because offsets are absent, two subtrees with identical tokens compare equal (`Eq`) and hash equal (`Hash`) even from different positions or buffers. When a node has more than eight direct children, `CstNode` caches cumulative child end offsets so offset lookups run in $O(\log B)$.

`@seam.TreeBuilder` builds green trees bottom-up with `start_node`, `token`, `finish_node`, and `reuse_node` ($O(1)$ splice). Mismatched frames raise `UnbalancedStart` or `UnbalancedFinish`.

## Red Views (`SyntaxNode`)

Wrapping a green root in `@seam.SyntaxNode(cst)` anchors it at UTF-16 offset `0`. Iterating `children()` computes child offsets lazily by summing `text_len()`. Create `SyntaxNode` views when querying and discard them across edits.

Common cursor and span queries:

- `node_at(offset)` — tightest node covering `offset`, or `None` when out of bounds.
- `token_at(offset)` — `@seam.TokenAtOffset` (`None`, `Single(tok)`, or `Between(left, right)`).
- `tight_span()` — trims leading and trailing trivia classified by the tree's `SyntaxPolicy`.

## Edge Cases and Advanced Details

### Metadata Domains (`SyntaxPolicy`)

`token_count()` and `contains_error()` depend on which kinds count as trivia or errors. `@seam.SyntaxPolicy` fixes those sets up front. Policies match by value semantics (the unordered trivia set plus error/incomplete kinds), not by object identity. Splicing a node from another domain raises `@seam.TreeBuilderError::ReusePolicyMismatch`. Pass `SyntaxPolicy()` for language-agnostic trees.

### Source-Backed vs. Synthetic Tokens

- **Source-backed tokens** slice the input string (`is_source_backed() == true`).
- **Synthetic zero-width tokens** come from `TreeBuilder::placeholder_token` during recovery (`is_source_backed() == false`), keeping them distinct from real zero-width lexer tokens.

With `Interning::Tokens`, two identical `";"` tokens share one `CstToken`, so `CstToken::start_offset()` points to whichever slice was interned first. Always read document offsets from `SyntaxNode` or `SyntaxToken`.

### Validated Projection Queries

When lowering a CST into an AST or IR:

- `query_children(kind)` / `query_tokens(kind)` returns an `@seam.ElementQuery` (`expect_one`, `expect_optional`, `expect_many`, `expect_none`) that raises `@seam.CardinalityError` if the CST shape changes unexpectedly.
- `split_by(separator_kind, include_trivia?)` splits delimited lists into `N + 1` `@seam.ElementGroup` slots around `N` separators, excluding policy trivia by default and preserving empty slots for diagnostics.

## Three-Layer Query API

`SyntaxNode` never panics on well-typed or error-recovery trees:

1. **Total queries** (`start`, `end`, `kind`, `tight_span`, `elements`, `children`, `all_tokens`, `text_len`) always return a valid value.
2. **Optional queries** (`child_of_kind`, `token_of_kind`, `first_child`, `nth_child`) return `T?` when an expected child may be absent.
3. **Validated projection queries** (`SyntaxNode::from_cst`, typed `AstView` / `SyntaxView`) enforce kind and cardinality invariants explicitly.
