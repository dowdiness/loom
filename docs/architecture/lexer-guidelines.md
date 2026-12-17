# Lexer Guidelines

All offsets and token lengths in Loom are **UTF-16 code-unit counts**, matching MoonBit's `String` indexing. Keep scans Unicode-safe: never advance over arbitrary text with `pos + 1`, or you risk splitting non-BMP characters such as emoji.

## Choosing a Lexer Shape

Use the simplest `@loom.Lexer[T]` variant that captures your language's lexical rules:

- **`Lexer::Stateless((StringView) -> LexStep[T])`**: each token depends only on the remaining slice. Use `StringView` pattern matching to dispatch keywords, operators, and delimiters cleanly.
- **`Lexer::Stateful(StatefulLexer[T])`**: threads an explicit mode `M : Eq` across tokens. On an edit, Loom re-lexes forward until both offset and mode match the previous stream.
- **`Lexer::Batch((@diagnostic.SourceId, String) -> LexResult[T])`**: adapts an existing whole-file tokenizer into `@loom.TokenInfo[T]` and an optional `@loom.DiagnosticSet`.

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

- `step` takes `(StringView, M, LexEmitter[T])` and returns the next `M`.
- Emit every token covered by that decision in one chunk (`emitter.token`, `emitter.invalid`, `emitter.incomplete`).
- Interior tokens inside a chunk are never used as resynchronization points.
- Return `false` from `can_resume(mode)` for modes that depend on outer context so re-lexing restarts only at safe boundaries.

## Errors and Progress

Return errors as data instead of aborting lexing:

- `LexStep::Invalid(offset~, len~, message~)` records a lexer diagnostic and advances past the bad span.
- `LexStep::Incomplete(expected~)` records an unterminated construct at EOF (such as an unclosed string or comment).
- `LexStep::Done` ends the stream without inventing missing closing delimiters.

## In-Repo Examples

- Stateless `StringView` matching: [`grammars/json/`](../../grammars/json/), [`grammars/lambda/`](../../grammars/lambda/)
- Chunked stateful lexing: [`grammars/markdown/internal/lexer/lexer.mbt`](../../grammars/markdown/internal/lexer/lexer.mbt)
- Stateful raw text & opaque braces: [`grammars/html/lexer.mbt`](../../grammars/html/lexer.mbt), [`grammars/jsx/lexer.mbt`](../../grammars/jsx/lexer.mbt)
- Batch external lexer adapter: [`grammars/moonbit/`](../../grammars/moonbit/)
