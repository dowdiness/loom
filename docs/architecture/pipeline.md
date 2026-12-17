# Parse Pipeline

Suppose a file holds `let x = 1\nlet y = 2` and the user changes `1` to `42`. Tracing that edit shows what each stage computes and what it skips.

```
Source + ChangeSet
   │
   ▼
1. Lexer           re-lexes damaged window → TokenInfo[T] stream + lexer diagnostics
   │
   ▼
2. SyntaxContext   runs grammar; splices untouched CstNodes via TreeBuilder
   │
   ▼
3. @seam.CstNode   immutable, offset-free green tree
   │
   ▼
4. ParseSnapshot   bundles source_id, source, SyntaxNode, DiagnosticSet, reuse_count, revision
   │
   ▼
5. Consumers       SyntaxNode queries | @loom.CstFold[Ast] | @reactive.ReactiveParser
```

## 1. Edit Validation and Lexing

`@loom.Parser::apply_changes` first verifies that the `@text_change.ChangeSet` base length matches the current source. A mismatch raises `@loom.SourceMismatch` and leaves parser state unchanged.

Applying the edit yields the new source string and a damaged UTF-16 range:

- **`Lexer::Stateless`** keeps prefix tokens before the edit, re-lexes across the damaged span, and splices back into the old stream once token boundaries realign.
- **`Lexer::Stateful`** tracks mode `M : Eq` at token or chunk boundaries. Re-lexing stops only when both offset and mode match the old stream. If an unclosed `/*` or code fence changes the mode downstream, re-lexing continues until the mode converges or EOF is reached.
- **`Lexer::Batch`** runs the whole-file tokenizer to build a `@loom.LexResult[T]`, leaving reuse to the parser stage.

Tokens are stored as `@loom.TokenInfo[T]` (`token` and UTF-16 `len`), with start offsets kept in a parallel array. Lexer errors (`Invalid`, `Incomplete`) go into `@loom.DiagnosticSet` so parsing still runs.

## 2. Parsing and Subtree Reuse

`SyntaxContext[T, K]` drives the grammar while holding a reuse cursor over the previous CST and the damage window.

At each `ctx.node(kind, body)`, Loom checks whether the old tree has a node at the corresponding offset where:

1. `kind` matches.
2. The node's span and any lookahead tokens it observed lie outside the damaged window.
3. Leading tokens match the new stream in kind and text.
4. The active `@loom.ReuseScope` matches.

When all four hold, Loom calls `@seam.TreeBuilder::reuse_node` and skips `body`. Otherwise, `body` runs normally.

In `let x = 1\nlet y = 2` → `let x = 42\nlet y = 2`, `let x = 42` overlaps the edit and reparses. The entire `let y = 2` node is reused untouched.

## 3. Green Tree Assembly

`@seam.TreeBuilder` constructs each new `@seam.CstNode` under a `@seam.CstMetadataPolicy` built from `TokenKinds::trivia()` and `SyntaxKinds::error()` / `incomplete()`.

Every `CstNode` caches `text_len`, non-trivia `token_count`, `has_any_error`, and a content hash. Because it stores no start offset, the reused `let y = 2` node needs zero modification even though its position shifted by one code unit.

## 4. Snapshot Publication

Loom wraps the root `CstNode` in a `@seam.SyntaxNode` at offset `0`, merges lexer and parser diagnostics into one `@loom.DiagnosticSet`, increments `revision`, and returns a `@loom.ParseSnapshot`. Every field in that snapshot belongs to the same parse.

## 5. Downstream Consumers

- **Direct `SyntaxNode` queries**: inspect spans, tokens, or cursor targets on demand (`find_at`, `token_at_offset`, `tight_span`).
- **`@loom.CstFold[Ast]`**: folds `@seam.CstNode` bottom-up and caches results by green node equality. Reused subtrees return their prior `Ast` directly.
- **`@reactive.ReactiveParser`**: stores the snapshot in a `dowdiness/incr` cell and exposes derived views (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) that skip downstream recomputation when structural `Eq` holds.

## Further Reading

- [Seam Two-Tree Model](seam-model.md)
- [Generic Parser Core](generic-parser.md)
- [Choosing a Parser](../api/choosing-a-parser.md)
