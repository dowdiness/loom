///|
const SAMPLE_SOURCE = "osc = sine(freq: 440Hz, wave: \"saw\") -> audio\nfilter = lowpass(input: osc, cutoff: 1200Hz, mode: warm)"

///|
fn assert_true(value : Bool) -> Unit {
  if !value {
    abort("expected true")
  }
}

///|
fn ok_doc(
  result : Result[@graph-dsl.GraphDoc, Array[String]],
) -> @graph-dsl.GraphDoc {
  match result {
    Ok(doc) => doc
    Err(messages) => abort("expected graph doc, got: " + messages.join("; "))
  }
}

///|
fn ok_lowered(
  edit : @graph-dsl.LoweredGraphEdit?,
) -> @graph-dsl.LoweredGraphEdit {
  match edit {
    Some(edit) => edit
    None => abort("expected lowered graph edit")
  }
}

///|
fn triples(
  tokens : Array[@graph-dsl.GraphToken],
) -> Array[(String, Int32, Int32)] {
  tokens.map(token => (token.text(), token.start(), token.end()))
}

///|
fn node_id(doc : @graph-dsl.GraphDoc, binding : String) -> String {
  match doc.find_node(binding) {
    Some(node) => node.id()
    None => abort("missing node: " + binding)
  }
}

///|
test "find_node_by_id round-trips the projection-identity token" {
  let source_id = @diagnostic.SourceId("graph-find-node-by-id")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  for binding in ["osc", "filter"] {
    let node = match doc.find_node(binding) {
      Some(node) => node
      None => abort("missing node: " + binding)
    }
    match doc.find_node_by_id(node.id()) {
      Some(found) => @debug.assert_eq(found.binding(), binding)
      None => abort("find_node_by_id missed token: " + node.id())
    }
  }
  assert_true(doc.find_node_by_id("osc") is None)
  assert_true(doc.find_node_by_id("") is None)
}

///|
test "projection exposes explicit token roles with source ranges" {
  let source_id = @diagnostic.SourceId("graph-token-roles")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  @debug.assert_eq(triples(doc.tokens_for_role(NodeBindingName)), [
    ("osc", 0, 3),
    ("filter", 46, 52),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(ConstructorName)), [
    ("sine", 6, 10),
    ("lowpass", 55, 62),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(NumericParameter)), [
    ("440", 17, 20),
    ("1200", 83, 87),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(Unit)), [
    ("Hz", 20, 22),
    ("Hz", 87, 89),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(StringField)), [
    ("\"saw\"", 30, 35),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(OutputMarker)), [("->", 37, 39)])
  @debug.assert_eq(triples(doc.tokens_for_role(OutputName)), [("audio", 40, 45)])
  @debug.assert_eq(triples(doc.tokens_for_role(InputReference)), [
    ("osc", 70, 73),
  ])
  @debug.assert_eq(triples(doc.tokens_for_role(EnumField)), [("warm", 97, 101)])
}

///|
test "lower numeric parameter to one exact ChangeSet and preserve neighboring ranges" {
  let source_id = @diagnostic.SourceId("graph-lower-numeric")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  let lowered = ok_lowered(
    doc.set_number(node="osc", param="freq", value="880"),
  )
  @debug.assert_eq(lowered.replacements().length(), 1)
  @debug.assert_eq(lowered.replacements()[0].start(), 17)
  @debug.assert_eq(lowered.replacements()[0].old_len(), 3)
  let updated = ok_doc(
    @graph-dsl.project_graph_source(source_id, lowered.new_source()),
  )
  @debug.assert_eq(triples(updated.tokens_for_role(NumericParameter)), [
    ("880", 17, 20),
    ("1200", 83, 87),
  ])
  @debug.assert_eq(triples(updated.tokens_for_role(Unit)), [
    ("Hz", 20, 22),
    ("Hz", 87, 89),
  ])
}

///|
test "rename binding lowers to multi-range ChangeSet applied directly to attachment" {
  let source_id = @diagnostic.SourceId("graph-rename-binding")
  let attachment = @graph-dsl.LiveGraph(SAMPLE_SOURCE, source_id~)
  guard attachment.state() is Current(before) else {
    abort("expected initial Current graph state")
  }
  let filter_id = node_id(before, "filter")
  let lowered = ok_lowered(before.rename_node(from="osc", to="lfo"))
  @debug.assert_eq(lowered.replacements().length(), 2)
  @debug.assert_eq(lowered.replacements()[0].start(), 0)
  @debug.assert_eq(lowered.replacements()[1].start(), 70)
  attachment.apply_changes(lowered.change_set())
  guard attachment.state() is Current(renamed) else {
    abort("expected renamed Current graph state")
  }
  @debug.assert_eq(node_id(renamed, "filter"), filter_id)
  @debug.assert_eq(triples(renamed.tokens_for_role(NodeBindingName)), [
    ("lfo", 0, 3),
    ("filter", 46, 52),
  ])
  @debug.assert_eq(triples(renamed.tokens_for_role(InputReference)), [
    ("lfo", 70, 73),
  ])
}

///|
test "add connection lowers to insertion before call close paren" {
  let source_id = @diagnostic.SourceId("graph-add-connection")
  let source = "osc = sine(freq: 440Hz)\nmeter = scope()"
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, source))
  let lowered = ok_lowered(doc.add_connection(target="meter", source="osc"))
  @debug.assert_eq(lowered.replacements().length(), 1)
  @debug.assert_eq(lowered.replacements()[0].start(), 38)
  @debug.assert_eq(lowered.replacements()[0].old_len(), 0)
  @debug.assert_eq(lowered.replacements()[0].new_text(), "input: osc")
  let updated = ok_doc(
    @graph-dsl.project_graph_source(source_id, lowered.new_source()),
  )
  @debug.assert_eq(triples(updated.tokens_for_role(InputReference)), [
    ("osc", 38 + "input: ".length(), 38 + "input: osc".length()),
  ])
}

///|
fn assert_remove_connection_source(
  source_id : @diagnostic.SourceId,
  source : String,
  expected : String,
) -> Unit raise {
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, source))
  let lowered = ok_lowered(
    doc.remove_connection(target="target", param="input", source="osc"),
  )
  @debug.assert_eq(lowered.replacements().length(), 1)
  @debug.assert_eq(lowered.replacements()[0].new_text(), "")
  @debug.assert_eq(lowered.new_source(), expected)
  let updated = ok_doc(
    @graph-dsl.project_graph_source(source_id, lowered.new_source()),
  )
  assert_true(updated.find_node("osc") is Some(_))
  assert_true(updated.find_node("target") is Some(_))
  @debug.assert_eq(updated.nodes().length(), doc.nodes().length())
  @debug.assert_eq(triples(updated.tokens_for_role(InputReference)), [])
}

///|
test "remove connection lowers first input-reference parameter deletion" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-first-connection"),
    "osc = sine()\ntarget = blend(input: osc, gain: 1, mode: warm)",
    "osc = sine()\ntarget = blend(gain: 1, mode: warm)",
  )
}

///|
test "remove connection lowers middle input-reference parameter deletion" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-middle-connection"),
    "osc = sine()\ntarget = blend(gain: 1, input: osc, mode: warm)",
    "osc = sine()\ntarget = blend(gain: 1, mode: warm)",
  )
}

///|
test "remove connection lowers trailing input-reference parameter deletion" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-trailing-connection"),
    "osc = sine()\ntarget = blend(gain: 1, input: osc)",
    "osc = sine()\ntarget = blend(gain: 1)",
  )
}

///|
test "remove connection lowers sole input-reference parameter deletion" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-sole-connection"),
    "osc = sine()\ntarget = blend( input: osc )",
    "osc = sine()\ntarget = blend()",
  )
}

///|
test "remove connection consumes sole parameter trailing comma" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-sole-trailing-comma"),
    "osc = sine()\ntarget = blend(input: osc,)",
    "osc = sine()\ntarget = blend()",
  )
}

///|
test "remove connection consumes trailing parameter trailing comma" {
  assert_remove_connection_source(
    @diagnostic.SourceId("graph-remove-trailing-comma"),
    "osc = sine()\ntarget = blend(gain: 1, input: osc,)",
    "osc = sine()\ntarget = blend(gain: 1)",
  )
}

///|
test "remove connection preserves non-matching input-reference parameters" {
  let source_id = @diagnostic.SourceId("graph-remove-preserve-non-matching")
  let source = "osc = sine()\nlfo = sine()\ntarget = blend(input: osc, from: lfo)"
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, source))
  let lowered = ok_lowered(
    doc.remove_connection(target="target", param="input", source="osc"),
  )
  @debug.assert_eq(
    lowered.new_source(),
    "osc = sine()\nlfo = sine()\ntarget = blend(from: lfo)",
  )
  let updated = ok_doc(
    @graph-dsl.project_graph_source(source_id, lowered.new_source()),
  )
  @debug.assert_eq(
    updated.tokens_for_role(InputReference).map(token => token.text()),
    ["lfo"],
  )
}

///|
test "insert new node binding lowers to append insertion" {
  let source_id = @diagnostic.SourceId("graph-insert-node")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  let lowered = ok_lowered(doc.add_node(name="reverb", kind="plate"))
  @debug.assert_eq(lowered.replacements().length(), 1)
  @debug.assert_eq(lowered.replacements()[0].start(), SAMPLE_SOURCE.length())
  @debug.assert_eq(lowered.replacements()[0].old_len(), 0)
  @debug.assert_eq(lowered.replacements()[0].new_text(), "\nreverb = plate()")
  let updated = ok_doc(
    @graph-dsl.project_graph_source(source_id, lowered.new_source()),
  )
  @debug.assert_eq(triples(updated.tokens_for_role(NodeBindingName)), [
    ("osc", 0, 3),
    ("filter", 46, 52),
    ("reverb", 103, 109),
  ])
}

///|
test "lowering rejects edits that would generate invalid graph source" {
  let source_id = @diagnostic.SourceId("graph-reject-invalid-lowering")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  assert_true(doc.set_number(node="osc", param="freq", value="880Hz") is None)
  assert_true(doc.rename_node(from="osc", to="bad name") is None)
  assert_true(doc.rename_node(from="osc", to="filter") is None)
  assert_true(doc.add_connection(target="filter", source="osc") is None)
  assert_true(doc.add_connection(target="filter", source="missing") is None)
  assert_true(
    doc.remove_connection(target="filter", param="input", source="missing")
    is None,
  )
  assert_true(
    doc.remove_connection(target="filter", param="cutoff", source="osc") is None,
  )
  assert_true(doc.add_node(name="osc", kind="plate") is None)
  assert_true(doc.add_node(name="bad name", kind="plate") is None)
}

///|
test "public accessors return immutable ReadOnlyArray sequences" {
  let source_id = @diagnostic.SourceId("graph-immutable-accessors")
  let doc = ok_doc(@graph-dsl.project_graph_source(source_id, SAMPLE_SOURCE))
  let tokens : ReadOnlyArray[@graph-dsl.GraphToken] = doc.tokens()
  assert_true(tokens.length() > 0)

  let node = match doc.find_node("osc") {
    Some(node) => node
    None => abort("missing osc")
  }
  let params : ReadOnlyArray[@graph-dsl.GraphParam] = node.params()
  assert_true(params.length() > 0)
  let value_tokens : ReadOnlyArray[@graph-dsl.GraphToken] = params[0].value_tokens()
  assert_true(value_tokens.length() > 0)

  let lowered = ok_lowered(
    doc.set_number(node="osc", param="freq", value="880"),
  )
  let replacements : ReadOnlyArray[@graph-dsl.SourceReplacement] = lowered.replacements()
  @debug.assert_eq(replacements.length(), 1)
}

///|
test "attachment retains last good projection across parser and projection failures" {
  let source_id = @diagnostic.SourceId("graph-attachment-last-good")
  let attachment = @graph-dsl.LiveGraph(SAMPLE_SOURCE, source_id~)
  guard attachment.state() is Current(good) else {
    abort("expected initial Current graph state")
  }

  attachment.replace_source("osc = sine(freq: )")
  guard attachment.state()
    is Rejected(reason=Parser(diagnostics), last_good=retained) else {
    fail("expected Parser rejection")
  }
  assert_true(!diagnostics.is_empty())
  assert_true(retained == Some(good))

  attachment.replace_source("osc = sine(input: missing)")
  guard attachment.state()
    is Rejected(reason=Projection(messages), last_good=retained) else {
    fail("expected Projection rejection")
  }
  assert_true(!messages.is_empty())
  assert_true(retained == Some(good))
}

///|
test "attachment apply_changes preserves node identity for unchanged graph nodes" {
  let source_id = @diagnostic.SourceId("graph-attachment-identity")
  let attachment = @graph-dsl.LiveGraph(SAMPLE_SOURCE, source_id~)
  guard attachment.state() is Current(before) else {
    abort("expected initial Current graph state")
  }
  let osc_id = node_id(before, "osc")
  let filter_id = node_id(before, "filter")
  let lowered = ok_lowered(
    before.set_number(node="osc", param="freq", value="880"),
  )
  attachment.apply_changes(lowered.change_set())
  guard attachment.state() is Current(after) else {
    abort("expected updated Current graph state")
  }
  @debug.assert_eq(node_id(after, "osc"), osc_id)
  @debug.assert_eq(node_id(after, "filter"), filter_id)
}

///|
test "parser diagnostics preserve caller source identity" {
  let source_id = @diagnostic.SourceId("graph-parser-diagnostics")
  let snap = @loom.Parser(
    "osc = sine(freq: )",
    @graph-dsl.graph_language,
    source_id~,
  ).snapshot()
  guard !snap.diagnostics.is_empty() else {
    fail("expected malformed graph source to produce diagnostics")
  }
  guard snap.diagnostics
    .items()
    .any(diagnostic => {
      diagnostic.labels.any(label => {
        label.style is @diagnostic.LabelStyle::Primary
      })
    }) else {
    fail("expected graph parser diagnostics to include a primary label")
  }
  guard snap.diagnostics
    .items()
    .all(diagnostic => {
      diagnostic.labels.all(label => {
        !(label.style is @diagnostic.LabelStyle::Primary) ||
        label.span.source_id == source_id
      })
    }) else {
    fail("expected every primary label to retain the caller source id")
  }
}

///|
test "LiveGraph::preview_changes isolates candidates, matches fresh evaluation, and preserves control equivalence" {
  let source_id = @diagnostic.SourceId("graph-candidate-isolation")
  let base_source =
    #|osc = sine(freq: 440)
    #|filter = lowpass(cutoff: 1200, input: osc)
    #|out = speaker(input: filter)
  let live = @graph-dsl.LiveGraph(base_source, source_id~)
  let control = @graph-dsl.LiveGraph(base_source, source_id~)

  let committed0 = live.state()
  guard committed0 is Current(doc0) else { fail("expected initial Current") }
  let osc_id0 = node_id(doc0, "osc")
  let filter_id0 = node_id(doc0, "filter")
  let out_id0 = node_id(doc0, "out")

  // Candidate A: valid frequency edit (440 -> 880)
  let edit_a = ok_lowered(
    doc0.set_number(node="osc", param="freq", value="880"),
  ).change_set()
  // Candidate B: syntax error (missing numeric value for freq)
  let freq_pos = base_source.find("440").unwrap()
  let edit_b = @text_change.ChangeSet::without_source(
    old_length=base_source.length(),
    edits=[{ start: freq_pos, end: freq_pos + 3, text: "", }],
  )
  // Candidate C: semantic projection error (unresolved input reference)
  let input_pos = base_source.find("input: osc").unwrap() + 7
  let edit_c = @text_change.ChangeSet::without_source(
    old_length=base_source.length(),
    edits=[{ start: input_pos, end: input_pos + 3, text: "missing_osc", }],
  )
  // Candidate D: disjoint multi-hunk edit + UTF-16 surrogate boundary (emoji comment)
  let cutoff_pos = base_source.find("1200").unwrap()
  let edit_d = @text_change.ChangeSet::without_source(
    old_length=base_source.length(),
    edits=[
      { start: freq_pos, end: freq_pos + 3, text: "660", },
      { start: cutoff_pos, end: cutoff_pos + 4, text: "1500", },
      {
        start: base_source.length(),
        end: base_source.length(),
        text: "\n# 🎛️",
      },
    ],
  )

  // Evaluate A -> B -> C -> D -> A, then reverse order D -> C -> B -> A.
  let res_a1 = live.preview_changes(edit_a)
  let res_b1 = live.preview_changes(edit_b)
  let res_c1 = live.preview_changes(edit_c)
  let res_d1 = live.preview_changes(edit_d)
  let res_a2 = live.preview_changes(edit_a)

  let res_d2 = live.preview_changes(edit_d)
  let res_c2 = live.preview_changes(edit_c)
  let res_b2 = live.preview_changes(edit_b)
  let res_a3 = live.preview_changes(edit_a)

  // Order and repetition independence.
  @debug.assert_eq(res_a1, res_a2)
  @debug.assert_eq(res_a1, res_a3)
  @debug.assert_eq(res_b1, res_b2)
  @debug.assert_eq(res_c1, res_c2)
  @debug.assert_eq(res_d1, res_d2)

  // Compare each candidate against a fresh LiveGraph evaluated from the same basis.
  let fresh_eval = (cs : @text_change.ChangeSet) => {
    let fresh = @graph-dsl.LiveGraph(base_source, source_id~)
    try! fresh.apply_changes(cs)
    fresh.state()
  }
  @debug.assert_eq(res_a1, fresh_eval(edit_a))
  @debug.assert_eq(res_b1, fresh_eval(edit_b))
  @debug.assert_eq(res_c1, fresh_eval(edit_c))
  @debug.assert_eq(res_d1, fresh_eval(edit_d))

  assert_true(res_b1 is @graph-dsl.GraphState::Rejected(reason=Parser(_), ..))
  assert_true(
    res_c1 is @graph-dsl.GraphState::Rejected(reason=Projection(_), ..),
  )

  // Discard all candidates: committed state and node IDs stay completely untouched.
  @debug.assert_eq(live.state(), committed0)
  guard live.state() is Current(after_discard) else {
    fail("expected Current after discard")
  }
  @debug.assert_eq(node_id(after_discard, "osc"), osc_id0)
  @debug.assert_eq(node_id(after_discard, "filter"), filter_id0)
  @debug.assert_eq(node_id(after_discard, "out"), out_id0)

  // Apply a real edit to both `live` and `control` (which saw no candidates).
  let real_edit = ok_lowered(
    doc0.set_number(node="filter", param="cutoff", value="900"),
  ).change_set()
  live.apply_changes(real_edit)
  control.apply_changes(real_edit)
  @debug.assert_eq(live.state(), control.state())
  guard live.state() is Current(committed1) else {
    fail("expected Current after real edit")
  }
  @debug.assert_eq(node_id(committed1, "osc"), osc_id0)
  @debug.assert_eq(node_id(committed1, "filter"), filter_id0)
  @debug.assert_eq(node_id(committed1, "out"), out_id0)
}
