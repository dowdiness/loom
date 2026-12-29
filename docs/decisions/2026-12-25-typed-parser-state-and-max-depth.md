# ADR: Typed Parser Context State (`SyntaxContext[T, K, S, N]`) and Reuse-Aware `max_depth`

**Date:** 2026-12-25
**Status:** Accepted

## Context

`SyntaxContext::node` skips its body when an earlier CST node can be reused.
Previously, context-sensitive reuse relied on `ReuseScope` (an untyped 32-bit
`Int32` hash) and `SyntaxContext::with_reuse_scope` (which always chained each
new scope onto the enclosing scope's hash). Investigation of #1081 and #1084
exposed four structural problems:

1. **Dual state management:** Grammar rules threaded actual mode values (such as
   Lambda's `allow_newline_application` or MoonBit's `min_prec`) as separate
   parameters while manually keeping `ReuseScope` in sync.
2. **History chaining instead of value equality:** Because `with_reuse_scope`
   chained parent hashes, returning to an equivalent mode (e.g. a Lambda block
   inside a `let` initializer vs. at root) produced a different hash chain and
   lost reuse unless grammars added fragile conditional guards.
3. **Untyped 32-bit hashes:** `ReuseScope` kept only an `Int32` hash without
   value comparison, forcing grammars like Markdown to manually assign integer
   tags to avoid collisions.
4. **Untracked nesting limits (#1084):** JSON, HTML, and JSX checked manual
   `depth` parameters against 512. Wrapping a reused subtree bypassed those
   checks, while putting `depth` in a reuse scope would destroy reuse on any
   nesting change.

## Decision

1. **Replace `ReuseScope` / `with_reuse_scope` / `node(scope=...)` with typed
   parser state `SyntaxContext[T, K, S, N]`:**
   - `Language::Language` remains stateless (`S = Unit, N = Unit`), and
     `Language::stateful(lexer~, initial_state~, parse~)` erases `S` and `N`
     inside `Language[T, K]` (mirroring `StatefulLexer[T]`), keeping `Parser`,
     `@loom_reactive.Parser`, and `@testing` independent of them.
   - `ctx.state()` reads the active immutable inherited `Eq` state `S` and
     `ctx.with_state(next, body)` replaces it by value (restoring on return,
     `Backtrack`, or `Recover`), with no hash chaining.
   - `ctx.node(kind, key? : N, body)` and `ctx.recover(kind, sync_at~, key? : N, body)`
     accept an optional node-local `Eq` key `N` checked only on that node and
     never inherited by children (eliminating double `with_state` restore
     wrappers in Lambda's `ParamList` and Markdown's container/inline nodes).
   - `ReuseMeta[S, N]` records `state : S` (always compared by exact `Eq`) and
     `node_key : N?`, checking both after verifying damage cleanliness
     (`is_old_span_clean`).
   - All `SyntaxContext` combinators (`node`, `wrap`, `recover`, `with_state`,
     `try_parse`, `lookahead`) keep one uniform `() -> ...` callback shape.
2. **Add reuse-aware `max_depth` + `SyntaxContext::depth_exceeded()`:**
   - `Language` and `Language::stateful` accept `max_depth? : Int32`, bounding
     simultaneously open nodes (`node` / `wrap`), not iterative left-recursive
     `wrap` CST height.
   - When `max_depth` is `Some(_)`, `SyntaxContext` tracks `depth_check_reach`
     (the vertical dual of horizontal `lookahead_len`) and rejects reuse only
     when `current_depth + depth_check_reach > max_depth`. Observing
     `depth_exceeded() == true` (including inside `lookahead` or `try_parse`)
     marks enclosing nodes non-reusable so shallower moves cannot reuse stale
     overflow trees. When `max_depth` is `None`, depth-check tracking is
     skipped entirely.

## Rationale

- **Value replacement + exact `Eq`** eliminates hash collisions, `Hasher`
  allocations, history-chaining workarounds, and dual state management in
  grammars that read `ctx.state()` directly.
- **Erasing `S` inside `Language[T, K]`** avoids leaking internal grammar state
  types to downstream parser/reactive/testing APIs.
- **Counting open `node` / `wrap` frames for `max_depth`** requires zero manual
  depth-increment calls that grammars could forget, bounds real parser recursion
  depth, and keeps subtrees reusable whenever they remain below the limit.
- **Separating node-local `key? : N` from inherited `S`, while always comparing `S`:**
  Observation-based state tracking (comparing `S` only when a node called
  `ctx.state()`) was prototyped and rejected after independent review exposed
  control-dependency unsoundness: when multiple parser bodies share one
  `SyntaxKind` (e.g. Markdown's four `ParagraphNode` paths), dispatching on `S`
  outside `ctx.node` lets an EOF-terminated body skip reading `ctx.state()`,
  record `None`, and be falsely reused by a different body. Always comparing
  `S` stays fail-safe, while `key? : N` isolates node-local inputs (`min_prec`,
  `allow_empty`, Markdown opening columns / indented code / inline decisions)
  without polluting `S` or leaking to children.

## Consequences

- Breaking change for `dowdiness/loom`: `ReuseScope` and `with_reuse_scope` are
  removed; `SyntaxContext` gains the `S` and `N` type parameters (`Unit, Unit`
  for stateless grammars) and `node`/`recover` accept optional `key? : N`.
- `S` and `N` values are stored in `ReuseMeta[S, N]` across revisions and must
  be immutable (never embed mutable parse caches in them).
- JSON objects open both `ObjectNode` and `MemberNode` per level, so
  `max_depth=512` caps JSON at 256 nested objects (arrays, HTML, and JSX remain
  at 512).
- Markdown uses `max_depth=255` (#1093): 256 nested quotes or 128 lists. Beyond
  it, containers, emphasis and links are plain text with a diagnostic. A
  declined emphasis or link is one `LiteralTextNode`, because lowering would
  otherwise pair the brackets in it as reference links and nest without limit.
- Markdown's block-container state is single-sourced into `S = ContainerState`
  (#1089), `CodeBlockNode` is split into `FencedCodeBlockNode` and
  `IndentedCodeBlockNode`, and its remaining node-local keys live in a
  4-variant `N = NodeKey` (retaining its internal 32-bit rolling hash in
  `InlineDecisions` for O(1) inline range summaries; link reference definitions
  are scanned inside `ctx.node` so `lookahead_len` tracks them directly).
