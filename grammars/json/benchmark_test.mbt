///|
fn make_large_json(num_entries : Int32) -> String {
  let buf = StringBuilder()
  buf.write_string("{")
  for i = 0; i < num_entries; i = i + 1 {
    if i > 0 {
      buf.write_string(", ")
    }
    buf.write_string("\"key_")
    buf.write_string(i.to_string())
    buf.write_string("\": ")
    buf.write_string((i * 10).to_string())
  }
  buf.write_string("}")
  buf.to_string()
}

///|
test "benchmark: json full parse (100 entries)" (b : @bench.T) {
  let source_id = @diagnostic.SourceId("json-bench-full-100")
  let source = make_large_json(100)
  b.bench(fn() {
    let snap = @json.json_language.parse_once(source, source_id~)
    b.keep(snap.syntax.end())
  })
}

///|
test "benchmark: json incremental edit (100 entries)" (b : @bench.T) {
  let source_id = @diagnostic.SourceId("json-bench-incr-100")
  let source = make_large_json(100)
  let parser = @loom.Parser(source, @json.json_language, source_id~)
  let mut toggle = false
  b.bench(fn() {
    let cur = parser.snapshot().source
    let repl = if toggle { "0" } else { "1" }
    toggle = !toggle
    let changes = try! @text_change.ChangeSet::without_source(
      old_length=cur.length(),
      edits=[@text_change.Edit::{ start: 10, end: 11, text: repl, }],
    )
    let snap = try! parser.apply_changes(changes)
    b.keep(snap.reuse_count)
  })
}
