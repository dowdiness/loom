# Lexer Guidelines

Current lexer work should prefer shared cursor and offset helpers over ad hoc
UTF-16 code-unit scans. MoonBit string offsets are UTF-16 code-unit offsets, so
token lengths, `TokenBuffer` starts, and `Edit` ranges must stay in that unit.
That does not mean lexers should advance with `pos + 1` for arbitrary text:
doing so can split non-BMP characters such as emoji.

## Preferred Patterns

- Use `@core.LexCursor` for step lexers. It centralizes clamping, current
  `StringView`, token length normalization, and Unicode-scalar advancement.
- Use `LexCursor::view()` and `StringView` pattern matching for keyword,
  operator, and delimiter dispatch. This keeps lexer branches readable and
  avoids repeated `code_unit_at(pos + n)` checks.
- Use `LexCursor::set_view(rest)` after matching a `StringView` pattern that
  returns the unmatched suffix.
- Use `LexCursor::advance_char()` when consuming one Unicode scalar value from
  a cursor.
- Use `@core.next_char_offset(source, pos)` when a lexer scans with local
  integer offsets instead of a `LexCursor`.
- For external lexers that already return positioned tokens, adapt through
  `@core.LocatedToken` and `@core.LexResult::from_located_tokens` instead of
  hand-building parallel token/start arrays. Configure gap tokens only when the
  external lexer intentionally omits trivia; keep non-blank gaps diagnostic by
  default unless the external lexer has already reported the same error.

## Mode-aware opaque string contexts

When one delimiter has two lexical meanings, a quote-only prefix step cannot
choose the right tokenization. For example, `s("bd sd")` may need notation
words while `section("verse: 1")` must preserve the spaces and colon as one
opaque token. Splitting punctuation after tokenization or slicing source text
in the parser is a workaround: it loses the lexical span contract and makes
incremental convergence harder to prove.

Keep the choice in a small lexical state machine. The normal state recognizes
the head (`s` or `section`) and carries that fact through the ASCII `(` step;
the next state assigns the shared `"` delimiter to notation or opaque content.
Notation emits its word and punctuation pieces, opaque scans through spaces and
punctuation until the closing quote, and the closing quote returns to normal.
Every `Produced` step must advance; EOF returns `Done` without inventing a
quote or changing parser state.

Wire an immutable state machine through the existing mode-lexer boundary:

```mbt nocheck
let mode_lexer : @core.ModeLexer[Token, LexMode] = {
  initial_mode: Normal,
  lex_step: lex_step,
}
let mode_relex = @core.erase_mode_lexer(
  mode_lexer,
  Eof,
  error_token=Error,
)
let grammar = @loom.Grammar::new(
  spec~, lex~, fold_node~, mode_relex=Some(mode_relex),
)
```

Use `erase_mode_lexer` when the `ModeLexer` value and its `lex_step` closure are
immutable. It provides detached tokenization and creates a distinct
`ModeRelexState` snapshot for each `TokenBuffer`.

If `lex_step` closes over mutable derived resources, such as a source-local
delimiter index, construct a fresh lexer shell instead:

```mbt nocheck
fn new_mode_lexer() -> @core.ModeLexer[Token, LexMode] {
  let source_cache : Ref[String?] = Ref(None)
  let derived_index : Ref[DerivedIndex?] = Ref(None)
  {
    initial_mode: Normal,
    lex_step: (source, position, mode) => {
      // Invalidate and rebuild derived state for this shell's current source.
      lex_step_with_index(source, position, mode, source_cache, derived_index)
    },
  }
}

let mode_relex = @core.erase_mode_lexer_factory(
  new_mode_lexer,
  Eof,
  error_token=Error,
)
let lex = (source_id, source) => mode_relex.tokenize(source_id, source)
let grammar = @loom.Grammar::new(
  spec~, lex~, fold_node~, mode_relex=Some(mode_relex),
)
```

`erase_mode_lexer_factory` calls the builder once for each detached
tokenization and once for each parser session. Loom initializes the session and
its first `LexResult` together, so a source-local index is neither shared across
parsers nor rebuilt by a second initial tokenization.

When the mode path is enabled, its factory is the sole token and diagnostic
authority. The grammar's plain `lex` callback is used only when mode re-lexing
is absent or explicitly disabled. If a grammar needs extra diagnostics or token
transforms on the mode path, put that behavior in the factory-created
`ModeRelexState`; Loom does not merge output from two lexer authorities.

Custom mode adapters construct an opaque `ModeRelexState` and install it with
`ModeRelexFactory::new`. Their partial callback receives `OldTokenStarts`,
which permits only checked `length()` and `start_at()` observation, and returns
an alias-safe `ModeRelexResult::new(...)`. `TokenBuffer::new_from_mode_relex`
retains the factory so malformed partial output can be quarantined and rebuilt
with a distinct fresh session.

In both forms, edits re-lex from the damage frontier until both source position
and lexical mode converge, then reuse the unchanged suffix.

Convergence assumes a token depends only on its mode and the source from its
start onward. When a mode also reads context around the token, such as the
rest of its line, pass `resumable_mode` to `erase_mode_lexer` or
`erase_mode_lexer_factory` and return false for that mode. Re-lexing then
starts at the nearest earlier token whose mode is resumable and converges only
at resumable modes. Markdown marks `Inline` and `BlockQuoteLineStart`
non-resumable because same-line list prefixes decide how their tokens lex.
Keep the non-resumable span as small as the dependency: Markdown switches to
the resumable `InlineAfterLineAnchor` once a plain character ends the line's
block prefix, so an edit after that character re-lexes locally. Edits in the
prefix, and lines without such a character, still re-lex the whole line.

There is no parser-local mode setter. Use the `ModeLexer`/`ModeRelexFactory`
boundary for persistent lexical modes. The rationale is recorded in the
[accepted lex-mode lifecycle decision](../decisions/2026-07-26-parser-context-lex-mode-lifecycle.md).

The checked mixed-context recipe is in the [mode lexer fixture](../../loom/core/mode_lexer_wbtest.mbt)
and its [incremental re-lex test](../../loom/core/mode_relex_wbtest.mbt).
Related in-repository recipes cover [Markdown code fences](../../examples/markdown/lexer.mbt),
[Markdown's container-local parser angle plan](../../examples/markdown/inline_parser.mbt),
[HTML raw text](../../examples/html/lexer.mbt), and [JSX opaque braces](../../examples/jsx/lexer.mbt).

## Recovery And Progress

Core step-lexer recovery paths use Unicode-safe progress for malformed lexer
reports:

- no-progress `Produced` steps advance with `next_char_offset`
- zero-width or stale `Invalid` steps recover with a shared internal offset
  helper
- positive-width `Invalid` steps whose reported end would split a surrogate
  pair are snapped forward to the scalar boundary
- `TokenBuffer::new_from_steps`, strict step tokenization, and
  `PrefixLexer::lex_all` preserve non-BMP scalars during defensive progress
- the deprecated `TokenBuffer::new_resilient` fallback also emits a whole
  Unicode scalar for unlexable non-BMP input

Recoverable lexer paths must preserve the error information as diagnostics:

- `TokenBuffer::new_from_steps` records `LexStep::Invalid` and
  `LexStep::Incomplete` messages in `DiagnosticSet`
- defensive no-progress recovery records a lexer diagnostic instead of
  silently correcting the cursor
- `TokenBuffer::get_diagnostics()` exposes the lexer diagnostics that parser
  factories merge with parser diagnostics

When adding a new recovery path, avoid `pos + 1` unless the code is explicitly
walking ASCII syntax or intentionally indexing a single UTF-16 code unit.

## Example Status

- JSON and Lambda lexers use `LexCursor`.
- JSON, Lambda, and Markdown lexer branches use `StringView` matching where it
  improves keyword/operator/newline handling.
- Markdown text/code runs use `next_char_offset` so non-BMP characters remain
  whole in token spans.
