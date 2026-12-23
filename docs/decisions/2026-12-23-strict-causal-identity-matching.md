# ADR: Generic orthogonal projection identity API and demand-driven edit history compaction

**Date:** 2026-12-23
**Status:** Accepted
**Amends:** [Last-good model API](2026-12-21-last-good-model-api.md) (adds generic `Key` parameter to `IdentityBaseline`, strict causal operations, and demand-driven `EditHistoryLimit::KeepWhileNeeded` compaction)
**Related:** [#1053](https://github.com/dowdiness/loom/issues/1053)

## Context

`IdentityBaseline::follow_edits` previously offered only a single heuristic matching
strategy (outward re-projection + `match_unique_overlaps` rescue) over `String`-keyed
leaves, and `ReactiveParser`'s `EditLog` hardcoded a 256-edit eviction window
(`MAX_RECORDED_EDITS`).

Consumers with strict causal identity contracts (such as `moondsp` live audio onset
tracking) exposed four sources of accidental complexity in that shape:

1. **Conflated matching strategies:** heuristic overlap rescue needs outward
   re-projection and sweep-line overlap tracking (`used` array), whereas strict causal
   survival is purely untouched-range filtering followed by exact `(key, range)`
   reconciliation. Mixing them into one function forces dead state and dummy empty-edit
   calls after per-edit stepping.
2. **String-only keys:** forcing `key : String` compels consumers with distinct leaf
   categories (e.g. token atoms vs. whole-literal frames) to encode categories into
   strings and re-parse them in boundary predicates.
3. **Inconsistent error boundaries:** swallowing `@text_change.ChangeError` via `try!`
   inside edit-following methods hides mismatched `ChangeSet` inputs instead of
   raising consistently with `@text_change.ChangeSet::project_range`.
4. **Conflated history retention:** sharing a fixed 256-edit ring buffer between
   `LastGood` continuity and `edits_between` creates an arbitrary 256-edit cliff during
   invalid stretches, while an unbounded log leaks memory forever during valid editing.

## Decision

### Projection (`dowdiness/loom/projection`)

- Parameterize `LeafSpan[Key]`, `IdentifiedLeaf[Key, Id]`, `IdentityBaseline[Key, Id]`,
  and `StringIdPool[Key]` over a generic `Key` (requiring `Key : Eq + Hash` only on
  matching/pooling methods), so consumers can use typed domain enums directly.
- Define one edge-edit concept: `EdgeEdit::{ KeepId, RetireId }` (default `KeepId`),
  mapping to `ChangeSet::overlaps` vs. `ChangeSet::touches`.
- Decompose strict causal tracking into orthogonal, composable operations:
  - `follow_untouched_range(range, edits, on_edge~ = KeepId) -> @diagnostic.TextRange? raise @text_change.ChangeError`
  - `IdentityBaseline::surviving_after(edits, on_edge~ = _ => KeepId) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError`
  - `IdentityBaseline::reconcile_exact(to~, allocate~) -> IdentityBaseline[Key, Id]`
  - `IdentityBaseline::follow_untouched(edits, to~, allocate~, on_edge~ = _ => KeepId)`
    defined directly as `self.surviving_after(edits, on_edge~).reconcile_exact(to~, allocate~)`.
- Keep heuristic overlap rescue symmetrically named and isolated in
  `IdentityBaseline::follow_or_rescue` (replacing the ambiguous `follow_edits`),
  sharing `match_unique_by` and `materialize_baseline` with `reconcile_exact`
  and `rematch_by_unique_key`.
- Raise `@text_change.ChangeError` consistently across all edit-following APIs
  (`follow_untouched_range`, `surviving_after`, `follow_untouched`,
  `follow_or_rescue`), and use MoonBit error polymorphism (`raise?`) on
  `from_leaves`, `reconcile_exact`, and `rematch_by_unique_key`.

### Reactive (`dowdiness/loom/reactive`)

- Add `EditHistoryLimit::{ KeepWhileNeeded(recent~ : Int32), KeepRecent(Int32) }`
  with default `KeepWhileNeeded(recent=256)`, passed via
  `ReactiveParser(..., edit_history~)`.
- Under `KeepWhileNeeded(recent~)`, `EditLog` never evicts edits needed by any
  attached `LastGood` handle's `last_accepted` revision; after each settlement
  and non-final `detach()`, `EditLog::compact` reclaims edits strictly older
  than `min(current_revision - recent, oldest_pinned_revision)` (`recent=0`
  reclaims accepted edits immediately; `recent < 0` aborts at construction).
- `KeepRecent(n)` provides an opt-in hard cap (`n >= 1`; `n <= 0` aborts immediately
  at `ReactiveParser` construction) with exact parity between `LastGood::evaluate`
  and `apply_changes`.

## Rationale

- Separating `surviving_after` + `reconcile_exact` from `follow_or_rescue` removes all
  policy branching, dead arrays, and `Option` wrapping from both paths while giving
  strict consumers both a one-shot API (`follow_untouched`) and O(surviving leaves)
  per-edit stepping without dummy empty-edit calls.
- Naming the two tracking paths symmetrically (`follow_untouched` vs.
  `follow_or_rescue`) makes overlap-rescue behavior explicit at every call site.
- Making `recent~ : Int32` explicit on `KeepWhileNeeded(recent~)` removes the
  hidden `256` magic constant and lets consumers pass `recent=0` when no
  post-acceptance `edits_between` window is needed.
- Generic `Key` eliminates string-prefix encoding/parsing for multi-category baselines
  while preserving full type inference for existing `String`-keyed consumers.
- `KeepWhileNeeded` eliminates the 256-edit cliff for `LastGood` without introducing
  an unbounded memory leak during valid editing, while preserving the 256-edit
  `edits_between` window.

## Consequences

- Callers annotating `IdentityBaseline` / `LeafSpan` / `IdentifiedLeaf` specify the
  `Key` type parameter (e.g. `IdentityBaseline[String, Id]`, `LeafSpan[String]`).
- Callers invoking `follow_or_rescue` / `follow_untouched` / `surviving_after` handle or
  explicitly `try!` `@text_change.ChangeError` at proven-valid boundaries such as
  `ReactiveParser` `Candidate` edits.
- `LastGood` handles attached to a default `ReactiveParser` never lose recorded edit
  history across long invalid stretches, and memory is automatically reclaimed once
  all attached handles accept or detach.
