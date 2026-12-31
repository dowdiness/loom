# Correctness: Incremental Parser

This document defines what correctness means for the incremental parser, how it
is achieved, and what is continuously verified.

## Correctness Goals

### Primary Invariant

For any edit, the incremental parse must produce a tree structurally identical
to a full reparse of the edited source.

In other words:

incremental_parse(source, edit, new_source) == full_parse(new_source)

Structural identity ignores node IDs and other incidental metadata. The raw
green-tree structure, kinds, token boundaries, and internal `RepeatGroup` layout
must match.

`RepeatGroup` is a transparent physical balancing wrapper, not semantic CST
structure. During reuse, tree building flattens reused `RepeatGroup` fragments
and rebalances the current event frame, so incremental parsing reaches the same
layout as a full reparse.

### Secondary Invariants

- **Tokenization correctness:** incremental lexing must match full lexing,
  including lexer lookahead extents tracked through `LexCursor`.
- **Lossless recovery:** every input (including malformed ones) must terminate
  without panic and preserve all consumed source text in the CST, even across
  `Recover` and `Backtrack` unwinds.
- **Error recovery determinism:** for the same source, recovery produces the
  same green tree and diagnostic sequence on each run.
- **Coordinate-frame purity:** `core/seam` and `core/loom` operate strictly in
  0-relative local coordinates; host-document mapping lives in `libs/diagnostic`
  and outer projection layers.

## How Correctness Is Achieved

### 1) Validated CST Reuse Contract

Loom provides validated CST subtree reuse: a subtree may be shared from the old
green tree only after the parser proves it is still valid at the current grammar
boundary. The public contract is structural equivalence with a full reparse, not
stable parser-owned token or subtree identity across edits.

Subtree reuse is permitted only when multiple checks succeed:

- Node kind matches the expected kind at the parser checkpoint.
- Node is outside the damaged range. The default cursor policy keeps
  left-adjacent nodes strict, while the parser-owned edit path opts into
  left-adjacent reuse for pure deletions only.
- Leading token kind/text matches the current token stream.
- Trailing context must match (Option B: follow-token equality).
- Nothing inside the node asked `is_defined` for a name whose definition
  appeared or went away.
- A node in which the parser had text read again with `relex` starts and ends in
  the language's own tokens, and the language's lexer read none of it again.

If any check is uncertain, reuse is skipped and a fresh parse is performed.
Correctness is never traded for reuse.

### 2) Damage Tracking & Lexer Lookahead Soundness

Edits produce a damaged range using the Wagner-Graham algorithm. Reuse is
disallowed for any subtree overlapping this range, so rebuilt regions are
always parsed from the new source.

For incremental lexing, `LexCursor` tracks read extents per token (including
sparse `extra_lookaheads`) with `prefix_max_read_end` enabling `O(log k)` rewind
when edits invalidate prior lookahead. `Lexer::chunked` uses the same
`LexCursor` contract so stateful grammars cannot silently reuse stale tokens.

### 3) Incremental Lexer Oracle

TokenBuffer updates are verified against full lexing. Token boundaries and
TokenInfo ranges must match exactly. This makes the incremental parser's token
stream a reliable source of truth for both parsing and reuse checks.

### 4) Error Recovery & Lossless Unwind

The parser does not raise on syntax errors. Instead it inserts ErrorNode and
ErrorToken while continuing to parse. This ensures incremental parsing always
has a well-defined output tree, even for incomplete or malformed input.

When `Recover` unwinds an open `node()` or `wrap()` frame (`unwind_open_node`):

- If the frame consumed no events, it is cancelled cleanly and the previous
  `last_completed_marker_id` is restored.
- If the frame already consumed tokens, it is closed with
  `has_diagnostics = true` so consumed tokens are never dropped from `text()`,
  while preventing unsafe incremental reuse of the partial node.
- `recover()` increments `diagnostic_events` before skipping to the sync point.

`Backtrack` unwinds continue to truncate both events and position back to the
checkpoint.

### 5) Green Tree Reuse and Source-Span Rebasing

Green tree nodes are immutable. The parser may validate an old subtree for
reuse, but source-span tokens require tree building to rebase that subtree onto
the current source buffer. The generic parser therefore rebuilds fresh CST
objects for reused regions instead of promising physical identity with the old
tree. Correctness rests on structural equivalence with a full reparse and on the
reuse checks above; downstream identity-sensitive projections should use
structural equality or explicit domain IDs.

For reuse boundaries, source-backed provenance and structural offsets are
separate checks. A source-backed zero-width lexer token at a reused subtree's
right boundary may be consumed as lexer context; a parser-synthetic zero-width
placeholder is not lexer context. Boundary ownership is determined by walking
children and accumulating their `text_len` from the containing node's start, not
by reading `CstToken::start_offset()` / `end_offset()` backing spans.

RepeatGroup reuse has one extra canonicalization rule:

- The parser may reuse a fragment from an old balanced run.
- Tree building must not preserve that old fragment boundary.
- It flattens reused `RepeatGroup` wrappers into the current event frame,
  combines them with newly parsed siblings, and balances the frame again.
- This keeps the raw green tree equal to a full reparse even when reuse cuts
  through a previous group.

The reused-boundary protocol is:

- First advance past ordinary token-stream entries whose start offset is inside
  the reused node's structural range.
- Then match source-backed zero-width lexer leaves structurally owned by the
  reused node's right edge. These leaves may advance the lexer stream when the
  new stream has the same kind/text run at the reused node end.
- Never let parser-synthetic zero-width leaves advance the lexer stream.
  Placeholders from `emit_zero_width()`, `emit_error_placeholder()`, EOF
  recovery, or incomplete-token recovery are CST structure, not lexer context.
- Never consume a zero-width lexer token owned by the following subtree. Sharing
  the same source offset is not enough; ownership comes from accumulated child
  offsets in the reused tree.
- Treat each boundary run as all-or-nothing. Missing, partial, extra, or
  reordered zero-width boundary tokens reject reuse before the old node is
  emitted. The same rule applies to repeat-group reuse.

### 6) Event-Stream Balance & Marker Lifetime Guard Rails

Green tree construction depends on a balanced, non-inverted parse-event stream:

- Every emitted `StartNode` must have a matching `FinishNode`.
- `RawEvent::WrapStart` records a back-pointer for wrapped nodes so speculative
  rollback restores `forward_parent` links cleanly via `truncate_events`, with an
  `O(1)` `wrap_count` fast-path guard.
- `CompletedMarker` carries a monotonic per-context `marker_id` (ABA guard).
  `SyntaxContext` tracks `last_completed_marker_id : Int32` (zero-alloc) so
  `wrap()` only accepts the immediately preceding completed node at the current
  nesting level — rejecting outer-node markers, escaped child markers, earlier
  sibling markers, lookahead markers, stale markers, and already-wrapped markers
  in `O(1)`.
- Producer-side (`SyntaxContext`) and consumer-side (`EventBuffer` /
  `build_tree`) checks catch unbalanced streams both where events are emitted
  and where they are consumed.

## Continuous Verification

### Differential Oracle

Every incremental edit is compared against a full reparse. This is the main
correctness oracle and is expected to run in CI.

### Property-Based Fuzzing

Random edits and random inputs are used to validate:

- Incremental vs full parse identity
- Termination under malformed input
- Lossless recovery across `Recover` / `Backtrack`
- Error recovery stability

### Regression Tests

Any bug found becomes a permanent regression test capturing the source before
the edit, edit specification, expected tree after edit, and event-stream /
marker-lifetime invariants (for example in `core/seam/event_wbtest.mbt` and
`core/loom/syntax_context_wbtest.mbt`).

## Current Edge-Case Findings

These are documented to keep the correctness story honest:

- Reuse is conservative around leading whitespace, reducing reuse on
  whitespace-only edits but preserving correctness.
- Left-adjacent insertion remains unsafe by default. Pure deletion may reuse
  the left-adjacent node only when the leading and trailing token checks still
  match, so token-merge cases are reparsed.
- The current deletion-preservation contract does not require a separate
  parser-owned token/subtree identity projection. Add that separate projection
  only for a concrete downstream workflow that needs stable logical identity
  through insertion, replacement, token split/merge, full reparse, or
  AST/domain projection.

## Performance Findings (Profiling)

### Problem Identified

Root-invalidating edits produce many reuse attempts with zero hits. The hot path
was recursive `find_node_at_offset` searches starting from the root on every
call — `O(tree)` per lookup.

### Optimizations Implemented

Two optimizations reduce search overhead:

1. **Fast path skip:** When the offset being queried falls within the damaged
   range (half-open: `[start, end)`), skip the expensive tree search immediately.
2. **Stateful cursor:** `ReuseCursor` maintains traversal state using a stack of
   `CursorFrame`s (node + child_index + start_offset), achieving `O(depth)` per
   sequential lookup instead of `O(tree)`.

### When These Optimizations Help

- **Fast path skip:** Any root-invalidating edit (edit at start, structural
  changes) — avoids all tree traversal.
- **Stateful cursor:** Large trees with localized damage and multiple sequential
  reuse lookups — achieves `O(depth)` instead of `O(tree)` per lookup.

## Scope of Correctness

Correctness here is strictly about parse tree equivalence between incremental
and full parsing. It does not guarantee:

- Any particular reuse rate or performance improvement
- Semantic equivalence beyond the syntax tree
- Conflict resolution for concurrent edits (CRDT is out of scope)

## Future Work

- Multi-step edit-history replay and shrinking across all grammars (Roadmap `#1103`, issues `#1108` / `#1109`)
- Semantics-aware follow-set checks for projectional/live editors
