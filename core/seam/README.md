# `dowdiness/seam`

Suppose you insert a single space on line 1 of a file. Every function below line 1 shifts right by one code unit. If syntax tree nodes store their own start and end offsets, every node in the file becomes invalid even though none of their characters changed.

`dowdiness/seam` solves this by splitting a concrete syntax tree into two layers, following the green/red tree design used by `rowan` and Roslyn:

- **Green tree (`CstNode`, `CstToken`, `CstElement`)**: immutable, position-independent nodes that store kind, text length, structural hash, and children. Because green nodes carry no absolute offsets, an unchanged subtree can be shared verbatim across revisions.
- **Red tree (`SyntaxNode`, `SyntaxToken`, `SyntaxElement`)**: lightweight, on-demand positioned views over a `CstNode`. A `SyntaxNode` knows its parent and its absolute UTF-16 offset, computing child offsets by accumulating `text_len`.

`seam` is language-agnostic. It represents node and token kinds as `RawKind(Int32)` and lets each grammar map its own enum through `ToRawKind` and `FromRawKind`.

## Building a Green Tree

Construct trees with `TreeBuilder`, supplying a root kind, a `CstMetadataPolicy`, and an optional `Interning` strategy:

```mbt nocheck
let policy = @seam.CstMetadataPolicy(
  [WHITESPACE],
  error_kind=Some(ERROR_NODE),
)
let builder = @seam.TreeBuilder(
  ROOT_KIND,
  policy~,
  interning=@seam.Interning::Tokens(@seam.Interner()),
)
builder.start_node(EXPR_KIND)
builder.token(IDENT_KIND, "x")
builder.finish_node()
let root : @seam.CstNode = builder.finish()
```

### Metadata Policies

`CstNode` caches two aggregate facts at construction time: `token_count()` (non-trivia tokens in the subtree) and `has_any_error()` (whether any descendant carries the error or incomplete kind). Both depend on which `RawKind` values count as trivia or errors.

`CstMetadataPolicy` fixes that classification up front. Every node built under a policy records its policy domain; attempting to reuse or attach a `CstNode` from a different metadata domain raises `TreeBuilderError::ReusePolicyMismatch`. For language-agnostic trees that need no trivia or error classification, pass `CstMetadataPolicy::unclassified()`.

### Interning and Subtree Reuse

`Interning` controls structural sharing during tree construction:

- `Interning::Disabled` allocates every token and node fresh.
- `Interning::Tokens(Interner)` deduplicates repeated tokens with the same `(RawKind, text)` pair (keywords, punctuation, spaces).
- `Interning::Full(Interner, NodeInterner)` deduplicates both tokens and identical interior `CstNode` subtrees.

During incremental parsing, `builder.reuse_node(existing_cst)` splices an entire unchanged `CstNode` into the current parent frame in $O(1)$ without visiting its descendants. `builder.synthetic_zero_width_token(kind)` emits a parser-synthesized placeholder (for missing expected tokens) that reports `is_source_backed() == false`, keeping it distinct from real lexer tokens.

## Navigating Positioned Views

Wrap any green root in `SyntaxNode(root)` to query offsets, spans, and parent links:

```mbt nocheck
let syntax = @seam.SyntaxNode(root)
let span = syntax.tight_span(trivia_kind=Some(WHITESPACE))
let node_at_cursor = syntax.find_at(12)
let tok_at_cursor = syntax.token_at_offset(12) // None | Single(tok) | Between(left, right)
```

For nodes with more than eight direct children, `CstNode` caches cumulative child end offsets so `locate_child`, `find_at`, and `token_at_offset` run in $O(\log B)$ time rather than scanning every sibling linearly.

### Validated Projection Queries

Lowering a CST into a typed AST or IR often fails silently when a grammar changes and a child disappears or duplicates. `SyntaxNode::child_query(kind)` and `SyntaxNode::token_query(kind)` return an `ElementQuery[T]` that enforces cardinality explicitly:

- `required(message~)` — expects exactly one match, raising `ProjectionShapeError` otherwise
- `optional(message~)` — expects zero or one match
- `required_many(message~)` — expects at least one match
- `expect_none(message~)` — fails if any match is present

For separator-delimited lists (such as function arguments or JSON array items), `SyntaxNode::element_groups_by(separator_kind, trivia_kind?)` partitions elements into `ElementGroup` slots, preserving empty slots around missing items so diagnostics and recovery stay aligned.

## Backing Spans vs. Structural Positions

A `CstToken` retains a zero-copy `StringView` into the source buffer. That raises an easy trap: if a token was interned from an earlier occurrence, `CstToken::start_offset()` and `end_offset()` point to the interned slice's backing buffer, not to the token's position inside the current tree.

Always read document positions from `SyntaxNode::start()` / `end()` and `SyntaxToken::start()` / `end()`. Those compute structural offsets from the root down by summing `text_len`.

## Further Reading

- [Seam Two-Tree Model](../../docs/architecture/seam-model.md) — detailed invariants and traversal patterns
- [CST Traversal Idioms](../../docs/api/cst-traversal-idioms.md) — choosing between `SyntaxNode` queries, `CstFold`, and `CstElement` combinators
- [`pkg.generated.mbti`](pkg.generated.mbti) — generated public signatures
