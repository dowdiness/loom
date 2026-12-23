# Last-Good Semantic Models (`keep_last_good`)

Syntax recovery always produces a tree, even on half-typed code. Semantic validation often cannot: an incomplete JSON file or a broken type annotation has no valid model yet.

`@loom_reactive.Parser::keep_last_good` separates the two timelines:

- **Parser timeline**: `snapshot()` reflects the latest settled edit immediately, and reactive `state()`, `syntax_tree()`, and `diagnostics()` reflect the latest committed batch.
- **Semantic timeline**: a `@loom_reactive.LastGood[Model, Reason]` moves forward only when your analyzer returns `Accept(model)`. When it returns `Reject(reason)`, the previous `AcceptedModel` stays available as `last_accepted`.

## Basic Usage

```mbt nocheck
fn analyze_settings(
  candidate : @loom_reactive.Candidate[Settings],
) -> @loom_reactive.Verdict[Settings, SettingsError] {
  guard candidate.diagnostics.is_empty() else {
    Reject(SyntaxBroken)
  }
  match build_settings(candidate.syntax, candidate.last_accepted, candidate.edits) {
    Ok(settings) => Accept(settings)
    Err(error) => Reject(error)
  }
}

let settings = parser.keep_last_good(analyze_settings)

parser.apply_changes(edit) // the parser re-analyzes before returning

match settings.state() {
  Accepted(accepted) => render(accepted.model)
  Rejected(reason~, last_accepted~, ..) => {
    show_warning(reason)
    if last_accepted is Some(stale) { render_stale(stale.model) }
  }
}
// or, for the most recent good model either way (and skipping Reject updates
// when read inside an `@incr.Derived` on the parser's runtime):
let shown = settings.last_accepted()
```

## Vocabulary

| Name | Meaning |
|---|---|
| `Analyzer[Model, Reason]` | `(Candidate[Model]) -> Verdict[Model, Reason]`: your judgement of one snapshot |
| `Candidate[Model]` | `source_id`, `source`, `syntax`, and `diagnostics` to judge, the `last_accepted` model (if any), and the `edits` between them |
| `Verdict::{Accept(model), Reject(reason)}` | what the analyzer decided |
| `AcceptedModel[Model]` | an accepted `model` with the `snapshot` it was built from |
| `ModelState::{Accepted(accepted), Rejected(reason~, snapshot~, last_accepted~)}` | the outcome for the latest snapshot; `last_accepted()` gives the most recent good model in both cases |
| `EditHistory::{Recorded(edits), Lost}` | how the source got from `last_accepted` to `snapshot` |
| `LastGood::state()` | reactive read of the latest `ModelState` (updates on every edit; aborts on cross-runtime read) |
| `LastGood::last_accepted()` | reactive read of the most recent `AcceptedModel?` (updates only on `Accept`, skipping `Reject` edits; aborts on cross-runtime read) |
| `LastGood::snapshot()` | non-reactive point-in-time read of the settled `ModelState` (safe from any `@incr.Runtime`) |
| `LastGood::detach()` | stop analyzing and freeze `state()`, `last_accepted()`, and `snapshot()` |

## Settlement

`keep_last_good` runs the analyzer once on the current snapshot. After that, the parser runs it once for every `apply_changes` and `replace_source`. `state()` and `snapshot()` are therefore always current, never optional, and never run the analyzer; `last_accepted()` returns `AcceptedModel[Model]?` (`None` until the first `Accept`).

Each update runs in this order:

1. Parse the new source. A `SourceMismatch` leaves everything unchanged.
2. Record the edit. `replace_source` restarts the history instead.
3. Run every attached analyzer on the new snapshot, in attachment order. While this happens, a sibling's `snapshot()` still shows its previous completed outcome (including across multiple edits inside a caller-owned outer batch), while reactive `state()` / `last_accepted()` reflect the last committed batch.
4. Commit all handles' settled states and revision counters.
5. Set the parser's `@incr` snapshot input in one batch.

Each edit settles synchronously, and reactive listeners receive one notification per outermost batch commit (one per edit outside a caller-owned batch, or one at the end of a `runtime().batch(...)` block), never seeing a new snapshot paired with stale models.

- **Reactive observation (`state()` and `last_accepted()`):**
  - Reading `last_good.state()` inside an `@incr.Derived` on `parser.runtime()` tracks every edit (`Accepted` and `Rejected`), and stays atomic with `parser.state()` inside a caller-owned outer `Runtime::batch` (both cached and freshly evaluated `Derived` cells see the pre-batch revision until the outer batch commits, including if an existing handle is detached mid-batch). Note that a newcomer attached with `keep_last_good` mid-batch analyzes the parser's current settled snapshot immediately, so it has no earlier pre-batch state.
  - Reading `last_good.last_accepted()` inside an `@incr.Derived` only invalidates downstream pull `Derived` cells when the analyzer returns `Accept`, so repeated `Reject` edits skip downstream `Derived` recomputation even when `Model` does not implement `Eq`. (Note: in `@incr`, push-mode `Effect` nodes bridge transparently through pull `Derived` cells when `parser.state()` commits, so push `Effect` subscribers still run on each committed edit; wrap the effect's work in a `Derived` or compare revisions if you need push-side filtering.) To also backdate equal-model `Accept` edits (such as whitespace edits), project the `Eq` value in a lightweight `Derived` (for example `@incr.Derived(rt, () => last_good.last_accepted().map(a => a.model))`).
  - Both abort if called inside another `@incr.Runtime`'s compute while attached. Use `last_good.snapshot()` for non-reactive reads, cross-runtime reads (such as `LiveSettings::state()`), or reading a sibling's preceding settled edit inside an outer batch.
  - Reactive observation is backed by lazy, GC-eligible `@incr.Derived` cells with versioned equality, so handles that are never observed reactively allocate no `@incr` cells and detached handles with no live subscribers are reclaimed by `parser.runtime().gc()`.
- **Judge the candidate, not the reactive views.** Analyzers judge `candidate` (`source`, `syntax`, `diagnostics`). Inside a caller-owned `runtime().batch(...)`, the reactive views still show the previous revision until that batch commits.
- **No rollback-capable outer batches.** Do not edit the parser inside an outer batch that may roll back: `@incr` can roll back the cell, not the parser.
- **Re-entrant calls abort.** If a lexer, grammar, analyzer, or reactive listener calls `apply_changes`, `replace_source`, `keep_last_good`, or `detach` on the parser while it is updating, the call aborts before changing anything. An update covers parsing, analysis, and publication. Reading the parser, or editing a different parser, is fine.
- **`detach()` stops analysis.** It freezes `state()`, `last_accepted()`, and `snapshot()` (none of them abort after detaching) and is harmless to call twice. When the last handle detaches, the parser stops recording history.

## Edit History

`candidate.edits` tells the analyzer how the source moved from `last_accepted`'s snapshot to `candidate`:

- **`Recorded(edits)`**: every `ChangeSet` applied since the last acceptance, in order, including those of rejected candidates. It is `Recorded([])` on the first analysis. Each edit is relative to the source the previous one produced.
  - To track positions, project through the edits one at a time with `@projection.IdentityBaseline::follow_or_rescue` (or `follow_untouched` for strict causal survival), not through their `compose()`.
  - Composition is right for text, but it can place a deleted element and a survivor at the same range.
- **`Lost`**: no recorded edits relate the two sources. This happens in two cases:
  - **After `replace_source`.** It stays `Lost` until a new acceptance.
  - **When the parser is configured with `EditHistoryLimit::KeepRecent(n)` and the edits since the last acceptance exceed `n`**, counting the current one. Under the default `EditHistoryLimit::KeepWhileNeeded(recent=256)`, edits since the oldest attached handle's `last_accepted` are retained across arbitrarily long invalid stretches and automatically compacted down to `recent` edits once all attached handles advance or detach (`recent=0` reclaims accepted edits immediately).

  Positions in the last accepted snapshot then say nothing about the candidate's source. Choose an explicit policy: `IdentityBaseline::rematch_by_unique_key` when keys are semantic identities, such as setting or binding names, or fresh IDs otherwise.

There is no implicit text-diff fallback. A diff guesses at an edit that may never have happened, and the analyzer could not tell the guess from real history.

```mbt nocheck
let baseline = match (previous_model, candidate.edits) {
  (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
  (Some(model), Recorded(edits)) =>
    try! model.baseline.follow_or_rescue(edits, to=leaves[:], allocate~)
  (Some(model), Lost) =>
    model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
}
```

`@loom_reactive.Parser::edits_between(from~, to~)` exposes the same history directly. It returns `Lost` when either snapshot belongs to another document (a different `source_id`). Both snapshots must come from the same `@loom_reactive.Parser`: parsers that share a `SourceId` cannot be told apart.

## Design Rules

- **Build fresh candidates**: do not mutate `candidate.last_accepted` inside the analyzer, and do not capture mutable counters or ID generators outside `Model`. Carry allocation state inside `Model` (initialized from `candidate.last_accepted`) so rejected candidates and discarded `LastGood::evaluate` previews cannot affect future commits.
- **No `Eq` requirement**: neither `Model` nor `Reason` needs to implement `Eq`.
- **Keep rejection separate from stale data**: never return the last accepted model disguised as a fresh `Accept`. Surface the rejection reason and render `last_accepted` explicitly as stale fallback.
- **Initial failure**: if the very first analysis rejects, `last_accepted` is `None`.

See [`dowdiness/loom_reactive`: `SyntaxView` and `LastGood`](../../core/reactive/README.mbt.md) for a side-by-side comparison with `@loom_reactive.Parser::view`, and [`examples/json-settings/`](../../examples/json-settings/) and [`examples/graph-dsl/`](../../examples/graph-dsl/) for complete examples combining `@loom_reactive.Parser`, `keep_last_good`, and stable projection IDs.
