# Lexer Guidelines

All offsets and token lengths in Loom are **UTF-16 code-unit counts**, matching MoonBit's `String` indexing. Keep scans Unicode-safe: never advance over arbitrary text with `pos + 1`, or you risk splitting non-BMP characters such as emoji.

## Choosing a Lexer Shape

Use the simplest `@loom.Lexer[T]` variant that captures your language's lexical rules:

- **`Lexer::Stateless((LexCursor) -> LexStep[T])`**: each token depends only on the remaining input read via `@loom.LexCursor`. Use `cur.at(offset)`, `cur.starts_with(prefix)`, `cur.range_equals(start, end, expected)`, `cur.skip_while(start, pred)`, `cur.next_cu_len(offset)`, and `cur.text(start, end)` so Loom tracks exact lookahead extent automatically with zero per-token allocation.
- **`Lexer::Stateful(StatefulLexer[T])`**: threads an explicit mode `M : Eq` across tokens (`(LexCursor, M) -> (LexStep[T], M)`). On an edit, Loom rewinds past any overlapping lookahead and re-lexes forward until both offset and mode match the previous stream.
- **`Lexer::Batch((String, @diagnostic.SourceId) -> LexResult[T])`**: adapts an existing whole-file tokenizer into `@loom.TokenInfo[T]` and an optional `@loom.DiagnosticSet`.

## Handling Context-Dependent Tokens

When the same delimiter has different meanings depending on surrounding context (for example, raw HTML `<script>` bodies, Markdown fenced code blocks, or quoted strings with different rules), keep that decision in the lexer's mode `M : Eq` rather than re-slicing source text inside the parser.

```mbt nocheck
pub let lexer : @loom.Lexer[Token] = @loom.Lexer::Stateful(
  @loom.StatefulLexer(
    initial_mode=Normal,
    step=lex_step,
    can_resume=fn(mode) { mode == Normal },
  ),
)
```

### Multi-Token Decisions (`StatefulLexer::chunked`)

Incremental convergence assumes a token depends only on its mode and the characters starting at its own offset. When deciding one token requires reading ahead (such as a Markdown line-start rule that inspects the rest of the line), use `StatefulLexer::chunked`:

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
- Batch external lexer adapter: [`grammars/moonbit/`](../../grammars/moonbit/)
