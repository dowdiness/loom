# `dowdiness/seam` API Contract

This document summarizes the public contract and invariants for `dowdiness/seam`. For exact generated signatures, see [`core/seam/pkg.generated.mbti`](../../core/seam/pkg.generated.mbti).

## Stability Rules

- **Core API**: `RawKind`, `CstNode`, `CstToken`, `CstElement`, `CstMetadataPolicy`, `TreeBuilder`, `Interning`, `SyntaxNode`, `SyntaxToken`, `ElementQuery`, `ElementGroup`, and the conversion/visitor traits.
- **White-box only**: `CstToken::unsafe_backing_source` exposes backing storage identity for internal retention tests. Do not use it in application code.

## Core Types and Invariants

### `RawKind`

`pub(all) struct RawKind(Int32)` is a language-agnostic kind tag implementing `Eq`, `Compare`, `Hash`, `Show`, and `ToRawKind`. Pattern-match `let RawKind(n) = kind` when you need the underlying integer.

### `CstToken`

An immutable leaf token holding a `RawKind`, a zero-copy `StringView`, and provenance:

- `text()` returns the token's content view.
- `is_source_backed()` is `true` for lexer tokens and `false` for parser-synthesized zero-width recovery placeholders.
- `start_offset()` / `end_offset()` name the span inside the backing source buffer, **not** necessarily the token's position inside the tree (interning may share an earlier slice). Use `SyntaxToken::start()` / `end()` for document positions.
- `Eq` and `Hash` compare `kind`, `text()`, and provenance, using a cached hash for fast rejection.

### `CstNode` and `CstMetadataPolicy`

An immutable interior node caching `kind()`, `text_len()`, non-trivia `token_count()`, `has_any_error()`, and a structural hash:

- Every node in a single tree belongs to the same metadata domain. `CstMetadataPolicy` compares by value semantics (the unordered trivia kind set plus error and incomplete kinds), not by object identity.
- Attempting to reuse or attach a node from another domain raises `TreeBuilderError::ReusePolicyMismatch`.
- Pass `CstMetadataPolicy::unclassified()` when no trivia, error, or incomplete classification is needed.
- `Eq` and `Hash` are structural and position-independent. Do not persist the numeric hash across runs.

### `TreeBuilder` and `Interning`

`TreeBuilder` constructs green trees bottom-up:

- `start_node(kind)` / `finish_node()` open and close node frames. Unbalanced calls raise `TreeBuilderError::UnbalancedStart` or `UnbalancedFinish`.
- `token(kind, slice)` appends a leaf; `synthetic_zero_width_token(kind)` appends a non-source-backed placeholder.
- `reuse_node(existing)` splices a compatible `CstNode` in $O(1)$.
- `Interning` selects sharing policy: `Disabled`, `Tokens(Interner)`, or `Full(Interner, NodeInterner)`.

### `SyntaxNode` and `SyntaxToken`

Ephemeral positioned views over a green tree:

- `SyntaxNode(cst, offset?)` anchors a root (default offset `0`).
- `start()` and `end()` return absolute UTF-16 offsets computed from `text_len()`.
- `children()`, `elements()`, `tokens()`, and `deep_tokens()` traverse lazily.
- `find_at(offset)` / `find_at_checked(offset)` and `token_at_offset(offset)` run in $O(\log B)$ on nodes with more than eight direct children.
- `tight_span(trivia_kind?)` trims leading and trailing trivia.

### `ElementQuery` and `ElementGroup`

- `child_query(kind)` / `token_query(kind)` enforces cardinality (`required`, `optional`, `required_many`, `expect_none`), raising `ProjectionShapeError` with node kinds and offsets on mismatch.
- `element_groups_by(separator_kind, trivia_kind?)` splits delimited lists into `N + 1` `ElementGroup` slots around `N` separators, preserving empty slots.

## Traits

- `ToRawKind` / `FromRawKind`: map between language enums and `RawKind`.
- `IsEof`, `IsError`, `IsTrivia`: token-classification hooks.
- `AstView`: exposes `syntax_node(self) -> SyntaxNode`.
- `SyntaxMutVisitor`: enter/exit/token hooks for imperative tree walks via `SyntaxNode::accept_visitor`.
