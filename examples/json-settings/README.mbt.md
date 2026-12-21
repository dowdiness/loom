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

- **Parser-owned semantic layer.** `SettingsAttachment` attaches one
  `@reactive.SemanticWatch` to `@reactive.ReactiveParser`. The callback consumes
  the previous accepted model, the new `@loom.ParseSnapshot`, and the
  `@reactive.SourceTransition` between them, performs parser-diagnostic gating and the real
  settings projection, then returns one complete accepted model or a
  language-owned rejection. It never reparses or mutates retained state.
- **Last-good ownership.** `SemanticWatch` owns accepted observations and
  reactive graph lifetime; `ReactiveParser` keeps one bounded ordered edit
  history shared by its watchers. The example facade
  translates those observations to `SettingsState`, `current_result()`, and
  `last_good()`; it does not maintain a parallel tracker or cache.
- **Stable identity across edits.** Each accepted model owns an immutable
  `@projection.IdentityBaseline`. With ordered history
  (`SourceTransition::Steps`) key ranges are projected step by step through
  `advance_steps`. When history is lost (`Unavailable`, after `replace_source`
  or more than 256 unaccepted edits), positions are ignored and IDs carry over
  only for setting keys that occur exactly once on both sides
  (`advance_by_unique_key`). Unchanged setting IDs are preserved while fresh
  leaves draw from a candidate-local `setting#<n>` cursor that skips
  baseline-reserved IDs in a single pass. Failed candidates do not commit a
  baseline or consume IDs.
- **Explicit semantic intent.** Incremental edits are delivered as
  `@text_change.ChangeSet` via `apply_changes`, and whole-document replacements
  use `replace_source`.

## Public API

```mbt nocheck
pub fn SettingsAttachment::SettingsAttachment(
  @diagnostic.SourceId,
  String,
) -> SettingsAttachment
pub fn SettingsAttachment::state(Self) -> SettingsState
pub fn SettingsAttachment::current_result(Self) -> Result[SettingsDoc, String]
pub fn SettingsAttachment::last_good(Self) -> SettingsDoc?
pub fn SettingsAttachment::apply_changes(
  Self,
  @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch
pub fn SettingsAttachment::replace_source(Self, String) -> Unit
pub fn SettingsAttachment::dispose(Self) -> Unit

pub enum SettingsState {
  Current
  ParserBlocked
  ProjectionBlocked
}
pub struct Setting { id : String; key : String; value : Double } // read-only fields
pub struct SettingsDoc { /* settings() -> Array[Setting] */ }
```

Full signatures: [`pkg.generated.mbti`](pkg.generated.mbti).

## Valid input projects to `Current`

```mbt check
///|
test "valid settings object is Current" {
  let source_id = @diagnostic.SourceId("json-settings-readme-valid")
  let settings = @json-settings.SettingsAttachment::SettingsAttachment(
    source_id, "{\"gain\":1,\"cutoff\":2}",
  )
  inspect(settings.state(), content="Current")
  let doc = match settings.current_result() {
    Ok(doc) => doc
    Err(_) => abort("expected Ok")
  }
  inspect(doc.settings().length(), content="2")
}
```

## Malformed input blocks at the parser, last-good is retained

```mbt check
///|
test "malformed input retains the last good document" {
  let source_id = @diagnostic.SourceId("json-settings-readme-parser-retention")
  let settings = @json-settings.SettingsAttachment::SettingsAttachment(
    source_id, "{\"gain\":1}",
  )
  settings.replace_source("{\"gain\":}") // syntactically broken
  inspect(settings.state(), content="ParserBlocked")
  inspect(settings.current_result() is Err(_), content="true")
  inspect(settings.last_good() is Some(_), content="true")
}
```

## Projection-invalid input blocks at the projection, last-good is retained

```mbt check
///|
test "projection-invalid input retains the last good document" {
  let source_id = @diagnostic.SourceId(
    "json-settings-readme-projection-retention",
  )
  let settings = @json-settings.SettingsAttachment::SettingsAttachment(
    source_id, "{\"gain\":1}",
  )
  settings.replace_source("{\"gain\":\"loud\"}") // parses, but value is not a number
  inspect(settings.state(), content="ProjectionBlocked")
  inspect(settings.last_good() is Some(_), content="true")
}
```

## Recovery returns to `Current`

```mbt check
///|
test "recovery after a failure returns to Current" {
  let source_id = @diagnostic.SourceId("json-settings-readme-recovery")
  let settings = @json-settings.SettingsAttachment::SettingsAttachment(
    source_id, "{\"gain\":1}",
  )
  settings.replace_source("{\"gain\":}") // fail
  settings.replace_source("{\"gain\":5}") // recover
  inspect(settings.state(), content="Current")
}
```

## Running

```bash
cd examples/json-settings
moon test    # behavior matrix + semantic-coordination regressions + doctests
```
