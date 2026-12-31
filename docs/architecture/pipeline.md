# Parse Pipeline

When a file changes from `let x = 1\nlet y = 2` to `let x = 42\nlet y = 2`, Loom runs four steps:

1. **Validate and re-lex** only the edited range.
2. **Parse with reuse**, splicing untouched subtrees from the previous CST.
3. **Publish a `ParseSnapshot`** bundling the new source, tree, and diagnostics.
4. **Update downstream views** (direct queries, `CstFold`, or `@loom_reactive.Parser`).

In this edit, `let x = 42` reparses while the entire `let y = 2` subtree is reused untouched.

## 1. Validate and Re-lex

`@loom.Parser::apply_changes` checks that the `@text_change.ChangeSet` base length matches the current source. A mismatch raises `@loom.SourceMismatch` without mutating state.

Next, Loom computes the damaged UTF-16 range and updates the token stream (`TokenInfo[T]` plus parallel start offsets):

- **`Lexer::stateless`** keeps prefix tokens, re-lexes across the damaged span, and splices back into the previous stream once boundaries realign.
- **`Lexer::stateful` / `Lexer::chunked`** tracks mode `M : Eq` and stops only when both offset and mode match the previous stream. An unclosed `/*` or code fence naturally re-lexes forward until the mode converges or EOF is reached.
- **`Lexer::whole_source`** runs the whole-file tokenizer into a `@loom.LexEmitter[T]` inside `IncrementalSession`, leaving reuse to the parser stage via `compute_effective_damage`.

Lexer errors (`UnexpectedChar`, `Invalid`, `Incomplete`) are stored in `@loom.DiagnosticSet` so parsing still proceeds.

## 2. Parse with Subtree Reuse

`SyntaxContext[T, K, S, N]` runs the grammar while tracking a reuse cursor over the previous CST and the damage window.

At each `ctx.node(kind, body)`, Loom checks whether the old tree has a candidate node where:

1. `kind` matches.
2. Its span and any lookahead tokens it read lie outside the damaged window.
3. Its token count and UTF-16 length align with the new token stream.
4. Its recorded parser state `S` matches the active `ctx.state()` by `Eq`.
5. Its recorded node-local `key? : N` matches the `key` passed to this `ctx.node` call by `Eq`.
6. Its recorded `depth_exceeded()` reach fits within `max_depth` at the current nesting depth.
7. It produced no diagnostics and contains no error node.
8. Nothing inside it asked `ctx.is_defined(name)` for a name whose definition just appeared or went away. (Names are compared by one of 32 bits, so a node is sometimes parsed again without need.)
9. If the grammar called `ctx.relex` inside it, it starts and ends in the language's own tokens, and step 1 read none of it again.

On a hit, Loom calls `@seam.TreeBuilder::reuse_node` and skips `body`. On a miss, `body` runs normally. Because `@seam.CstNode` stores no absolute start offset, the reused `let y = 2` node needs zero rewriting even though its offset shifted right by one code unit.

A language with `Definitions` parses with the names of the previous revision. If the new tree defines other names, this step runs once more over that tree, and rule 8 picks the nodes to parse again. See the [ADR](../decisions/2026-12-29-document-wide-definitions.md).

## 3. Publish a `ParseSnapshot`

Loom wraps the root `CstNode` in a `@seam.SyntaxNode` at offset `0`, merges lexer and parser diagnostics, increments `revision`, and returns a `@loom.ParseSnapshot`. Source text, syntax tree, and diagnostics always come from one consistent parse.

## 4. Update Downstream Views

Choose how much caching you need on top of `ParseSnapshot`:

- **Direct `SyntaxNode` traversal**: query spans or tokens on demand (`find_at`, `token_at_offset`, `tight_span`).
- **`@loom.CstFold[Ast]`**: folds `@seam.CstNode` bottom-up and caches results by green node equality.
- **`@loom_reactive.Parser`**: publishes the snapshot into `dowdiness/incr` so derived views (`syntax_tree()`, `diagnostics()`, `derive_ast(...)`) skip downstream work when structural `Eq` holds.

## Further Reading

- [Seam Two-Tree Model](seam-model.md)
- [Generic Parser Core](../guides/writing-a-grammar.md)
- [Choosing a Parser](../guides/choosing-a-parser.md)
