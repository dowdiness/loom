# Last-Good Semantic Models (`SemanticWatch`)

Syntax recovery always produces a tree, even on half-typed code. Semantic validation often cannot—an incomplete JSON file or broken type annotation has no valid model yet.

`@reactive.ReactiveParser::watch_semantic` separates those two timelines:

- **Parser timeline**: `syntax_tree()`, `diagnostics()`, and `current_snapshot()` always reflect the latest edit.
- **Semantic timeline**: `SemanticWatch[M, R]` advances only when your callback returns `AnalysisDecision::Accept(model)`. When it returns `Reject(reason)`, the previous `Accepted[M]` remains available under `last_accepted`.

## Basic Usage

```mbt nocheck
let watch = parser.watch_semantic(fn(prev_accepted, snap, changes) {
  match validate_model(prev_accepted, snap, changes) {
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

1. `watch_semantic` registers your callback on the parser without running it immediately.
2. Edits through `apply_changes` or `replace_source` update the parser snapshot and accumulate the `@text_change.ChangeSet` since the last evaluation.
3. Calling `watch.evaluate()` runs the callback with `(prev_accepted : Accepted[M]?, snap : @loom.ParseSnapshot, changes : @text_change.ChangeSet)`.
4. `watch.last_state()` returns the most recent `AnalysisState[M, R]?` without re-running the callback.

## Design Rules

- **Build fresh candidates**: do not mutate the previous `Accepted[M].value` inside the callback. If validation rejects the new input, the old value must still be intact.
- **No `Eq` requirement**: neither `M` nor the rejection type `R` needs to implement `Eq`.
- **Keep rejection separate from stale data**: never return `last_accepted` disguised as `Current`; surface the rejection reason and render `last_accepted` explicitly as stale fallback.
- **Initial failure**: if the very first evaluation rejects, `last_accepted` is `None`.

See [`examples/json-settings/`](../../examples/json-settings/) for a complete example combining `ReactiveParser`, `SemanticWatch`, and stable projection IDs.
