# Generic Parser Core

Writing a custom incremental parser means building damage tracking, token splicing, reuse checks, and error recovery for every language. `dowdiness/loom` handles that engine once. A grammar provides four pieces: token kinds, syntax kinds, a lexer, and a parse function.

## 1. Kind Traits

Define a token enum `T` and a syntax-kind enum `K`. Implement `@seam.ToRawKind` on both, `@loom.TokenKinds` on `T`, and `@loom.SyntaxKinds` on `K`:

```mbt nocheck
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace, Comment] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }
```

Override `SyntaxKinds::incomplete()` if your grammar separates truncated-at-EOF nodes from ordinary errors (as in JSX). Loom builds the `@seam.CstMetadataPolicy` from these traits automatically and skips trivia during `peek` and `eat` while keeping it in the CST.

## 2. Picking a Lexer

Match `@loom.Lexer[T]` to how much context a token needs:

- **`Lexer::Stateless((StringView) -> LexStep[T])`**: scans from the remaining slice alone. Best for JSON, CSS, or lambda calculus.
- **`Lexer::Stateful(StatefulLexer[T])`**: threads a mode `M : Eq` across tokens. Use `StatefulLexer(initial_mode~, step~, can_resume?)` for one token per step, or `StatefulLexer::chunked(initial_mode~, step~, can_resume?)` to emit multiple tokens per chunk via `LexEmitter[T]` (ideal for line-oriented formats like Markdown). `can_resume` marks safe resynchronization points after edits.
- **`Lexer::Batch((@diagnostic.SourceId, String) -> LexResult[T])`**: wraps an existing whole-file tokenizer.

Each `@loom.LexStep[T]` returns `Token(tok, len~)`, `Invalid(offset~, len~, message~)`, `Incomplete(expected~)`, or `Done`. All lengths are UTF-16 code units.

## 3. Parsing with `SyntaxContext[T, K]`

The parse function takes `(SyntaxContext[T, K]) -> Unit`. All internal cursor and reuse state is private; grammars work strictly through `SyntaxContext` methods.

### Tokens and Nodes

- **Inspect**: `peek()`, `peek_ahead(n)`, `peek_past(pred)`, `at(tok)`, `at_immediately(tok)`, `at_eof()`, `current_text()`, `current_range()`.
- **Consume**: `bump(kind)`, `eat(tok, as_~)`, `expect(tok, as_~)`, `expect_immediately(tok, as_~)`, `bump_while(pred, as_~)`, `insert_empty(kind)`.
- **Nodes**: wrap productions in `ctx.node(kind, body)`. On an incremental hit, Loom splices the old `CstNode` and skips `body`. Both hits and misses return a `CompletedMarker`.

For left-associative expressions (`1 + 2 + 3`), parse the left operand first, then wrap its marker when an operator appears:

```mbt nocheck
let mut lhs = parse_primary(ctx)
while ctx.at(Plus) {
  lhs = ctx.wrap(lhs, BinaryExpr, fn() {
    ctx.bump(PlusToken)
    let _ = parse_primary(ctx)
  })
}
```

### Speculation

When one token of lookahead is not enough:

- `ctx.lookahead(body)` runs `body`, returns its value, and always rolls back parser state. Use it for predicates.
- `ctx.try_parse(body)` commits on success, or rolls back and returns `None` when `body` raises `@loom.Backtrack`.

### Error Recovery

Keep parsing on broken input so editors still get a tree:

- `ctx.recover(kind, sync_at~, body)` catches `@loom.Recover` (raised by `expect_or_recover`), skips tokens until `sync_at` matches, wraps the skipped run in an error node, and closes `kind`.
- `ctx.skip_until(pred)` and `ctx.skip_until_balanced(is_open, is_close)` skip unexpected tokens into an error node.
- `ctx.bump_as_error()` consumes one bad token as an error leaf.
- `error_at`, `error_at_current`, `error_expected`, and `report` record diagnostics without stopping the parse.

### Context-Sensitive Reuse (`ReuseScope`)

Sometimes identical tokens parse differently depending on surrounding state—for example, `x { ... }` being a struct literal in an expression but a variable plus block in an `if` condition. Reusing a node across those two contexts would diverge from a full parse.

Guard context-dependent regions with `ctx.with_reuse_scope(scope, body)`:

```mbt nocheck
let scope = @loom.ReuseScope(allow_struct_literal)
ctx.with_reuse_scope(scope, fn() { parse_expr(ctx) })
```

`ReuseScope` accepts any `C : Hash` and an optional `parent? : ReuseScope`. Loom rejects reuse whenever the enclosing scope changed.

## 4. Assembling `Language[T, K]`

Bundle the lexer and parse function once at module level:

```mbt nocheck
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_root,
  reuse_threshold=64,
  max_errors=100,
)
```

Share this single `Language[T, K]` across `parse_once`, `@loom.Parser`, and `@reactive.ReactiveParser`.

## Reference Grammars

- [`grammars/lambda/`](../../grammars/lambda/) — recursive descent + typed `SyntaxNode` views
- [`grammars/json/`](../../grammars/json/) — `Lexer::Stateless` + `CstFold`
- [`grammars/markdown/`](../../grammars/markdown/) — `StatefulLexer::chunked`
- [`grammars/moonbit/`](../../grammars/moonbit/) — `Lexer::Batch`
