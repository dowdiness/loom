# ADR: Last-good model API with eager settlement and intention-named identity operations

**Date:** 2026-12-21
**Status:** Proposed
**Amends:** [Semantic publication ownership](2026-09-12-semantic-publication-ownership.md), specifically its "Partial success and eager timing" section (core no longer leaves settlement timing to the caller)
**Related:** [#1045](https://github.com/dowdiness/loom/pull/1045) (ordered `SourceTransition` steps), [Stable semantic projection identity](2026-05-29-stable-semantic-projection-identity.md)

## Context

PR #1045 made lost edit history explicit (`SourceTransition::{Steps, Unavailable}`)
and stopped synthesizing a text diff when history is gone. That made the API
safe, but a review from the consumer's side found it still hard to use correctly:

- **Mixed vocabulary.** One concept, "keep the last model that passed analysis",
  is spread over `SemanticWatch`, `watch_semantic`, `AnalysisDecision`,
  `AnalysisState::{Current, Rejected}`, `Accepted { value }`, and "last good" in
  docs and examples.
- **Caller-driven settlement with an incidental `Option`.** Consumers must call
  `ignore(watch.evaluate())` after every edit and read the result back with
  `last_state().unwrap()`. Forgetting the call gives a stale state or `None`, and
  nothing in the types enforces it. With lazy settlement, more than 256 edits
  without a read evict the history even when every edit was valid, so identity
  falls back to key-only matching.
- **Positional callback.** The analyzer receives
  `(Accepted[M]?, ParseSnapshot, SourceTransition)`; function values cannot take
  labelled arguments in MoonBit (E4119), so callers must remember the order.
- **Combinatorial identity surface.** `IdentityBaseline` exposes `advance`,
  `advance_steps`, `advance_by_unique_key`, `realign`, `realign_steps`, and
  `realign_items`. The intuitive `advance(changes)` matches against a composed
  `ChangeSet`, which is the path #1045 showed can collide a deleted leaf with a
  survivor. `realign_items` has no consumer outside docs.
- **Unnamed history bookkeeping.** `ReactiveParser` keeps the edit history as
  three loose fields with index arithmetic spread over three methods, and once a
  watcher attaches, history recording never stops.

## Decision

### Reactive: one vocabulary around "last good"

| Before (#1045) | After |
|---|---|
| `ReactiveParser::watch_semantic(evaluate)` | `ReactiveParser::keep_last_good(analyze)` |
| `SemanticWatch[M, R]` | `LastGood[Model, Reason]` |
| `SemanticWatch::evaluate()` + `last_state() -> AnalysisState?` | `LastGood::state() -> ModelState` |
| — | `LastGood::detach()` |
| `(Accepted[M]?, ParseSnapshot, SourceTransition) -> AnalysisDecision[M, R]` | `Analyzer[Model, Reason] = (Candidate[Model]) -> Verdict[Model, Reason]` |
| — | `Candidate[Model] { snapshot, last_accepted, edits }` |
| `AnalysisDecision::{Accept, Reject}` | `Verdict::{Accept, Reject}` |
| `Accepted[M] { value, snapshot }` | `AcceptedModel[Model] { model, snapshot }` |
| `AnalysisState::{Current(Accepted), Rejected(revision~, source~, reason~, last_accepted~)}` | `ModelState::{Accepted(AcceptedModel), Rejected(reason~, snapshot~, last_accepted~)}` plus `ModelState::last_accepted()` |
| `SourceTransition::{Steps(steps), Unavailable}` | `EditHistory::{Recorded(edits), Lost}` |
| `ReactiveParser::history_since(baseline, current) -> Array[ChangeSet]?` | `ReactiveParser::edits_between(from~, to~) -> EditHistory` |

`AnalysisState::Current` named freshness while `Rejected` named a verdict. Both
states now name the verdict (`Accepted` / `Rejected`). `Rejected` carries the
rejected `snapshot` instead of copying its `revision` and `source`.

### Eager settlement

`ReactiveParser` keeps a registry of its attached `LastGood` handles.

- `keep_last_good` analyzes the current snapshot immediately, so `state()`
  never needs an `Option`.
- `apply_changes` and `replace_source` settle every attached handle after the
  parser and its `@incr` input have moved to the new snapshot. Settlement order
  is attachment order.
- `state()` is therefore a plain read of an always-current value, and valid
  edits are accepted as they happen. History is lost only across
  `replace_source`, or after more than 256 consecutive edits that a handle
  rejected.
- `detach()` removes the handle from the registry and freezes its last state.
  When no handle remains, the parser stops recording history and discards it.
- Analyzers must not edit, attach to, or detach from the same parser while it
  is settling. That is a programming error and aborts with a message, matching
  the synchronous publication boundary of ADR 2026-09-12.

Analysis now runs on every edit even when nobody reads the state. That is the
timing every in-repo consumer already chose by hand, and it removes the
history-precision hazard.

### Projection: operations named by intent

`IdentityBaseline` keeps three ways to produce the next baseline:

- `IdentityBaseline::from_leaves(leaves, allocate~)` assigns fresh IDs.
- `baseline.follow_edits(edits, to=leaves, allocate~)` projects prior ranges
  through ordered edits. It is the former `advance_steps`.
- `baseline.rematch_by_unique_key(to=leaves, allocate~)` is the history-less
  policy. It is the former `advance_by_unique_key`.

`advance`, `realign`, `realign_steps` and `realign_items` are removed.
- **Single edit:** call `follow_edits([edit][:], ...)`.
- **Leaves without a baseline:** read `baseline.leaves`.

### Internal naming

- History bookkeeping becomes a private `EditLog` with named operations:
  `record`, `restart`, `stop`, and `between`.
- Single-letter type parameters `[M, R]` become `[Model, Reason]` in the
  reactive and projection packages.
- Abbreviations are expanded: `rt`, `snap`, `acc`, `prev_rev`, `ps`, `pe`,
  `old_n`, and similar.
- The loom-wide `[T, K]` rename is out of scope.

## Rationale

- **Self-explanatory call sites.** `parser.keep_last_good(analyze_settings)`,
  `candidate.last_accepted`, `Recorded(edits)` / `Lost`, and
  `baseline.follow_edits(edits, to=leaves)` each name what they mean.
  Consumers no longer need to memorize argument order or call order.
- **Fewer ways to get it wrong.** The `Option` from `last_state()` and the
  per-edit settle calls disappear. The identity surface no longer offers
  matching against a composed `ChangeSet`.
- **Explicit lost-history decision.** The three-way choice between fresh,
  `follow_edits`, and `rematch_by_unique_key` stays at the consumer. Whether
  key-only matching is sound depends on the domain.

## Consequences

- **Breaking API.** Every consumer of `dowdiness/loom/reactive` last-good
  watching and of the removed `IdentityBaseline` methods must migrate. No
  in-repo or canopy consumer of the #1045 API exists outside this repository's
  examples.
- **Analysis cost.** Analysis cost is paid per edit for every attached handle.
  A consumer that does not want analysis must `detach()`.
- **Registry ownership.** The parser holds its handles until they are
  detached, so handle lifetime follows the parser unless detached.
