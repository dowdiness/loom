# Generic Parser Core

A Loom grammar is one `@loom.Language[T, K]` value built from three required parts:

1. **Kind traits** (`TokenKinds`, `SyntaxKinds`) telling Loom which tokens are trivia, EOF, or errors.
2. **A lexer** (`Lexer[T]`) turning source text into tokens.
3. **A parse function** `(SyntaxContext[T, K]) -> Unit` building CST nodes.

Loom handles damage tracking, token splicing, subtree reuse, and diagnostics automatically.

## Core Path (Stateless Grammar)

### 1. Implement Kind Traits

Define a token enum `T` and syntax-kind enum `K`, implement `@seam.ToRawKind` on both, then implement `@loom.TokenKinds` and `@loom.SyntaxKinds`:

```mbt nocheck
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace, Comment] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }
```

Loom derives the `@seam.CstMetadataPolicy` from these traits and skips trivia during `peek` and `eat` while keeping it in the CST.

### 2. Write a Stateless Lexer

For languages where each token depends only on the remaining `StringView`, use `Lexer::Stateless`. Return `@loom.LexStep::Token(tok, len~)`, `Invalid(offset~, len~, message~)`, `Incomplete(expected~)`, or `Done`. All lengths are UTF-16 code units.

### 3. Build Nodes with `SyntaxContext[T, K]`

Use four core methods for most recursive-descent rules:

- `ctx.peek()` / `ctx.at(tok)` / `ctx.at_eof()` — inspect the next non-trivia token.
- `ctx.bump(kind)` / `ctx.eat(tok, as_~)` / `ctx.expect(tok, as_~)` — consume tokens (recording a diagnostic on `expect` mismatch).
- `ctx.node(kind, body)` — open a reuse-aware node. On an incremental hit, Loom splices the old `CstNode` and skips `body`.
- `ctx.wrap(marker, kind, body)` — retroactively wrap a `CompletedMarker` for left-associative operators (`1 + 2 + 3`):

```mbt nocheck
let mut lhs = parse_primary(ctx)
while ctx.at(Plus) {
  lhs = ctx.wrap(lhs, BinaryExpr, fn() {
    ctx.bump(PlusToken)
    let _ = parse_primary(ctx)
  })
}
```

### 4. Assemble `Language[T, K]`

Create one module-level `Language[T, K]` and share it across `parse_once`, `@loom.Parser`, and `@reactive.ReactiveParser`:

```mbt nocheck
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_root,
)
```

Optional tuning parameters: `reuse_threshold?` and `max_errors?`.

## When Your Grammar Needs More

### Stateful and Batch Lexers

- **`Lexer::Stateful(StatefulLexer[T])`**: threads a mode `M : Eq` across tokens (e.g. HTML tags, Markdown fences). Use `StatefulLexer::chunked` with `LexEmitter[T]` when one step emits several tokens. Pass `can_resume?` to mark safe resynchronization points.
- **`Lexer::Batch((@diagnostic.SourceId, String) -> LexResult[T])`**: wraps an existing whole-file tokenizer.

### Lookahead and Backtracking

- `ctx.peek_ahead(n)` / `ctx.peek_past(pred)` / `ctx.at_immediately(tok)` — bounded lookahead or trivia-sensitive checks.
- `ctx.lookahead(body)` — runs a predicate and always rolls back parser state.
- `ctx.try_parse(body)` — commits on success, or rolls back and returns `None` on `raise @loom.Backtrack`.

### Error Recovery

- `ctx.recover(kind, sync_at~, body)` — catches `@loom.Recover` (from `expect_or_recover`), skips until `sync_at`, wraps skipped tokens in an error node, and closes `kind`.
- `ctx.skip_until(pred)` / `ctx.skip_until_balanced(open, close)` / `ctx.bump_as_error()` — manual recovery primitives.
- `error_at`, `error_at_current`, `error_expected`, `report` — emit diagnostics without aborting. Override `SyntaxKinds::incomplete()` to distinguish EOF truncation from general errors.

### Context-Sensitive Reuse (`ReuseScope`)

If the same tokens parse differently depending on enclosing state (such as struct literals disallowed in an `if` condition), wrap the region in `ctx.with_reuse_scope(scope, body)`:

```mbt nocheck
let scope = @loom.ReuseScope(allow_struct_literal)
ctx.with_reuse_scope(scope, fn() { parse_expr(ctx) })
```

Loom rejects reuse whenever the enclosing `ReuseScope` changed.

## Reference Grammars

- [`grammars/lambda/`](../../grammars/lambda/) — recursive descent + typed `SyntaxNode` views
- [`grammars/json/`](../../grammars/json/) — `Lexer::Stateless` + `CstFold`
- [`grammars/markdown/`](../../grammars/markdown/) — `StatefulLexer::chunked`
- [`grammars/moonbit/`](../../grammars/moonbit/) — `Lexer::Batch`
