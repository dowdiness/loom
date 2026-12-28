///|
/// Iteratively verify every 4-tuple and interior node invariant in `flat`:
/// - every 4-tuple has valid `type_id` (`1..=node_count`), span, and `size`
/// - every child's span is contained within its parent's span
/// - sibling spans are in non-decreasing source order
/// - every interior node's `size` equals `4 + sum(child.size)`
fn assert_valid_json_flat_tree(
  flat : @seam.FlatTree,
  node_count : Int32,
) -> Unit raise {
  let buf = flat.buffer
  assert_eq(buf.length() % 4, 0)
  assert_true(flat.top_id >= 1 && flat.top_id <= node_count)
  let work : Array[(Int32, Int32, Int32, Int32)] = [
    (0, buf.length(), 0, flat.length),
  ]
  let mut visited_tuples : Int32 = 0
  while !work.is_empty() {
    let (slice_start, slice_end, parent_start, parent_end) = work.pop().unwrap()
    let mut i = slice_end - 4
    let mut next_sibling_start = parent_end
    while i >= slice_start {
      let type_id = buf[i]
      let start = buf[i + 1]
      let end = buf[i + 2]
      let size = buf[i + 3]
      visited_tuples = visited_tuples + 1
      assert_true(type_id >= 1 && type_id <= node_count)
      assert_true(parent_start <= start && start <= end && end <= parent_end)
      assert_true(end <= next_sibling_start)
      assert_true(size >= 4 && size % 4 == 0)
      let child_slice_start = i + 4 - size
      assert_true(child_slice_start >= slice_start)
      if size > 4 {
        work.push((child_slice_start, i, start, end))
      }
      next_sibling_start = start
      i = child_slice_start - 4
    }
    assert_eq(i, slice_start - 4)
  }
  assert_eq(visited_tuples * 4, buf.length())
}

///|
/// Independently collect expected post-order `(type_id, start, end)` tuples
/// from `syntax` (excluding root and skipped kinds) to verify exact structural
/// equivalence with `flat.buffer`.
fn collect_expected_postorder(
  spec : @seam.TreeExportSpec,
  syntax : @seam.SyntaxNode,
) -> Array[(Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32)] = []
  fn walk(node : @seam.SyntaxNode, is_root : Bool) -> Unit {
    for elem in node.elements() {
      match elem {
        @seam.SyntaxElement::Token(tok) =>
          match spec.node_id(tok.kind()) {
            Some(id) => out.push((id, tok.start(), tok.end()))
            None => ()
          }
        @seam.SyntaxElement::Node(child) => walk(child, false)
      }
    }
    if !is_root {
      match spec.node_id(node.kind()) {
        Some(id) => out.push((id, node.start(), node.end()))
        None => ()
      }
    }
  }
  walk(syntax, true)
  out
}

///|
test "json_tree_export_spec metadata and bracket pairs" {
  let spec = @json.json_tree_export_spec
  // 23 SyntaxKind variants minus WhitespaceToken and EofToken = 21 exported node types
  assert_eq(spec.node_count(), 21)
  assert_eq(
    spec.node_id(@seam.ToRawKind::to_raw(@json.SyntaxKind::WhitespaceToken)),
    None,
  )
  assert_eq(
    spec.node_id(@seam.ToRawKind::to_raw(@json.SyntaxKind::EofToken)),
    None,
  )
  assert_eq(
    spec.node_id(@seam.ToRawKind::to_raw(@json.SyntaxKind::RootNode)),
    Some(spec.top_id()),
  )
  let json_str = spec.to_json().stringify()
  assert_true(json_str.contains("\"closedBy\":[\"RBraceToken\"]"))
  assert_true(json_str.contains("\"openedBy\":[\"LBraceToken\"]"))
  assert_true(json_str.contains("\"closedBy\":[\"RBracketToken\"]"))
  assert_true(json_str.contains("\"openedBy\":[\"LBracketToken\"]"))
  assert_true(json_str.contains("\"name\":\"RootNode\",\"top\":true"))
  assert_true(json_str.contains("\"name\":\"ErrorNode\",\"error\":true"))
  assert_true(json_str.contains("\"name\":\"ErrorToken\",\"error\":true"))
  assert_true(!json_str.contains("\"EofToken\""))
}

///|
test "json FlatTree invariants and CST equivalence across valid, unclosed, error, and unicode inputs" {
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
    assert_eq(spec.unmapped_kinds(snap.syntax.cst_node()), [])
    let flat = try! spec.export_flat_tree(snap.syntax.cst_node())
    assert_eq(flat.length, src.length())
    assert_valid_json_flat_tree(flat, spec.node_count())

    // Verify exact post-order equivalence with the CST (minus skipped tokens).
    let expected = collect_expected_postorder(spec, snap.syntax)
    assert_eq(flat.buffer.length(), expected.length() * 4)
    for idx = 0; idx < expected.length(); idx = idx + 1 {
      let (exp_id, exp_start, exp_end) = expected[idx]
      assert_eq(flat.buffer[idx * 4], exp_id)
      assert_eq(flat.buffer[idx * 4 + 1], exp_start)
      assert_eq(flat.buffer[idx * 4 + 2], exp_end)
    }

    let meta = try! spec.export_flat_tree_into(snap.syntax.cst_node(), reusable)
    assert_eq(meta.top_id, flat.top_id)
    assert_eq(meta.length, flat.length)
    assert_eq(FixedArray::from_array(reusable), flat.buffer)
  }
}

///|
test "json FlatTree range-pruned export" {
  let spec = @json.json_tree_export_spec
  let src = "{\"first\": 1, \"second\": 2, \"third\": 3}"
  let snap = @json.json_language.parse_once(
    src,
    source_id=@diagnostic.SourceId("json-export-range"),
  )
  let full = try! spec.export_flat_tree(snap.syntax.cst_node())
  let sliced = try! spec.export_flat_tree(
    snap.syntax.cst_node(),
    start=13,
    end=24,
  )
  assert_valid_json_flat_tree(sliced, spec.node_count())
  assert_true(sliced.buffer.length() > 0)
  assert_true(sliced.buffer.length() < full.buffer.length())
}
