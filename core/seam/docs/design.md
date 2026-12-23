# seam — Design Principles

This document records the design principles for the `seam` library's public API,
particularly the `SyntaxNode` and `SyntaxToken` red-tree layer.

## Core goal

`seam` must run gracefully on all input — including trees produced by
error-recovery parsers — while providing explicit, type-level signals when a
query produces no meaningful result. It must never panic on well-typed input.

## The three-layer API model

### Layer 1 — Total functions (never panic)

Every basic attribute or stream query returns a valid value for any input,
including error-recovery trees and zero-length nodes:

```moonbit
start()            -> Int32
end()              -> Int32
kind()             -> RawKind
tight_span()       -> (Int32, Int32)
elements()         -> Iter[SyntaxElement]
children()         -> Iter[SyntaxNode]
direct_tokens()    -> Iter[SyntaxToken]
tokens(start?, end?) -> Iter[SyntaxToken]
children_of(kind)  -> Iter[SyntaxNode]
tokens_of(kind)    -> Iter[SyntaxToken]
ancestors()        -> Iter[SyntaxNode]
```

### Layer 2 — Checked functions (explicit `Option` / enum signalling)

Operations where "nothing here" or boundary ambiguity is a meaningful outcome
encode that contract in the return type:

```moonbit
node_at(offset)   -> SyntaxNode?    // None = offset outside [start, end)
token_at(offset)  -> TokenAtOffset  // None | Single(tok) | Between(left, right)
parent()          -> SyntaxNode?    // None = root node
first_child()     -> SyntaxNode?    // None = leaf or token-only node
nth_child(n)      -> SyntaxNode?    // None = out of bounds
first_token()     -> SyntaxToken?   // None = no tokens in subtree
child(kind)       -> SyntaxNode?    // None = no matching direct child
token(kind)       -> SyntaxToken?   // None = no matching direct token
```

### Layer 3 — Error information & cardinality validation

For IDE diagnostics and semantic projections, callers need to know whether a
subtree is malformed or violates an expected child shape:

```moonbit
is_error()       -> Bool
contains_error() -> Bool
query_tokens(kind).expect_one(message~)      -> SyntaxToken raise CardinalityError
query_children(kind).expect_optional(message~) -> SyntaxNode? raise CardinalityError
```

`CstNode::contains_error()` is cached in O(1) from the tree's `SyntaxPolicy`.
`SyntaxNode` exposes both `is_error()` and `contains_error()` directly.

Projection cardinality helpers (`ElementQuery::expect_none`, `expect_optional`,
`expect_one`, `expect_many`) keep language-specific wording in `message~` while
`seam` supplies structured source spans, actual counts, and expected
`Cardinality` via `CardinalityError`.

## Direct vs recursive queries

The `SyntaxNode` navigation surface is intentionally direct by default:
`elements()`, `children()`, `direct_tokens()`, `child()`, `token()`,
`children_of()`, `tokens_of()`, and `query_children()` / `query_tokens()`
inspect direct children only; nested interior nodes are not searched. Use
`tokens(start?, end?)` or `walk(visitor, start?, end?)` when subtree traversal
is intended.

## Anti-patterns to avoid

| Pattern | Problem |
|---|---|
| `abort` / `panic` on bad input | Crashes on error-recovery trees; hard to debug |
| Silent fallback that looks like success | Returning root on out-of-bounds offset hides caller bugs |
| Recursive search for direct semantic slots | A nested callback token accidentally satisfies a method argument slot |
| Magic sentinel values | `RawKind(-1)` or returning `-1` for "not found" |
| Position leakage on green nodes | Green `CstToken` / `CstNode` values must stay offset-independent |

## Design references

- [rowan](https://github.com/rust-analyzer/rowan) — green/red CST architecture (`CstNode` / `SyntaxNode`) and `TokenAtOffset`.
- [rust-analyzer architecture](https://github.com/rust-analyzer/rust-analyzer/blob/master/docs/dev/architecture.md) — green/red tree separation.
- [tree-sitter](https://tree-sitter.github.io/tree-sitter/) — error recovery design; all queries are total over error nodes.
