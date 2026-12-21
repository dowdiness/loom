# Last-Good Semantic Models (`SemanticWatch`)

Syntax recovery always produces a tree, even on half-typed code. Semantic validation often cannot—an incomplete JSON file or broken type annotation has no valid model yet.

`@reactive.ReactiveParser::watch_semantic` separates those two timelines:

- **Parser timeline**: `syntax_tree()`, `diagnostics()`, and `current_snapshot()` always reflect the latest edit.
- **Semantic timeline**: `SemanticWatch[M, R]` advances only when your callback returns `AnalysisDecision::Accept(model)`. When it returns `Reject(reason)`, the previous `Accepted[M]` remains available under `last_accepted`.

## Basic Usage

```mbt nocheck
let watch = parser.watch_semantic((prev_accepted, snap, transition) => {
  match validate_model(prev_accepted, snap, transition) {
    Ok(model) => @reactive.AnalysisDecision::Accept(model)
    Err(reason) => @reactive.AnalysisDecision::Reject(reason)
  }
})

match watch.evaluate() {
  @reactive.AnalysisState::Current(accepted) => use_model(accepted.value)
  @reactive.AnalysisState::Rejected(reason~, last_accepted~, ..) => {
    show_warning(reason)
    if last_accepted is Some(prev) { keep_rendering(prev.value) }
  }
}
```

## How It Works

1. `watch_semantic` registers your callback on the parser without running it immediately. Attaching the first watcher starts recording transition history in the parser; one bounded buffer (256 transitions) is shared by all watchers.
2. Edits through `apply_changes` or `replace_source` update the parser snapshot. Each `apply_changes` records its `@text_change.ChangeSet` as one ordered step; `replace_source` discards the history.
3. Calling `watch.evaluate()` runs the callback with `(prev_accepted : Accepted[M]?, snap : @loom.ParseSnapshot, transition : @reactive.SourceTransition)`.
4. `watch.last_state()` returns the most recent `AnalysisState[M, R]?` without re-running the callback.

## Source Transitions

`SourceTransition` tells the callback how the source moved from `prev_accepted`'s snapshot to `snap`:

```mbt nocheck
pub(all) enum SourceTransition {
  Steps(ArrayView[@text_change.ChangeSet])
  Unavailable
}
```

- **`Steps(steps)`**: every `ChangeSet` applied since the last accepted snapshot, in order, including those of rejected evaluations. It is `Steps([])` on the first evaluation. Each step is relative to the source produced by the previous one. For position tracking, project through the steps one at a time (`@projection.IdentityBaseline::advance_steps`) rather than through their `compose()`. Composition is right for text but can place a deleted element and a survivor at the same range.
- **`Unavailable`**: no ordered history relates the two sources. This happens after `replace_source`, or when more than 256 transitions happened without an accepted evaluation. Positions in the last accepted snapshot carry no information about the current source. Choose an explicit policy, such as `IdentityBaseline::advance_by_unique_key` (key-only matching that never resolves a repeated key) or fresh IDs for everything.

There is no implicit text-diff fallback. A diff of two sources guesses at an edit that may never have happened, and the callback could not tell that guess from real history.

```mbt nocheck
let next_baseline = match (prev_accepted, transition) {
  (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
  (Some(acc), Steps(steps)) =>
    acc.value.baseline.advance_steps(leaves[:], steps, allocate~)
  (Some(acc), Unavailable) =>
    acc.value.baseline.advance_by_unique_key(leaves[:], allocate~)
}
```

`ReactiveParser::history_since(baseline, current)` exposes the same history directly. It returns `None` when the snapshots belong to another document (different `source_id`). Both snapshots must come from the same `ReactiveParser`, because parsers that share a `SourceId` cannot be told apart.

## Design Rules

- **Build fresh candidates**: do not mutate the previous `Accepted[M].value` inside the callback. If validation rejects the new input, the old value must still be intact.
- **No `Eq` requirement**: neither `M` nor the rejection type `R` needs to implement `Eq`.
- **Keep rejection separate from stale data**: never return `last_accepted` disguised as `Current`; surface the rejection reason and render `last_accepted` explicitly as stale fallback.
- **Initial failure**: if the very first evaluation rejects, `last_accepted` is `None`.

See [`examples/json-settings/`](../../examples/json-settings/) for a complete example combining `ReactiveParser`, `SemanticWatch`, and stable projection IDs.
