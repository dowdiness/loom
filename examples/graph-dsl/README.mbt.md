# `dowdiness/graph-dsl`

A checked Loom example for **source-map-backed graph authoring**. The language is
small on purpose: each line binds a graph node, calls a constructor, optionally
names an output, and stores parameters that a graph UI can edit by source range.

```text
osc = sine(freq: 440Hz, wave: "saw") -> audio
filter = lowpass(input: osc, cutoff: 1200Hz, mode: warm)
```

The source text remains canonical. UI graph operations lower to text
replacements (`@text_change.ChangeSet`), the parser reparses, and projection
returns explicit token roles so callers do not need to match parser-internal
token names.

## Public entry points

```mbt nocheck
pub fn project_graph_source(@diagnostic.SourceId, String) -> Result[GraphDoc, Array[String]]
pub fn LiveGraph::LiveGraph(String, source_id~ : @diagnostic.SourceId = @loom.default_source_id) -> LiveGraph
```

## Token roles

`GraphTokenRole` distinguishes node binding names, constructor names, parameter
names, input references, output markers/output names, numeric parameters, units,
string fields, and enum fields.

```mbt check
///|
test "README token roles preserve source ranges" {
  let source = "osc = sine(freq: 440Hz, wave: \"saw\") -> audio"
  let source_id = @diagnostic.SourceId("graph-dsl-readme-token-roles")
  let doc = match @graph-dsl.project_graph_source(source_id, source) {
    Ok(doc) => doc
    Err(messages) => abort(messages.join("; "))
  }
  let number = doc.tokens_for_role(NumericParameter)[0]
  inspect(number.text(), content="440")
  inspect(number.start(), content="17")
  inspect(number.end(), content="20")
  let unit = doc.tokens_for_role(Unit)[0]
  inspect(unit.text(), content="Hz")
  inspect(unit.start(), content="20")
  inspect(unit.end(), content="22")
  inspect(doc.tokens_for_role(OutputMarker)[0].text(), content="->")
}
```

## Lowering graph operations to text edits

The lowering helpers return `LoweredGraphEdit`: concrete replacements,
`new_source`, and a `@text_change.ChangeSet` suitable for
`LiveGraph::apply_changes` (both single-range and multi-range edits).

```mbt check
///|
test "README lower numeric parameter" {
  let source_id = @diagnostic.SourceId("graph-dsl-readme-lowering")
  let doc = match
    @graph-dsl.project_graph_source(source_id, "osc = sine(freq: 440Hz)") {
    Ok(doc) => doc
    Err(messages) => abort(messages.join("; "))
  }
  let lowered = match doc.set_number(node="osc", param="freq", value="880") {
    Some(edit) => edit
    None => abort("expected lowered edit")
  }
  let replacements = lowered.replacements()
  inspect(replacements[0].start(), content="17")
  inspect(replacements[0].old_len(), content="3")
  inspect(lowered.new_source(), content="osc = sine(freq: 880Hz)")
}
```

## Last-good authoring attachment

`LiveGraph` attaches one analyzer to `@reactive.ReactiveParser` with
`keep_last_good`. The parser re-analyzes on every edit, before publishing the
new snapshot, and keeps the last accepted graph across parser and projection
failures. `LiveGraph::state()` only reads `@reactive.LastGood::state()`, which
is already settled when an edit returns.

Node IDs follow recorded edits with `IdentityBaseline::follow_edits`. When
history is lost after `replace_source`, IDs carry over only for binding names
that are unique on both sides, via `rematch_by_unique_key`.

```mbt check
///|
test "README last-good graph projection" {
  let source_id = @diagnostic.SourceId("graph-dsl-readme-last-good")
  let attachment = @graph-dsl.LiveGraph("osc = sine(freq: 440Hz)", source_id~)
  inspect(attachment.state() is Current(_), content="true")
  attachment.replace_source("osc = sine(freq: )")
  inspect(
    attachment.state() is Rejected(reason=Parser(_), last_good=Some(_)),
    content="true",
  )
  attachment.replace_source("osc = sine(input: missing)")
  inspect(
    attachment.state() is Rejected(reason=Projection(_), last_good=Some(_)),
    content="true",
  )
}
```

## Running

```bash
cd examples/graph-dsl
moon test
```
