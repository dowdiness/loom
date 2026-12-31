# ADR: Markdown Reads Block Structure Before Inline Content

**Date:** 2026-12-31
**Status:** Proposed
**Issue / PR:** [#1078](https://github.com/dowdiness/loom/issues/1078), [#1119](https://github.com/dowdiness/loom/issues/1119)
**Amends:** [2026-12-13 — Chunked stateful lexer](2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md), section 2 (the Markdown lex modes)

## Context

What a Markdown line means depends on the block that it belongs to. The same
` ``` ` opens a fence, closes one, is code, or is paragraph text. CommonMark
therefore reads a document in two phases: first the block structure, then the
inline content of the blocks that have any.

Here, the lexer fixes the meaning of every line before the parser runs. To do
so it keeps its own copy of the container rules (`ListContextLevel`,
`LineListTracker`, `prune_outer_levels_for_raw_line`), which differs from the
parser's. Of 22 hand-written cases checked against commonmark.js 0.31.2, 17 are
wrong on `main`, all for this reason:

| Group | Example | What goes wrong |
| --- | --- | --- |
| Unclosed fence in a list item | ` - ``` ⏎ x ⏎- b ` | The fence swallows the next item |
| Opener inside indented code | four spaces, then ` ``` ` or `<div>` | Later lines become code or raw HTML |
| HTML block in a list or quote | `- <!-- a⏎x` | The block does not end with its container |
| Opener on a paragraph's continuation line | `a⏎    <div> *b*` | The line is raw text, not inline content |
| Quote marker inside an open tag | `x <a⏎    > y` | A `>` that closes a tag is read as a marker |

The third symptom of #1078 (an incremental parse that differed from a full one)
was already fixed by #1118.

## Decision

**The parser alone decides what a line is. The lexer only splits it.**

1. **The lexer has one mode.** For each line it emits the markers that can stand
   in front of content (indentation, `>`, list markers, `#`, thematic breaks),
   one `Line` token for the rest, and the line break. No decision reads another
   line, so there is no container state to carry or to compare.
2. **The parser owns fences and HTML blocks.** They open where a block may
   start. A line belongs to an open one if it gets past the containers around it;
   one function decides that for every combination of quote and list. A
   verbatim block has no lazy continuation. Lazy continuation stays a
   question about paragraphs, which only the parser can answer because only it
   knows whether one is open.
3. **Inline content is lexed on demand.** Once the parser knows that a line is
   paragraph or heading text, it asks for that line's inline tokens.

The parser uses [`SyntaxContext::relex`](2026-12-31-parser-directed-lexing.md) for
2 and 3, and nothing else in the core changes for Markdown: `until` a line break
with the inline lexer for paragraph and heading text, or with a lexer that
returns the whole rest of the line for verbatim text.

**One workload gets slower, and that is accepted.** An edit in a very long paragraph
full of delimiters takes about 1.8 times as long as on `main` on JS, more than the
Performance Guard allows. See [Speed](#speed).

### Token vocabulary (breaking)

`@token.Token` loses `CodeFenceOpen`, `CodeFenceClose`, `CodeText`,
`HtmlBlockOpen` and `HtmlText`, and gains `Line`, which says whether the line has
inline markup and whether it starts like a fence or an HTML block. No aliases are
kept. The `SyntaxKind`s stay, and so do the readers of the tree (`roles`, `ir`,
lowering). One thing changes in the tree: the indentation of a code or HTML line can
be a token of its own, of the same kind as the rest of the line.

## Rationale

### Options

Line counts are for production code against `main`, taken from spikes B and C.
Times are JS, cold parses of 100 KB documents.

| | A. Lexer owns the block stack | B. Line-local lexer, inline tokens for every line | C. Two phases (chosen) |
| --- | --- | --- | --- |
| Lines | not built; the 650 lines of lex modes stay and grow | +282 / −1,405 | +338 / −1,608 |
| 22 cases | – | 20 right | 22 right |
| Tokens, code / HTML | – | 11 to 14 times as many | 1.5 / 1.4 times as many |
| Cold parse, code / HTML | – | ×3.35 / ×5.34 | ×1.15 to ×1.25 / ×1.35 to ×1.48 |

- **A** was rejected without a spike. Whether a line can interrupt or
  continue a paragraph depends on multi-line reference definitions, Setext
  underlines and the nesting limit. A lexer that knows them is a second
  block parser, which is the problem to solve.
- **B** removes the duplicated state but tokenizes code and HTML as inline
  content only to join it again. It also cannot fix the last group, because the
  lexer still has to guess which `>` is a marker.

### Correctness

Option C was tried on `relex` alone. 243,523 random documents, each with two
edits, and another 80,204 edits of inline content: no crash and no difference
between an incremental and a full parse. 16,274 documents that were wrong on
`main` are now right. 31 that were right are now wrong, with blank lines of HTML
blocks or fences in containers, the gap listed below.

### Speed

Relative times for 100 KB documents on JS, medians of alternating runs, where an
edit is one change and its undo. Cold parses were measured twice:

| | Prose | Mixed | Code | HTML | Text without markup |
| --- | ---: | ---: | ---: | ---: | ---: |
| Cold parse | ×1.10 to ×1.27 | ×1.23 to ×1.32 | ×1.15 to ×1.25 | ×1.35 to ×1.48 | ×0.83 to ×0.93 |
| Type a character | ×1.01 | ×1.51 | ×1.31 | ×1.26 | – |
| Open a fence at the top | ×1.00 | ×1.34 | ×1.38 | ×0.84 | – |

A first version took ×1.57 to ×2.37 for cold parses. What made the difference:

- **Lines that need no `relex` do without.** A line without inline markup is one
  token to either lexer. An indented line of code or HTML is taken as the two tokens
  that the lexer made of it.
- **A paragraph is read again once.** The analysis of its delimiters reads it first,
  and the core keeps those tokens for the parser behind that.

The MarkdownIR Performance Guard passes on wasm-gc. On JS it fails for one workload:
an edit in a paragraph of 8 KB or more on one line, full of delimiters (×1.8). `main`
reuses the emphasis around the edit. Here, no node inside text that was read again is
reused, so all of the paragraph is parsed again, as in a cold parse. This is accepted:
such paragraphs are rare, and in the 100 KB documents above, an edit and its undo take
at most 0.5 ms more. The implementation sets a new baseline for this workload. The
alternative is to reuse nodes inside such text in the core. That was built once and
dropped, because it made incremental parses wrong
([ADR](2026-12-31-parser-directed-lexing.md#rationale)).

## Consequences

- Removed: every Markdown lex mode, `lexer_fence_state.mbt`, `lex_mode.mbt`, and
  the parser code that turned wrongly guessed fence and HTML tokens back
  into text.
- `Lexer::chunked` and its rules for resuming stay as they are. Markdown
  uses them with a single mode.
- Tests that check the old tokens have to change. Two in
  `block_quote_level_regression_test.mbt` expect output that differs from
  commonmark.js, and the new output is the right one.

An implementation is complete when:

- the 22 cases pass as regression tests, and random documents show no crash, no
  incremental difference, and no document that only `main` gets right, apart from
  `<?>`;
- a gap of the prototype is closed: blank lines of an HTML block or a fence in a
  container keep the blanks that belong to the block (`- <pre>⏎  `);
- no container state is left in `internal/lexer`;
- the MarkdownIR Performance Guard passes on JS and wasm-gc, with a new baseline only
  for the workload above.

Not part of this decision: `<?>` as inline HTML, and the indentation of the first line of an
HTML block behind a tab in a quote. Both differ from commonmark.js on
`main` too.
