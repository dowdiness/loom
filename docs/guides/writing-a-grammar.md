# Generic Parser Core

A Loom grammar is one `@loom.Language[T, K]` value built from three required parts:

1. **Kind traits** (`TokenKinds`, `SyntaxKinds`) telling Loom which tokens are trivia, EOF, or errors.
2. **A lexer** (`Lexer[T]`) turning source text into tokens.
3. **A parse function** `(SyntaxContext[T, K, S, N]) -> Unit` building CST nodes (`S = Unit, N = Unit` for stateless grammars).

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

For languages where each token depends only on the remaining source, use `Lexer::stateless((LexCursor) -> LexStep[T])`. Read source characters through `LexCursor` (`at`, `is_eof`, `starts_with`, `range_equals`, `text`, `next_cu_len`, `skip_while`), which automatically tracks lookahead extent so incremental re-lexing rewinds accurately. Return `@loom.LexStep::Token(tok, len~)`, `UnexpectedChar(message~)`, `Invalid(offset~, len~, message~)`, or `Incomplete(expected~)`. Loom calls the step only while input remains. All lengths are UTF-16 code units.

### 3. Build Nodes with `SyntaxContext[T, K, S, N]`

Use four core methods for most recursive-descent rules:

- `ctx.peek()` / `ctx.at(tok)` / `ctx.at_eof()` — inspect the next non-trivia token.
- `ctx.bump(kind?)` / `ctx.eat(tok, kind?, immediately?)` / `ctx.expect(tok, kind?, immediately?)` — consume tokens (defaulting to `token_kind`, recording a diagnostic on `expect` mismatch).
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
  lexer=@loom.Lexer::stateless(lex_step),
  parse=parse_root,
)
```

Optional tuning parameters: `reuse_threshold?`, `max_errors?`, `max_depth?`, and `definitions?`.

## When Your Grammar Needs More

### Stateful, Chunked, and Whole-Source Lexers

- **`Lexer::stateful` / `Lexer::chunked`**: thread a mode `M : Eq` across tokens (e.g. HTML tags, Markdown fences). Single-token steps take `(LexCursor, M) -> (LexStep[T], M)`. Use `Lexer::chunked` with `(LexCursor, M, LexEmitter[T]) -> M` when one step emits several tokens. Pass `can_resume` to mark safe resynchronization points.
- **`Lexer::whole_source((String, LexEmitter[T]) -> Unit)`**: wraps an existing whole-file tokenizer via `LexEmitter[T]`.

### Reading Text with Another Lexer (`relex`)

Sometimes only the parser knows how to split the text that comes next. `/` divides or starts a regular expression; `>>` is a shift or closes two type arguments; the text of a template continues behind `}`. `ctx.relex(lexer)` reads it again with another `Lexer[T]` over the same token type. `peek`, `bump`, and all other methods then see the new tokens.

Leave out `until` when the other lexer decides where its token ends. It reads one token, and your own lexer goes on behind it in the mode it was in:

```mbt nocheck
let single_close : @loom.Lexer[Token] = @loom.Lexer::stateless(_ => Token(Greater, len=1))

// In the rule for type arguments: `>>` becomes `>` and `>`.
if ctx.at(ShiftRight) {
  ctx.relex(single_close)
}
ctx.expect(Greater)
```

Pass `until` when you know the extent but not the content, as for an embedded language. The other lexer reads everything in front of the first token that `until` accepts, as if that were a whole source:

```mbt nocheck
ctx.expect(StyleOpen)
ctx.relex(css_lexer, until=token => token is StyleClose)
parse_declarations(ctx)
ctx.expect(StyleClose)
```

- The lexer starts behind leading trivia. Pass `immediately=true` where blanks are content, as in template text.
- After an edit, a node with such text inside is reused as a whole or parsed again. Nodes that start or end in it are always parsed again. So keep the text small, or give each piece a node around it.
- Declare the other lexer once, with a top-level `let`. If a rollback of `lookahead` or `try_parse` leads to the same call again, the tokens from the first time are used, but only for the same lexer value.
- The text is read again on every parse that gets there. Prefer the main lexer for whatever it can decide on its own.
- Without `until`, the lexer that is interrupted cannot be a `Lexer::whole_source`, because it has to go on in the middle of the source.
- Inside a range, another `until` can look past the end of that range. Let it accept the end of the outer range, too.

### Lookahead and Backtracking

- `ctx.peek_ahead(n)` / `ctx.peek_past(pred)` / `ctx.at(tok, immediately=true)` — bounded lookahead or trivia-sensitive checks.
- `ctx.lookahead(body)` — runs a predicate and always rolls back parser state.
- `ctx.try_parse(body)` — commits on success, or rolls back and returns `None` on `raise @loom.Backtrack`.

### Error Recovery

- `ctx.recover(kind, sync_at~, body)` — catches `@loom.Recover`, skips until `sync_at`, wraps skipped tokens in an error node, and closes `kind`.
- `ctx.skip_until(pred)` / `ctx.skip_until_balanced(open, close)` / `ctx.bump_as_error()` — manual recovery primitives.
- `error_at`, `error_at_current`, `error_expected`, `report` — emit diagnostics without aborting. Override `SyntaxKinds::incomplete()` to distinguish EOF truncation from general errors.

### Context-Sensitive Reuse (`Language::stateful`)

If the same tokens parse differently depending on grammar context, construct the language with `Language::stateful(lexer~, initial_state~, parse~)` where `S : Eq` is inherited context and `N : Eq` is an optional node-local key (`Unit` when unused):

- **Inherited state (`S`)**: read with `ctx.state()` and replace for a region with `ctx.with_state(next, body)` (for example, disallowing struct literals in an `if` condition or carrying enclosing Markdown block containers). Every node records the active `S` and reuses an earlier node only when `Eq` holds.
- **Node-local key (`N`)**: pass `key=value` to `ctx.node(kind, key=value, body)` or `ctx.recover(kind, sync_at~, key=value, body)` when an input affects only that node and must not leak to children (for example, Pratt `min_prec` on a binary expression or `allow_empty` on a parameter list).

```mbt nocheck
ctx.with_state({ ..ctx.state(), allow_struct_literal: false }, () => {
  parse_expr(ctx)
})
```

`with_state` replaces the active state and restores the previous one on return or error. Both `S` and `N` are retained in reuse metadata across edits and must be immutable. Do not share a `SyntaxKind` between `ctx.wrap` (which always records `node_key = None`) and a `ctx.node` that uses a different key or state. The same holds if the decision to wrap depended on `ctx.is_defined` or on tokens behind the wrapper: `ctx.node` could then reuse a wrapper that is out of date.

### Nesting Limits (`max_depth` and `depth_exceeded`)

Pass `max_depth=512` to `Language` / `Language::stateful` and guard recursive rules with `if ctx.depth_exceeded() { ... }`. `max_depth` limits simultaneously open nodes (`node` / `wrap`), not the total CST height produced by iterative left-recursive `wrap` loops. Loom records the deepest nesting depth checked inside each reusable subtree and rejects reuse only when placing that subtree at the current depth would exceed `max_depth`, keeping reuse intact below the limit.

Measure the limit instead of copying 512: code that walks the finished tree recurses too, and JavaScript has the smallest stack. Markdown uses 255 because its HTML and mdast output overflow Node's default stack between 400 and 600.

### Names Defined Elsewhere (`Definitions` and `is_defined`)

Use this when text means something else depending on whether a name is defined anywhere in the document, even further down (Markdown's reference links). Pass `definitions=Definitions(names~, may_occur?)` and ask `ctx.is_defined(name)`:

- `names` lists the defined names of a finished `@seam.CstNode`. It runs after every edit, so skip nodes that cannot contain a definition.
- `may_occur` is a quick test of the source text. Where it returns `false`, the document is parsed only once.

A full parse runs your parser twice, first only to collect the names. Then `ctx.collecting_definitions()` is `true` and `is_defined` always answers `false`, so skip the structure of text that cannot contain a definition. After an edit that adds or removes a definition, the nodes that asked for its name and the nodes around them are parsed again.

Whether something is a definition must not depend on `is_defined`. Error recovery can break this by accident, if it starts only for an undefined name and then skips over a definition. Test with edits that add, remove and rename definitions.

### What a Node Body May Touch

A reused node's `body` does not run, so an incremental parse matches a full parse only if both rules hold. They also apply to `ctx.recover`; the body of `ctx.wrap` always runs.

1. **Write nothing that later code needs.** A captured `let mut result` keeps its initial value on reuse. Only write to outer state when the caller restores or recomputes it from the position after the node (or reports errors inside the node, which disables reuse).
2. **Read nothing untracked.** Everything `body` reads besides `kind` and tokens read through `ctx` must be determined by `ctx.state()`, `key`, `ctx.depth_exceeded()`, or `ctx.is_defined(name)`. Do not depend on untracked parameters, captured variables, or absolute offsets such as `ctx.current_range()` returns: a reused node can move.

A body can also run without its node being kept: `ctx.try_parse` rolls back parser state but not captured variables, and `ctx.lookahead` always runs the body.

Check a grammar with `@testing.assert_changes_match_full_parse`, and add it to the random edits in [`incremental_parity_test.mbt`](../../tests/reactive_integration/incremental_parity_test.mbt).

## Reference Grammars

- [`grammars/lambda/`](../../grammars/lambda/) — recursive descent + typed `SyntaxNode` views
- [`grammars/json/`](../../grammars/json/) — `Lexer::stateless` + `CstFold`
- [`grammars/markdown/`](../../grammars/markdown/) — `Lexer::chunked`
- [`grammars/moonbit/`](../../grammars/moonbit/) — `Lexer::whole_source`

---

## Lexer Guidelines

All offsets and token lengths in Loom are **UTF-16 code-unit counts**, matching MoonBit's `String` indexing. Keep scans Unicode-safe: never advance over arbitrary text with `pos + 1`, or you risk splitting non-BMP characters such as emoji.

## Choosing a Lexer Shape

Use the simplest `@loom.Lexer[T]` constructor that captures your language's lexical rules:

- **`Lexer::stateless((LexCursor) -> LexStep[T])`**: each token depends only on the remaining input read via `@loom.LexCursor`. Use `cur.at(offset)`, `cur.starts_with(prefix)`, `cur.range_equals(start, end, expected)`, `cur.skip_while(start, pred)`, `cur.next_cu_len(offset)`, and `cur.text(start, end)` so Loom tracks exact lookahead extent automatically with zero per-token allocation.
- **`Lexer::stateful`**: threads an explicit mode `M : Eq` across tokens (`(LexCursor, M) -> (LexStep[T], M)`). On an edit, Loom rewinds past any overlapping lookahead and re-lexes forward until both offset and mode match the previous stream.
- **`Lexer::whole_source((String, LexEmitter[T]) -> Unit)`**: adapts an existing whole-file tokenizer via `@loom.LexEmitter[T]`.

## Handling Context-Dependent Tokens

When the same delimiter has different meanings depending on surrounding context (for example, raw HTML `<script>` bodies, Markdown fenced code blocks, or quoted strings with different rules), keep that decision in the lexer's mode `M : Eq` rather than re-slicing source text inside the parser.

```mbt nocheck
pub let lexer : @loom.Lexer[Token] = @loom.Lexer::stateful(
  initial_mode=Normal,
  step=lex_step,
  can_resume=fn(mode) { mode == Normal },
)
```

### Multi-Token Decisions (`Lexer::chunked`)

Incremental convergence assumes a token depends only on its mode and the characters starting at its own offset. When deciding one token requires reading ahead (such as a Markdown line-start rule that inspects the rest of the line), use `Lexer::chunked`:

- `step` takes `(LexCursor, M, LexEmitter[T])` and returns the next `M`; `LexCursor` tracks the chunk's lookahead extent automatically.
- Emit every token covered by that decision in one chunk (`emitter.token`, `emitter.invalid`, `emitter.incomplete`).
- Interior tokens inside a chunk are never used as resynchronization points.
- Return `false` from `can_resume(mode)` for modes that depend on outer context so re-lexing restarts only at safe boundaries.

## Errors and Progress

Return errors as data instead of aborting lexing:

- `LexStep::UnexpectedChar(message~)` reports a character that starts no token. Loom measures the character and appends it to the message.
- `LexStep::Invalid(offset~, len~, message~)` reports a malformed token, such as a bad escape inside a string, and advances past the bad span.
- `LexStep::Incomplete(expected~)` records an unterminated construct at EOF (such as an unclosed string or comment).

Loom calls a step only while input remains, so a step needs no end-of-input case.

## In-Repo Examples

- Stateless `LexCursor` lexing: [`grammars/json/`](../../grammars/json/), [`grammars/lambda/`](../../grammars/lambda/)
- Chunked stateful lexing: [`grammars/markdown/internal/lexer/lexer.mbt`](../../grammars/markdown/internal/lexer/lexer.mbt)
- Stateful raw text & opaque braces: [`grammars/html/lexer.mbt`](../../grammars/html/lexer.mbt), [`grammars/jsx/lexer.mbt`](../../grammars/jsx/lexer.mbt)
- Whole-source external lexer adapter: [`grammars/moonbit/`](../../grammars/moonbit/)
