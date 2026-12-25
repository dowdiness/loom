# Generic Parser Core

A Loom grammar is one `@loom.Language[T, K]` value built from three required parts:

1. **Kind traits** (`TokenKinds`, `SyntaxKinds`) telling Loom which tokens are trivia, EOF, or errors.
2. **A lexer** (`Lexer[T]`) turning source text into tokens.
3. **A parse function** `(SyntaxContext[T, K, S]) -> Unit` building CST nodes (`S = Unit` for stateless grammars).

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

Loom derives the `@seam.SyntaxPolicy` from these traits and skips trivia during `peek` and `eat` while keeping it in the CST.

### 2. Write a Stateless Lexer

For languages where each token depends only on the remaining `StringView`, use `Lexer::Stateless`. Return `@loom.LexStep::Token(tok, len~)`, `Invalid(offset~, len~, message~)`, `Incomplete(expected~)`, or `Done`. All lengths are UTF-16 code units.

### 3. Build Nodes with `SyntaxContext[T, K, S]`

Use four core methods for most recursive-descent rules:

- `ctx.peek()` / `ctx.at(tok)` / `ctx.at_eof()` — inspect the next non-trivia token.
- `ctx.bump(kind)` / `ctx.eat(tok, as_~)` / `ctx.expect(tok, as_~)` — consume tokens (recording a diagnostic on `expect` mismatch).
- `ctx.node(kind, body)` — open a reuse-aware node. On an incremental hit, Loom splices the old `CstNode` and skips `body`; see [What a node body may touch](#what-a-node-body-may-touch).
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

Create one module-level `Language[T, K]` and share it across `parse_once`, `@loom.Parser`, and `@loom_reactive.Parser`:

```mbt nocheck
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_root,
)
```

Optional tuning parameters: `reuse_threshold?`, `max_errors?`, and `max_depth?`.

## When Your Grammar Needs More

### Stateful and Batch Lexers

- **`Lexer::Stateful(StatefulLexer[T])`**: threads a mode `M : Eq` across tokens (e.g. HTML tags, Markdown fences). Use `StatefulLexer::chunked` with `LexEmitter[T]` when one step emits several tokens. Pass `can_resume?` to mark safe resynchronization points.
- **`Lexer::Batch((String, @diagnostic.SourceId) -> LexResult[T])`**: wraps an existing whole-file tokenizer.

### Lookahead and Backtracking

- `ctx.peek_ahead(n)` / `ctx.peek_past(pred)` / `ctx.at_immediately(tok)` — bounded lookahead or trivia-sensitive checks.
- `ctx.lookahead(body)` — runs a predicate and always rolls back parser state.
- `ctx.try_parse(body)` — commits on success, or rolls back and returns `None` on `raise @loom.Backtrack`.

### Error Recovery

- `ctx.recover(kind, sync_at~, body)` — catches `@loom.Recover` (from `expect_or_recover`), skips until `sync_at`, wraps skipped tokens in an error node, and closes `kind`.
- `ctx.skip_until(pred)` / `ctx.skip_until_balanced(open, close)` / `ctx.bump_as_error()` — manual recovery primitives.
- `error_at`, `error_at_current`, `error_expected`, `report` — emit diagnostics without aborting. Override `SyntaxKinds::incomplete()` to distinguish EOF truncation from general errors.

### Context-Sensitive Reuse (`Language::stateful`)

If the same tokens parse differently depending on enclosing grammar state (such as struct literals disallowed in an `if` condition, or operator precedence), construct the language with `Language::stateful(lexer~, initial_state~, parse~)` where `S : Eq`.

Read the active state with `ctx.state()` and replace it for a region with `ctx.with_state(next, body)`:

```mbt nocheck
ctx.with_state({ ..ctx.state(), allow_struct_literal: false }, () => {
  parse_expr(ctx)
})
```

`with_state` replaces the active state and restores the previous one on return or error. Every node records the state active on entry and reuses an earlier node only when `Eq` holds, so grammar behaviour and reuse keys share a single source of truth.

### Nesting Limits (`max_depth` and `depth_exceeded`)

Pass `max_depth=512` to `Language` / `Language::stateful` and guard recursive rules with `if ctx.depth_exceeded() { ... }`. `max_depth` limits simultaneously open nodes (`node` / `wrap`), not the total CST height produced by iterative left-recursive `wrap` loops. Loom records the deepest nesting depth checked inside each reusable subtree and rejects reuse only when placing that subtree at the current depth would exceed `max_depth`, keeping reuse intact below the limit.

### What a Node Body May Touch

A reused node's `body` does not run, so an incremental parse matches a full parse only if both rules hold. They also apply to `ctx.recover`; the body of `ctx.wrap` always runs.

1. **Write nothing that later code needs.** A captured `let mut result` keeps its initial value on reuse. Derive values from the position after the node, or report errors inside it: a node with a diagnostic is never reused.
2. **Read nothing untracked.** Tokens read through `ctx`, `ctx.state()`, and `ctx.depth_exceeded()` are tracked automatically. Do not depend on untracked parameters, captured variables, or absolute offsets such as `ctx.current_range()` returns: a reused node can move.

A body can also run without its node being kept: `ctx.try_parse` rolls back parser state but not captured variables, and `ctx.lookahead` always runs the body.

Check a grammar with `@testing.assert_changes_match_full_parse`, and add it to the random edits in [`incremental_parity_test.mbt`](../../tests/reactive_integration/incremental_parity_test.mbt).

## Reference Grammars

- [`grammars/lambda/`](../../grammars/lambda/) — recursive descent + typed `SyntaxNode` views
- [`grammars/json/`](../../grammars/json/) — `Lexer::Stateless` + `CstFold`
- [`grammars/markdown/`](../../grammars/markdown/) — `StatefulLexer::chunked`
- [`grammars/moonbit/`](../../grammars/moonbit/) — `Lexer::Batch`
