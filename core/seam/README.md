# `dowdiness/seam`

`dowdiness/seam` is Loom's language-agnostic concrete syntax tree (CST) library. It preserves every token and whitespace run while letting unchanged subtrees survive edits intact.

## Two Tree Layers

Storing absolute offsets inside tree nodes breaks sharing as soon as an edit shifts text earlier in the file. `seam` splits structure from position:

- **Green tree (`CstNode`, `CstToken`, `CstElement`)**: immutable, offset-free nodes holding `RawKind`, `text_len`, `token_count`, error flags, and a structural hash.
- **Red tree (`SyntaxNode`, `SyntaxToken`, `SyntaxElement`)**: on-demand positioned views that wrap a `CstNode` with an absolute UTF-16 offset and parent pointer.

## Building and Querying a Tree

Build green trees with `TreeBuilder`, then wrap the root in `SyntaxNode` for positioned queries:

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
let cst : @seam.CstNode = builder.finish()

let syntax = @seam.SyntaxNode(cst)
let at_cursor = syntax.find_at(0)
let tok = syntax.token_at_offset(0)
```

Key building blocks:

- **`CstMetadataPolicy`**: declares which `RawKind` values count as trivia, error, or incomplete. Mixing nodes from incompatible policies raises `TreeBuilderError::ReusePolicyMismatch`.
- **`Interning`**: choose `Disabled`, `Tokens(Interner)`, or `Full(Interner, NodeInterner)` to share repeated tokens or subtrees.
- **`TreeBuilder::reuse_node`**: splices an existing `CstNode` in $O(1)$ without visiting its children.
- **`ElementQuery` & `ElementGroup`**: `child_query(kind)` and `token_query(kind)` enforce exact cardinality (`required`, `optional`, `required_many`, `expect_none`) when lowering CSTs; `element_groups_by(sep)` splits delimited lists while keeping empty slots.

## Guides

- [Seam Two-Tree Model](../../docs/architecture/seam-model.md) — invariants, metadata domains, and backing spans vs. structural offsets
- [CST Traversal Idioms](../../docs/api/cst-traversal-idioms.md) — choosing between `SyntaxNode`, `CstFold`, and `CstElement` combinators
- [`pkg.generated.mbti`](pkg.generated.mbti) — generated public signatures
