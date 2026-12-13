# ADR: Chunked Stateful Lexer Boundary and Read-Extent-Driven Markdown Relexing

**Date:** 2026-12-13
**Status:** Accepted
**Supersedes:** [2026-08-09-markdown-lexer-session-ownership.md](2026-08-09-markdown-lexer-session-ownership.md)
**Issues:** [#972](https://github.com/dowdiness/loom/issues/972)

## Context

In `examples/markdown`, a single-token stateful lexer step could not express
Markdown's line-prefix decisions cleanly:

1. Whether a line starts a thematic break, ATX heading, fenced code block,
   HTML block, blockquote, or list item depends on looking ahead across the
   line prefix (and sometimes the full line, e.g., thematic breaks or HTML
   block opening tags).
2. Because `StatefulLexer` emitted one token per step and recorded a mode at
   every token boundary, Markdown had to maintain three separate mechanisms to
   keep incremental relexing both sound and linear:
   - a hand-written `line_anchor` skip set (`lexer_line_facts.mbt`) that
     mirrored block-prefix rules in reverse to decide when `Inline` could be
     rewritten to resumable `InlineAfterLineAnchor`,
   - provisional mode variants (`InlineAfterLineAnchor`, `BlockQuoteLineStart`,
     `HtmlBlockEndLine`), and
   - a per-session mutable cache (`MarkdownLexSession`, `SourceCache`,
     `LineFactsCache`, `CachedLineEnd`) to avoid quadratic re-scanning of line
     facts across single-token steps.

Any discrepancy between the lexer's prefix rules and `line_anchor`'s skip set
produced silent incremental divergence from a fresh lex.

## Decision

### 1. Core Chunked Stateful Lexer Boundary (`loom/lexer.mbt`)

Add a chunked entry point on `StatefulLexer[T]` alongside an allocation-free
`LexEmitter[T]`:

```mbt nocheck
pub struct LexEmitter[T]

pub fn[T] LexEmitter::token(self : LexEmitter[T], kind : T, len~ : Int32) -> Unit
pub fn[T : TokenKinds] LexEmitter::invalid(self : LexEmitter[T], offset~ : Int32, len~ : Int32, message~ : String) -> Unit
pub fn[T : TokenKinds] LexEmitter::incomplete(self : LexEmitter[T], expected~ : String) -> Unit

pub fn[T : TokenKinds, M : Eq] StatefulLexer::chunked(
  initial_mode~ : M,
  step~ : (StringView, M, LexEmitter[T]) -> M,
  can_resume~ : (M) -> Bool,
) -> StatefulLexer[T]
```

- Each `step(remaining, mode, emit)` call emits one or more tokens into `emit`
  and returns the next lexical mode `M`.
- `can_resume` is required on `StatefulLexer::chunked`.
- Inside `StatefulLexer`'s incremental token buffer, `prev_modes : Array[M?]`
  records `Some(entry_mode)` on token 0 of each chunk when
  `can_resume(entry_mode)` is true, and `None` on non-resumable chunk starts
  and on every interior token `1..<chunk_len` of a multi-token chunk.
- Relexing rewinds to the nearest token whose stored mode is `Some(m)` and
  converges only at tokens whose stored mode is `Some(m)` matching the current
  relex mode. Interior tokens of a multi-token chunk are therefore never
  resumed or converged on by construction.
- The single-token `StatefulLexer::StatefulLexer` constructor is implemented as
  a thin wrapper over `StatefulLexer::chunked`.

### 2. Read-Extent-Driven Markdown Lexing (`examples/markdown`)

Markdown switches to `StatefulLexer::chunked(..., can_resume=fn(_) { true })`:

- `LineStart` lexes the line prefix through a stack-local `LineReader` that
  automatically records `max_read` (`read_extent`) on every character peek,
  prefix check, or count read. When a prefix decision reads further into the
  line, the chunk continues emitting inline tokens until the cursor reaches
  `read_extent` before returning `Inline` (or `LineStart` at line end, or a
  block mode for code/HTML blocks).
- Because all tokens up to `read_extent` are interior tokens of that chunk,
  their `prev_modes` entries are `None` automatically. Every subsequent token
  on the line enters `Inline` as a standalone single-token chunk with
  `Some(Inline)` and is immediately resumable—including on blockquote lines.
- `MarkdownLexMode` shrinks from 9 variants to 6 (`LineStart`, `Inline`,
  `CodeBlock`, `QuotedCodeBlock`, `HtmlBlockRaw`, `HtmlBlockUntil`), removing
  `BlockQuoteLineStart`, `InlineAfterLineAnchor`, and `HtmlBlockEndLine`.
- `lexer_line_facts.mbt`, `markdown_lex_session.mbt`, `LineFactsCache`,
  `SourceCache`, `CachedLineEnd`, `MarkdownLexSession`, and the partial
  `@payload_lexer` delegation in `examples/markdown/lexer.mbt` are deleted.
- Within a single `LineStart` chunk, repeated thematic-break checks across
  chained same-line list markers (e.g. 1024 `- ` markers) use a 2-variable
  stack-local memo `(non_tb_char, non_tb_stop)` to preserve $O(N)$ scanning
  without any cross-step cache.

## Rationale

- **Soundness by construction:** Resumability is derived directly from each
  prefix decision's actual `read_extent` rather than a mirrored skip set, so
  prefix rules and incremental boundaries cannot drift.
- **No mutable lexer session:** Line-level state lives on the stack for the
  duration of one chunk, eliminating cache invalidation and session ownership
  machinery.
- **Zero-allocation chunk emission:** `LexEmitter[T]` appends directly into the
  token buffer's parallel arrays without allocating `LexStep` or tuple values
  per token.

### Representative Benchmark Evidence

Measured with `moon bench --release` on `feat/chunked-lexer-markdown-read-extents`:

| Benchmark | Target | Before (baseline) | After (`#972`) |
| --- | --- | ---: | ---: |
| `same-line list facts: 1024 markers` | wasm-gc | `3.14 ms` (`bench-baseline.tsv`) | `226.16 µs ± 5.16 µs` |
| `same-line list facts: 1024 markers stateless control` | wasm-gc | `17.75 ms` (`bench-baseline.tsv`) | `220.92 µs ± 3.83 µs` |
| `same-line list facts: 1024 markers` | JS | — | `125.06 µs ± 4.45 µs` |
| `integrated session replay: 1024 lines` | wasm-gc | `433.33 µs` (`2026-08-09` ADR) | `356.42 µs ± 7.72 µs` |
| `integrated stateless replay control: 1024 lines` | wasm-gc | `70.24 ms` (`2026-08-09` ADR) | `356.47 µs ± 12.32 µs` |
| `integrated session replay: 1024 lines` | JS | `370.55 µs` (`2026-08-09` ADR) | `482.26 µs ± 5.62 µs` |
| `integrated stateless replay control: 1024 lines` | JS | `59.70 ms` (`2026-08-09` ADR) | `504.88 µs ± 8.66 µs` |

## Consequences

- `loom` exposes `LexEmitter[T]` (with `token`, `invalid`, `incomplete`) and
  `StatefulLexer::chunked` in `loom/pkg.generated.mbti`.
- `examples/markdown` public API is unchanged; internal mode count drops from
  9 to 6 and all per-session lexer caches are removed.
- `docs/decisions/2026-08-09-markdown-lexer-session-ownership.md` is superseded
  and retained for historical context.
- Any grammar with multi-token lookahead decisions can use
  `StatefulLexer::chunked` to express atomic non-resumable spans directly.
