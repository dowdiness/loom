# `dowdiness/seam` API Contract

This document summarizes the public contract and invariants for `dowdiness/seam`. For exact generated signatures, see [`core/seam/pkg.generated.mbti`](../../core/seam/pkg.generated.mbti).

## Stability Rules

- **Core API**: `RawKind`, `CstNode`, `CstToken`, `CstElement`, `SyntaxPolicy`, `TreeBuilder`, `Interning`, `SyntaxNode`, `SyntaxToken`, `ElementQuery`, `ElementGroup`, and the conversion/visitor traits.

## Core Types and Invariants

### `RawKind`

`pub(all) struct RawKind(Int32)` is a language-agnostic kind tag implementing `Eq`, `Compare`, `Hash`, `Show`, and `ToRawKind`. Pattern-match `let RawKind(n) = kind` when you need the underlying integer.

### `CstToken`

An immutable leaf token holding a `RawKind`, a zero-copy `StringView`, and provenance:

- `text()` returns the token's content view.
- `is_source_backed()` is `true` for lexer tokens and `false` for parser-synthesized zero-width recovery placeholders.
- `start_offset()` / `end_offset()` name the span inside the backing source buffer, **not** necessarily the token's position inside the tree (interning may share an earlier slice). Use `SyntaxToken::start()` / `end()` for document positions.
- `Eq` and `Hash` compare `kind`, `text()`, and provenance, using a cached hash for fast rejection.

### `CstNode` and `SyntaxPolicy`

An immutable interior node caching `kind()`, `text_len()`, non-trivia `token_count()`, `contains_error()`, and a structural hash:

- Every node in a single tree belongs to the same metadata domain. `SyntaxPolicy` is an abstract type comparing by value semantics (canonical trivia and error kind sets plus optional incomplete kind), with read-only accessors (`trivia_kinds()`, `error_kinds()`, `incomplete_kind()`) and classification predicates (`has_trivia()`, `is_trivia()`, `is_error()`, `is_incomplete()`, `is_error_or_incomplete()`). Both `CstNode::policy()` and `SyntaxNode::policy()` expose the active policy.
- Attempting to reuse or attach a node from another domain raises `TreeBuilderError::ReusePolicyMismatch`.
- Pass `SyntaxPolicy()` when no trivia, error, or incomplete classification is needed.
- `Eq` and `Hash` are structural and position-independent. Do not persist the numeric hash across runs.

### `TreeBuilder` and `Interning`

`TreeBuilder` constructs green trees bottom-up:

- `start_node(kind)` / `finish_node()` open and close node frames. Unbalanced calls raise `TreeBuilderError::UnbalancedStart` or `UnbalancedFinish`.
- `token(kind, slice)` appends a leaf; `placeholder_token(kind)` appends a non-source-backed placeholder.
- `reuse_node(existing)` splices a compatible `CstNode` in $O(1)$.
- `Interning` selects sharing policy: `Disabled`, `Tokens(Interner)`, or `Full(Interner, NodeInterner)`.

### `SyntaxNode` and `SyntaxToken`

Ephemeral positioned views over a green tree:

- `SyntaxNode(cst, offset?)` anchors a root (default offset `0`).
- `start()` and `end()` return absolute UTF-16 offsets computed from `text_len()`.
- `children()`, `elements()`, `direct_tokens()`, and `tokens(start?, end?)` traverse lazily.
- `node_at(offset)` (returning `SyntaxNode?`) and `token_at(offset)` run in $O(\log B)$ on nodes with more than eight direct children.
- `tight_span()` trims leading and trailing trivia classified by the tree's `SyntaxPolicy`.

### `ElementQuery` and `ElementGroup`

- `query_children(kind)` / `query_tokens(kind)` enforces cardinality (`expect_one`, `expect_optional`, `expect_many`, `expect_none`), raising `CardinalityError` with node kinds and offsets on mismatch.
- `split_by(separator_kind, include_trivia?)` splits delimited lists into `N + 1` `ElementGroup` slots around `N` separators, excluding policy trivia by default and preserving empty slots.

## Traits

- `ToRawKind` / `FromRawKind`: map between language enums and `RawKind`.
- `AstView`: exposes `syntax_node(self) -> SyntaxNode`.
- `SyntaxVisitor`: `enter_node` / `visit_token` hooks returning `WalkControl` (`Continue | SkipChildren | Stop`) and `exit_node` returning `Unit` for imperative tree walks via `SyntaxNode::walk(visitor, start?, end?)`.
