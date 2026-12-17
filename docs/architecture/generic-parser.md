# Generic Parser Core

Writing a hand-rolled incremental parser from scratch means re-implementing damage tracking, token-stream splicing, subtree reuse validation, error recovery, and CST construction for every language. `dowdiness/loom` factors that machinery into a language-agnostic core so a grammar author supplies only four things: token kinds, syntax kinds, a lexer, and a recursive-descent parse function.

## Step 1: Token and Syntax Kind Traits

Every language defines two enums—one for tokens (`T`) and one for CST node/leaf kinds (`K`)—and implements `@seam.ToRawKind` on both, plus `@loom.TokenKinds` on `T` and `@loom.SyntaxKinds` on `K`:

```mbt nocheck
pub impl @loom.TokenKinds for Token with eof() { Eof }
pub impl @loom.TokenKinds for Token with error() { Error }
pub impl @loom.TokenKinds for Token with trivia() { [Whitespace, Comment] }

pub impl @loom.SyntaxKinds for SyntaxKind with root() { SourceFile }
pub impl @loom.SyntaxKinds for SyntaxKind with error() { ErrorNode }
```

`SyntaxKinds` also has a default `incomplete()` method; override it when your grammar distinguishes truncated-at-EOF nodes from general syntax errors (as in streaming parsers like JSX).

From `TokenKinds::trivia()` and `SyntaxKinds::error()` / `incomplete()`, Loom constructs the `@seam.CstMetadataPolicy` automatically. The parser skips trivia tokens transparently during `peek` and `eat`, while attaching them to the lossless CST so formatting and exact source reconstruction still work.

## Step 2: Defining the Lexer

`Lexer[T]` offers three constructors matching how context-dependent your language's lexical rules are:

### `Lexer::Stateless`

```mbt nocheck
let lexer : @loom.Lexer[Token] = @loom.Lexer::Stateless(fn(view : StringView) -> @loom.LexStep[Token] {
  ...
})
```

Each step inspects the remaining `StringView` and returns a `@loom.LexStep[T]`:

- `Token(tok, len~)` — consume `len` UTF-16 code units and emit `tok`
- `Invalid(offset~, len~, message~)` — emit an error token and record a lexer diagnostic
- `Incomplete(expected~)` — mark an unterminated construct at EOF (e.g., an unclosed string)
- `Done` — end of input

Because a stateless step depends only on the slice starting at the current offset, Loom can re-lex narrowly around any edit and resynchronize as soon as token boundaries match the prior stream.

### `Lexer::Stateful`

Some languages cannot tokenize from a single slice alone: Markdown distinguishes line-start block markers from inline text and fenced code blocks; HTML switches modes inside tags and `<script>` bodies. `@loom.StatefulLexer[T]` threads an explicit mode `M : Eq`:

- **`StatefulLexer(initial_mode~, step~, can_resume?)`**: `step` takes `(StringView, M)` and returns `(LexStep[T], M)`.
- **`StatefulLexer::chunked(initial_mode~, step~, can_resume?)`**: `step` takes `(StringView, M, LexEmitter[T])` and returns the next `M`, emitting multiple tokens (`emitter.token`, `emitter.invalid`, `emitter.incomplete`) per chunk—ideal for line-oriented formats.

The optional `can_resume : (M) -> Bool` predicate tells Loom which mode boundaries are safe resynchronization points when re-lexing after an edit.

### `Lexer::Batch`

When a language already has a standalone tokenizer (for instance, reusing an official compiler lexer), wrap it in `Lexer::Batch(fn(source_id, source) -> LexResult[T])`. Build the `@loom.LexResult[T]` from `ArrayView[TokenInfo[T]]` and an optional `@loom.DiagnosticSet`.

## Step 3: Writing the Grammar with `SyntaxContext[T, K]`

The parse function has signature `(SyntaxContext[T, K]) -> Unit`. `SyntaxContext` hides the underlying token cursor, reuse state, diagnostics buffer, and `TreeBuilder` behind methods so grammars cannot accidentally break reuse invariants.

### Inspecting and Consuming Tokens

- `peek()` returns the next non-trivia token; `peek_ahead(n)` looks `n` non-trivia tokens ahead; `peek_past(pred)` skips tokens matching `pred` without consuming.
- `at(tok)` tests the current non-trivia token; `at_immediately(tok)` tests the very next raw token without skipping trivia (useful when whitespace is significant, such as `a` followed immediately by `(`).
- `at_eof()` reports whether no non-trivia tokens remain.
- `current_text()` and `current_range()` return the zero-copy `StringView` and `@diagnostic.TextRange` of the current token.
- `bump(kind)` consumes the current token as CST leaf `kind`; `eat(tok, as_~)` consumes only on match and returns `Bool`; `bump_while(pred, as_~)` consumes a run of matching tokens.
- `expect(tok, as_~)` and `expect_immediately(tok, as_~)` consume on match, or record a diagnostic and emit a synthetic placeholder on mismatch. `insert_empty(kind)` emits an explicit empty leaf.

### Building Nodes and Enabling Reuse

`ctx.node(kind, body)` is the primary building block. Before executing `body`, Loom checks whether an untouched node of `kind` from the previous parse can be reused at this position. On a hit, `body` does not run at all and the old `CstNode` is spliced straight into the new tree. On a miss, `body` runs inside a fresh node frame. Both paths return a `CompletedMarker`.

For left-associative expressions (`1 + 2 + 3`) or postfix chains (`f(x).y`), parse the left operand first, keep its `CompletedMarker`, and wrap it retroactively when an operator follows:

```mbt nocheck
let mut lhs = parse_primary(ctx)
while ctx.at(Plus) {
  lhs = ctx.wrap(lhs, BinaryExpr, fn() {
    ctx.bump(PlusToken)
    let _ = parse_primary(ctx)
  })
}
```

### Speculation: `lookahead` vs. `try_parse`

When a single token of lookahead is not enough to choose a production:

- **`ctx.lookahead(fn() { ... })`** runs a closure, returns its result, and always rolls back parser state (position, emitted events, diagnostics). Use it for pure predicates.
- **`ctx.try_parse(fn() { ... })`** commits if the closure succeeds, or rolls back and returns `None` if the closure raises `@loom.Backtrack`.

### Error Recovery

A grammar should always consume input and produce a usable CST, even on broken code:

- **`ctx.recover(kind, sync_at~, fn() { ... })`** wraps a fallible node body. Inside it, `ctx.expect_or_recover(tok, as_~)` raises `@loom.Recover` on mismatch; `recover` catches it, skips tokens until `sync_at` matches, wraps the skipped tokens in an error node, and closes `kind`.
- **`ctx.skip_until(pred)`** and **`ctx.skip_until_balanced(is_open, is_close)`** skip unexpected tokens (respecting balanced delimiters in the latter) into an error node and return the count skipped.
- **`ctx.bump_as_error()`** consumes a single unexpected token as an error leaf.
- **`ctx.error_at(range, msg, code?)`**, **`ctx.error_at_current(msg, code?)`**, **`ctx.error_expected(expected, code?)`**, and **`ctx.report(diag)`** record structured diagnostics without aborting the parse.

### Context-Sensitive Reuse (`ReuseScope`)

What if the same token sequence parses differently depending on enclosing grammar state—for example, `x { ... }` being a struct literal in an expression statement but a variable followed by a block in an `if` condition?

If Loom reused a node parsed inside one context when it moved into the other, the incremental parse would diverge from a full parse. Wrap context-dependent regions in `ctx.with_reuse_scope(scope, body)`:

```mbt nocheck
let scope = @loom.ReuseScope(allow_struct_literal)
ctx.with_reuse_scope(scope, fn() {
  parse_expr(ctx)
})
```

`ReuseScope` accepts any `C : Hash` value and an optional `parent? : ReuseScope` to compose nested states. Loom keys reuse candidates on the active `ReuseScope`, rejecting reuse whenever the enclosing grammar context changed.

## Step 4: Assembling `Language[T, K]`

Combine the lexer and parse function into one immutable `@loom.Language[T, K]` value:

```mbt nocheck
pub let language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(lex_step),
  parse=parse_root,
  reuse_threshold=64,
  max_errors=100,
)
```

`reuse_threshold` sets the minimum token count or size threshold for reuse heuristics, and `max_errors` caps diagnostic noise on severely malformed files. Create `Language[T, K]` once at module level and share it across `parse_once`, `@loom.Parser`, and `@reactive.ReactiveParser`.

## Reference Grammars

- [`grammars/lambda/`](../../grammars/lambda/) — clean recursive-descent grammar with typed `SyntaxNode` views
- [`grammars/json/`](../../grammars/json/) — stateless lexer and `CstFold` lowering
- [`grammars/markdown/`](../../grammars/markdown/) — `StatefulLexer::chunked` with line-start, inline, and fenced-code modes
- [`grammars/moonbit/`](../../grammars/moonbit/) — `Lexer::Batch` adapter for an external tokenizer
