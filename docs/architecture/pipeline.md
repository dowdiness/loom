# Parse Pipeline

Tracing a single edit through Loom makes the boundary between each module concrete. Suppose a document holds `let x = 1\nlet y = 2` and the user replaces `1` with `42`. What runs, what stays cached, and where do positions come from?

## End-to-End Flow

```
Source + ChangeSet
   │
   ▼
1. Lexer (Stateless / Stateful / Batch)
   │  re-lexes damaged window, produces TokenInfo[T] stream + lexer diagnostics
   ▼
2. SyntaxContext[T, K] + Reuse Cursor
   │  runs grammar parse function; splices untouched CstNodes via TreeBuilder
   ▼
3. @seam.CstNode (green tree)
   │  immutable, offset-free, content-hashed
   ▼
4. @loom.ParseSnapshot
   │  bundles source_id, source, @seam.SyntaxNode, DiagnosticSet, reuse_count, revision
   ▼
5. Downstream consumers
      ├── direct SyntaxNode traversal / typed views
      ├── @loom.CstFold[Ast] (memoized bottom-up AST fold)
      └── @reactive.ReactiveParser (@cells.Derived views & SemanticWatch)
```

## Stage 1: Edit Validation and Lexing

When a caller submits `@text_change.ChangeSet` to `@loom.Parser::apply_changes`, Loom first checks that the change set's base length matches the current source length; a mismatch raises `@loom.SourceMismatch` and leaves the parser untouched.

Applying the edit produces the new source string and a damaged UTF-16 range. How lexing proceeds depends on the grammar's `@loom.Lexer[T]`:

- **`Lexer::Stateless`**: keeps unchanged prefix tokens before the edit, re-lexes forward across the damaged region, and splices back into the previous token stream once token boundaries realign.
- **`Lexer::Stateful`**: tracks the lexer mode `M : Eq` at token (or chunk) boundaries. After re-lexing past the edited span, it stops only when both token offset and lexer mode match the previous stream. If an unclosed `/*` or fenced code block changes the mode for the rest of the file, re-lexing naturally continues until the mode converges or EOF is reached.
- **`Lexer::Batch`**: runs the batch tokenizer on the full new source to produce a `@loom.LexResult[T]`, while still allowing the parser stage to reuse unchanged CST subtrees.

Every token is stored as `@loom.TokenInfo[T]` (`token` plus UTF-16 `len`), with parallel start offsets kept outside `TokenInfo`. Lexer diagnostics (`Invalid`, `Incomplete`) are collected into a `@loom.DiagnosticSet` so parsing continues without aborting on bad characters.

## Stage 2: Parsing and Subtree Reuse

`SyntaxContext[T, K]` drives the grammar's `parse` function while holding a reuse cursor over the previous `@seam.CstNode` and the damage window from Stage 1.

Whenever the grammar enters `ctx.node(kind, body)`, `SyntaxContext` asks whether the previous tree has a candidate node at the corresponding old offset that satisfies four conditions:

1. Its `RawKind` matches `kind`.
2. Its range lies outside the damaged window (including any lookahead tokens it observed during the earlier parse).
3. Its leading tokens match the new token stream in kind and text.
4. Its `@loom.ReuseScope` (any inherited grammar context declared via `with_reuse_scope`) matches.

If all four hold, `SyntaxContext` calls `@seam.TreeBuilder::reuse_node`, attaching the existing `@seam.CstNode` directly and advancing past its tokens without executing `body`. Otherwise, it runs `body` to emit new tokens and child nodes.

In our `let x = 1\nlet y = 2` → `let x = 42\nlet y = 2` example, `let x = 42` overlaps the damaged range and re-parses, while the entire `let y = 2` subtree is reused untouched.

## Stage 3: Green Tree Construction

`SyntaxContext` builds the green tree through `@seam.TreeBuilder`, configured with a `@seam.CstMetadataPolicy` derived from the grammar's `TokenKinds::trivia()` and `SyntaxKinds::error()` / `incomplete()`.

Each finished `@seam.CstNode` caches its `text_len`, non-trivia `token_count`, `has_any_error`, and structural hash. Because no node stores an absolute start offset, the reused `let y = 2` node needs zero rewriting even though its start offset shifted right by one code unit.

## Stage 4: Snapshot Publication

Once parsing finishes, Loom wraps the root `CstNode` in a `@seam.SyntaxNode` at offset `0`, merges lexer and parser diagnostics into one `@loom.DiagnosticSet`, increments `revision`, and returns a `@loom.ParseSnapshot`:

```mbt nocheck
pub struct ParseSnapshot {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  revision : Int32
}
```

Consumers that read from one `ParseSnapshot` always see a consistent source string, tree, and diagnostic list.

## Stage 5: Folding and Reactive Propagation

From `ParseSnapshot`, applications typically choose one of three consumption patterns:

- **Direct `SyntaxNode` traversal**: query children, spans, or tokens on demand (`find_at`, `token_at_offset`, `child_query`, `tight_span`). Useful for syntax highlighting, hover, and local rewrites.
- **Memoized AST fold (`@loom.CstFold[Ast]`)**: maps `@seam.CstNode` to an application AST bottom-up, caching results by green node equality. Reused subtrees return their previous `Ast` value immediately; `CstFold::stats()` reports `FoldStats { reused, recomputed }`.
- **Reactive graph (`@reactive.ReactiveParser`)**: stores the latest `ParseSnapshot` in a `dowdiness/incr` input cell and exposes `@cells.Derived` views (`snapshot()`, `source()`, `syntax_tree()`, `diagnostics()`, `derive_ast(...)`). Downstream analyses join `parser.runtime()` directly and skip recomputation when structural `Eq` holds.

## Further Reading

- [Seam Two-Tree Model](seam-model.md) — green/red tree mechanics and backing spans
- [Generic Parser Core](generic-parser.md) — writing a `Language[T, K]` with `SyntaxContext[T, K]`
- [Choosing a Parser](../api/choosing-a-parser.md) — selecting `parse_once`, `Parser`, or `ReactiveParser`
