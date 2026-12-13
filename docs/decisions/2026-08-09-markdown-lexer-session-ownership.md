# ADR: Markdown Lexer Session Ownership and Replay API

**Date:** 2026-08-09
**Status:** Superseded by [2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md](2026-12-13-chunked-stateful-lexer-and-markdown-read-extents.md) ([#972](https://github.com/dowdiness/loom/issues/972))
**Amended:** 2026-12-02 — `markdown_lex_step` and `markdown_mode_lexer` are no
longer public; `MarkdownLexSession` is the only detached stepping API.
**Amended:** 2026-12-12 ([#973](https://github.com/dowdiness/loom/issues/973)) —
`MarkdownLexMode` and `MarkdownLexSession` are package-private; `CodeBlock` and
`QuotedCodeBlock` carry `opening_indent` (and `quote_indents`) directly in the
mode, removing `detached_fence_replay.mbt`, `DetachedCodeBlockIndentCache`,
fence continuation fields, and source-replay fallbacks. `MarkdownLexSession` now
owns only a single `cache : SourceCache?` (`source`, `line_facts`, `line_end`).
**Issues:** [#908](https://github.com/dowdiness/loom/issues/908), [#973](https://github.com/dowdiness/loom/issues/973)
**Implementation plan:** [Issue #908](https://github.com/dowdiness/loom/issues/908)

## Context

Markdown detached stepping needs source-derived fence ownership and same-line
container facts. Stateless replay rescans the source from the beginning for
each detached position and becomes superlinear on forward middle replays. The
first implementation used bounded module-global caches to recover the required
performance, but those caches were shared across parser sessions and source
streams.

The parser already creates a fresh mode-lexer shell for each
`ModeRelexFactory` session. The detached compatibility function, however,
has no state parameter. The design must preserve the existing stateless API
while making reusable performance state explicit and session-owned.

## Decision

Markdown separates the lexer into a deterministic core and a session shell.

The functional core owns source facts and replay transitions. It does not read
or write global cache state. `MarkdownLexSession` owns only derived acceleration
state: detached replay, same-line facts, line-end hints, source lifecycle, and
fenced-code continuation context.

`new_markdown_mode_lexer()` creates one `MarkdownLexSession` per parser or full
-tokenization shell. `ModeRelexFactory` therefore never shares lexer cache state
between sessions.

The public APIs have distinct contracts:

- `markdown_lex_step(source, position, mode)` is a package-private stateless
  reference that white-box tests compare sessions against. It was public until
  2026-12-02; it duplicated `session.step` on a fresh session, so it was
  removed from the public surface rather than kept for compatibility.
- `MarkdownLexSession()` constructs an opaque reusable session.
- `session.step(source, position, mode)` performs stateful detached stepping.
- `session.reset()` explicitly ends the session lifecycle.

A source change automatically invalidates source-derived state. Sessions must
not be shared between independent source streams. Cache hits and misses are
semantically equivalent; caches may affect performance but never token, mode,
or diagnostic results.

The replay cache remains bounded and one-source-local. No generic parser-core
session API, public cache representation, or second semantic ownership path is
introduced.

## Rationale

The integrated prototype reproduced the performance shape that motivated the
cache while proving independent interleaved sessions. The representative
measurement below was collected at implementation revision `c5eec759` with
`NEW_MOON_MOD=0 moon bench --release --target <target> examples/markdown/detached_fence_performance_wbtest.mbt`:

| Target | Session replay | Stateless control |
| --- | ---: | ---: |
| wasm-gc | `433.33 µs ± 15.48 µs` | `70.24 ms ± 8.21 ms` |
| JS | `370.55 µs ± 6.66 µs` | `59.70 ms ± 3.08 ms` |

The benchmark uses a 1024-line middle replay and runs ten samples. These are
representative local measurements rather than a CI acceptance threshold;
benchmark variation and the exact toolchain should be reported with future
comparisons. Session ownership preserves this benefit without making
correctness depend on process-global mutable state.

Keeping the old stateless function avoids breaking existing callers and makes
its cost model explicit. The additive opaque session API gives callers that
perform repeated detached stepping a way to opt into reusable state without
exposing cache internals.

## Consequences

- The Markdown package gains the additive `MarkdownLexSession` API and its
  generated `.mbti` entries.
- Global detached-replay and same-line-facts caches are removed.
- Fresh/incremental parser sessions own their lexer state independently.
- Stateless compatibility remains available for baselines and isolated calls.
- Session parity, source replacement, backward stepping, EOF, mode exit,
  oversized-source, and JS/wasm-gc benchmark coverage are required before
  further cache changes.
- PR CI runs the session benchmark on both JS and wasm-gc and publishes a
  concise informational summary; benchmark variance is non-gating, while
  command or output failures are surfaced as warnings.
- Future replay/checkpoint optimizations must preserve the same pure-core and
  session-shell boundary.
