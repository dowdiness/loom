# `dowdiness/json-settings`

A **tested, copyable** example of the *last-good semantic projection attachment*
pattern for [`dowdiness/loom`](../../core/loom/).

It reuses [`@json.json_language`](../../grammars/json/) and layers a small **settings
document** on top: a flat JSON object mapping string keys to numbers, enforcing
three rules the grammar cannot —

1. the document root is an object,
2. every value is a number,
3. keys are unique.

## What this example demonstrates

- **Parser-owned semantic layer.** `LiveSettings` attaches one analyzer
  to `@loom_reactive.Parser` with `keep_last_good`. The analyzer receives a
  `@loom_reactive.Candidate`: the new `@loom.ParseSnapshot`, the last accepted
  model, and the `@loom_reactive.EditHistory` between them. It gates on parser
  diagnostics, runs the real settings projection, and returns one complete
  accepted model or a language-owned rejection. It never reparses or mutates
  retained state.
- **Eager settlement.** The parser re-analyzes on every `apply_changes` or
  `replace_source`, before publishing the new snapshot. The facade therefore
  only reads `@loom_reactive.LastGood::snapshot()`. It needs no settle call, cache, or
  parallel tracker. `SettingsState` is a view of that one state.
- **Stable identity across edits.** Each accepted model owns an immutable
  `@projection.IdentityBaseline`.
  - With recorded edits (`Recorded(edits)`), key ranges are followed through
    each edit in turn with `follow_or_rescue`.
  - When history is lost (`Lost`: after `replace_source`, or after more than
    256 edits since the last acceptance), positions are ignored and IDs carry
    over by setting key with `rematch_by_unique_key`. This is sound here
    because keys are unique within an accepted document.
  - Fresh leaves draw from a candidate-local `setting#<n>` cursor that skips
    baseline-reserved IDs in a single pass.
  - Rejected candidates do not commit a baseline or consume IDs.
- **Explicit semantic intent.** Incremental edits are delivered as
  `@text_change.ChangeSet` via `apply_changes`, and whole-document replacements
  use `replace_source`.

## Public API

```mbt nocheck
pub fn LiveSettings::LiveSettings(
  String,
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
) -> LiveSettings
pub fn LiveSettings::state(Self) -> SettingsState

pub fn LiveSettings::apply_changes(
  Self,
  @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch
pub fn LiveSettings::replace_source(Self, String) -> Unit

pub(all) enum SettingsRejection {
  Parser(@loom.DiagnosticSet)
  Projection(ReadOnlyArray[String])
}

pub enum SettingsState {
  Current(SettingsDoc)
  Rejected(reason~ : SettingsRejection, last_good~ : SettingsDoc?)
}
pub struct Setting { id : String; key : String; value : Double } // read-only fields
pub struct SettingsDoc { /* settings() -> ReadOnlyArray[Setting] */ }
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

## Valid input projects to `Current`

```mbt check
///|
test "valid settings object is Current" {
  let source_id = @diagnostic.SourceId("json-settings-readme-valid")
  let settings = @json-settings.LiveSettings::LiveSettings(
    "{\"gain\":1,\"cutoff\":2}",
    source_id~,
  )
  guard settings.state() is Current(doc) else {
    abort("expected Current settings state")
  }
  inspect(doc.settings().length(), content="2")
}
```

## Malformed input blocks at the parser, last-good is retained

```mbt check
///|
test "malformed input retains the last good document" {
  let source_id = @diagnostic.SourceId("json-settings-readme-parser-retention")
  let settings = @json-settings.LiveSettings::LiveSettings(
    "{\"gain\":1}",
    source_id~,
  )
  settings.replace_source("{\"gain\":}") // syntactically broken
  inspect(
    settings.state() is Rejected(reason=Parser(_), last_good=Some(_)),
    content="true",
  )
}
```

## Projection-invalid input blocks at the projection, last-good is retained

```mbt check
///|
test "projection-invalid input retains the last good document" {
  let source_id = @diagnostic.SourceId(
    "json-settings-readme-projection-retention",
  )
  let settings = @json-settings.LiveSettings::LiveSettings(
    "{\"gain\":1}",
    source_id~,
  )
  settings.replace_source("{\"gain\":\"loud\"}") // parses, but value is not a number
  inspect(
    settings.state() is Rejected(reason=Projection(_), last_good=Some(_)),
    content="true",
  )
}
```

## Recovery returns to `Current`

```mbt check
///|
test "recovery after a failure returns to Current" {
  let source_id = @diagnostic.SourceId("json-settings-readme-recovery")
  let settings = @json-settings.LiveSettings::LiveSettings(
    "{\"gain\":1}",
    source_id~,
  )
  settings.replace_source("{\"gain\":}") // fail
  settings.replace_source("{\"gain\":5}") // recover
  inspect(settings.state() is Current(_), content="true")
}
```

## Running

```bash
cd examples/json-settings
moon test    # behavior matrix + semantic-coordination regressions + doctests
```
