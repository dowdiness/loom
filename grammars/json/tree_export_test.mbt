///|
fn assert_valid_json_flat_tree(
  flat : @seam.FlatTree,
  node_count : Int32,
) -> Unit raise {
  let buf = flat.buffer
  assert_eq(buf.length() % 4, 0)
  assert_true(flat.top_id >= 1 && flat.top_id <= node_count)
  let mut i = buf.length() - 4
  while i >= 0 {
    let type_id = buf[i]
    let start = buf[i + 1]
    let end = buf[i + 2]
    let size = buf[i + 3]
    assert_true(type_id >= 1 && type_id <= node_count)
    assert_true(start >= 0 && start <= end && end <= flat.length)
    assert_true(size >= 4 && size % 4 == 0)
    assert_true(i + 4 - size >= 0)
    i = i - size
  }
  assert_eq(i, -4)
}

///|
test "json_tree_export_spec metadata and bracket pairs" {
  let spec = @json.json_tree_export_spec
  // 23 SyntaxKind variants minus WhitespaceToken = 22 exported node types
  assert_eq(spec.node_count(), 22)
  assert_eq(
    spec.node_id(@seam.ToRawKind::to_raw(@json.SyntaxKind::WhitespaceToken)),
    None,
  )
  assert_eq(
    spec.node_id(@seam.ToRawKind::to_raw(@json.SyntaxKind::RootNode)),
    Some(spec.top_id()),
  )
  let json_str = spec.to_json_string()
  assert_true(json_str.contains("\"closedBy\":[\"RBraceToken\"]"))
  assert_true(json_str.contains("\"openedBy\":[\"LBraceToken\"]"))
  assert_true(json_str.contains("\"closedBy\":[\"RBracketToken\"]"))
  assert_true(json_str.contains("\"openedBy\":[\"LBracketToken\"]"))
  assert_true(json_str.contains("\"name\":\"RootNode\",\"top\":true"))
  assert_true(json_str.contains("\"name\":\"ErrorNode\",\"error\":true"))
  assert_true(json_str.contains("\"name\":\"ErrorToken\",\"error\":true"))
}

///|
test "json FlatTree invariants across valid, unclosed, error, and unicode inputs" {
  let spec = @json.json_tree_export_spec
  let cases = [
    ("valid", "{\"a\": [1, true, false, null, \"hi\"], \"b\": {}}"),
    ("empty", ""),
    ("unclosed", "{\"a\": [1, 2"),
    ("error", "{123: @@@, \"ok\": true}"),
    ("unicode", "{\"emoji\": \"😈\", \"jp\": \"日本語\"}"),
  ]
  let reusable : Array[Int32] = []
  for pair in cases {
    let (name, src) = pair
    let snap = @json.json_language.parse_once(
      src,
      source_id=@diagnostic.SourceId("json-export-" + name),
    )
    assert_eq(spec.unmapped_kinds(snap.syntax), [])
    let flat = spec.export_flat_tree(snap.syntax)
    assert_eq(flat.length, src.length())
    assert_valid_json_flat_tree(flat, spec.node_count())

    let top_id = spec.export_flat_tree_into(snap.syntax, reusable)
    assert_eq(top_id, flat.top_id)
    assert_eq(FixedArray::from_array(reusable), flat.buffer)
  }
}

///|
test "json FlatTree range-pruned export and flat diagnostics JSON" {
  let spec = @json.json_tree_export_spec
  let src = "{\"first\": 1, \"second\": 2, \"third\": 3}"
  let snap = @json.json_language.parse_once(
    src,
    source_id=@diagnostic.SourceId("json-export-range"),
  )
  let full = spec.export_flat_tree(snap.syntax)
  let sliced = spec.export_flat_tree(snap.syntax, start=13, end=24)
  assert_valid_json_flat_tree(sliced, spec.node_count())
  assert_true(sliced.buffer.length() > 0)
  assert_true(sliced.buffer.length() < full.buffer.length())

  let bad = @json.json_language.parse_once(
    "{\"a\": @}",
    source_id=@diagnostic.SourceId("json-export-diag"),
  )
  assert_true(!bad.diagnostics.is_empty())
  let diag_json = bad.diagnostics.to_flat_json_string()
  assert_true(diag_json.contains("\"severity\":\"error\""))
  assert_true(diag_json.contains("\"from\":"))
  assert_true(diag_json.contains("\"to\":"))
}
