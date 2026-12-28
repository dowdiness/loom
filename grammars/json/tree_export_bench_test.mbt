///|
test "benchmark: json export_flat_tree (500 entries, fresh alloc)" (
  b : @bench.T,
) {
  let source_id = @diagnostic.SourceId("json-bench-export-fresh-500")
  let source = make_large_json(500)
  let snap = @json.json_language.parse_once(source, source_id~)
  let spec = @json.json_tree_export_spec
  b.bench(fn() {
    let flat = try! spec.export_flat_tree(snap.syntax.cst_node())
    b.keep(flat.buffer.length())
  })
}

///|
test "benchmark: json export_flat_tree_into (500 entries, buffer reuse)" (
  b : @bench.T,
) {
  let source_id = @diagnostic.SourceId("json-bench-export-reuse-500")
  let source = make_large_json(500)
  let snap = @json.json_language.parse_once(source, source_id~)
  let spec = @json.json_tree_export_spec
  let buf : Array[Int32] = []
  b.bench(fn() {
    let meta = try! spec.export_flat_tree_into(snap.syntax.cst_node(), buf)
    b.keep(meta.top_id + buf.length())
  })
}
