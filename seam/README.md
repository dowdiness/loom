# seam

Language-agnostic concrete syntax tree (CST) infrastructure for incremental parsers in MoonBit.
Modelled after [rowan](https://github.com/rust-analyzer/rowan).

## Installation

Add to your `moon.mod.json`:

```json
"deps": {
  "dowdiness/seam": "0.1.0"
}
```

Or as a path dependency during local development:

```json
"deps": {
  "dowdiness/seam": { "path": "../seam" }
}
```

Then import in `moon.pkg`:

```
import { "dowdiness/seam" @seam }
```

## Quick start

Stream CST construction directly with `TreeBuilder` (or materialize a flat
`ArrayView[ParseEvent]` with `build_tree`) to produce an immutable `CstNode`:

```mbt nocheck
// 1. Define your language's kinds as a newtype over Int
let EXPR  = @seam.RawKind(0)
let PLUS  = @seam.RawKind(1)
let NUM   = @seam.RawKind(2)

// 2. Stream nodes and tokens while parsing "1+2"
let builder = @seam.TreeBuilder(EXPR, policy=@seam.CstMetadataPolicy::unclassified())
builder.start_node(EXPR)
builder.token(NUM, "1")
builder.token(PLUS, "+")
builder.token(NUM, "2")
builder.finish_node()

// 3. Finalize the immutable CST (raises EventStreamError on malformed streams)
let root : @seam.CstNode = builder.finish()

// root.text_len  == 3
// token text is available as zero-copy StringView via CstToken::text()
```

`CstToken::text()` is the application-facing content API. Use
`is_source_backed()` when low-level parser or CST code must distinguish
lexer/source-span tokens from parser-synthetic zero-width recovery placeholders.
The backing source buffer is an unstable storage detail;
`unsafe_backing_source()` exists only for parser/source-retention white-box
checks.

## Traversal with SyntaxNode

`SyntaxNode` is an ephemeral, positioned view over a `CstNode`. It adds an absolute UTF-16 code-unit
offset to every node without modifying the underlying `CstNode`:

```mbt nocheck
let syntax_root = @seam.SyntaxNode::from_cst(root)

// syntax_root.start()  == 0
// syntax_root.end()    == root.text_len
// syntax_root.kind()   == root.kind
```

### Walking the tree

```mbt nocheck
fn print_tree(node : @seam.SyntaxNode, depth : Int) -> Unit {
  let pad = String::make(depth * 2, ' ')
  println("\{pad}\{node.kind()} [\{node.start()}:\{node.end()}]")
  for child in node.children() {
    print_tree(child, depth + 1)
  }
}

// Usage:
print_tree(@seam.SyntaxNode::from_cst(root), 0)
// EXPR [0:3]
//   (tokens are skipped — only interior CstNode children appear)
```

### Direct shape checks for projections

Projection code often needs to validate the immediate CST shape before lowering
into a semantic model. Prefer the explicit direct-child helpers for that work:

- `token_of_kind(kind)` / `tokens_of_kind(kind)` inspect direct
  token children only.
- `child_of_kind(kind)` / `children_of_kind(kind)` inspect direct
  node children only.
- `nodes_and_tokens()` keeps the direct node/token sequence available when
  order matters, such as binary operator + operand pairs.
- `required_*`, `optional_*`, `required_*s`, and
  `expect_no_*s` helpers validate zero/optional/one/many cardinality and
  raise `ProjectionShapeError` with the projection-supplied message plus source
  range and actual count.
- `elements()`, `children()`, and `tokens()` also operate on direct children
  only; nested nodes are not searched. Both `CstNode` and `SyntaxNode` expose
  the same unified query names.

This distinction matters for callback or nested argument syntax: validating
`.fast(2)` should look for a direct `NumberToken` on the method-call node;
`.fast(slow(2))` must not be accepted just because a descendant callback node
contains a `NumberToken`. Recursive walks are safe for display, indexing, or
intentionally whole-subtree analyses; they are unsafe for validating a direct
semantic slot unless the projection names that recursion explicitly.

A typical projection pipeline is:

1. allocate or receive a stable document `SourceId`, then create a parser with
   `@loom.Parser(source_id, source, language)`,
2. share `parser.runtime()` for downstream reactive cells,
3. stop semantic projection when parser diagnostics are present,
4. validate direct CST shape into a private projection IR, and
5. lower that IR into the target semantic model.

The private IR can stay package-private; it is a boundary for recovery policy,
missing-slot errors, and semantic lowering, not a new public API requirement.
See the full [CST projection guide](../docs/api/projection-guide.md) for the
CST → private IR → semantic model workflow and review checklist.

## Two-tree model

| Concept | `seam` type | Rowan equivalent |
|---|---|---|
| Immutable content node; offsets are external | `CstNode` | `GreenNode` |
| Ephemeral positioned view | `SyntaxNode` | `SyntaxNode` |
| Language-agnostic kind | `RawKind` | `SyntaxKind` |
| Streaming / event-driven builder | `TreeBuilder` / `build_tree` | `GreenNodeBuilder` |

**Why two trees?** `CstNode`s are immutable and offset-independent so unchanged
subtrees can be structurally shared across edits in O(1). One-shot parses keep
zero-copy source spans (`Interning::Disabled`), while incremental sessions
intern tokens onto exact-length owned strings (`Interning::Tokens`) so
`TreeBuilder::reuse_node` / `ParseEvent::ReuseNode` shares detached subtrees
directly without retaining old source buffers. Parser-synthetic recovery
placeholders use `TreeBuilder::synthetic_zero_width_token`; public `ParseEvent`
intentionally has no synthetic-token emission variant.
`SyntaxNode`s are cheap to create on demand and carry position information
without polluting the shared layer.

## Token interning

Pass `interning=Tokens(interner)` to `TreeBuilder` or `build_tree` when you
explicitly want to deduplicate identical tokens with canonical owned token text:

```mbt nocheck
let interner = @seam.Interner::new()
let root1 = @seam.build_tree(events1, FILE, policy~, interning=Tokens(interner))
let root2 = @seam.build_tree(events2, FILE, policy~, interning=Tokens(interner))
// Tokens with the same (kind, text) in root1 and root2 share the same CstToken.
```

## Non-goals

- **Language semantics** — `seam` knows nothing about your grammar or AST
- **Mutable trees** — there are no in-place edit operations; rebuild with new events

## API reference

See [`pkg.generated.mbti`](pkg.generated.mbti) for the full interface and
[`docs/design.md`](docs/design.md) for the three-layer API design principles
(total functions, checked functions, error information).
