///|
fn make_settings_json(count : Int32) -> String {
  let buf = StringBuilder()
  buf.write_string("{")
  for i = 0; i < count; i = i + 1 {
    if i > 0 {
      buf.write_string(",")
    }
    buf.write_string("\"k")
    buf.write_string(i.to_string())
    buf.write_string("\":")
    buf.write_string(i.to_string())
  }
  buf.write_string("}")
  buf.to_string()
}

///|
test "benchmark: settings attachment incremental value edit (50 keys)" (
  b : @bench.T,
) {
  let source_id = @diagnostic.SourceId("json-settings-bench-edit-50")
  let source = make_settings_json(50)
  let attachment = @json-settings.SettingsAttachment(source_id, source)
  let mut toggle = false
  b.bench(fn() {
    let repl = if toggle { "0" } else { "9" }
    toggle = !toggle
    let changes = try! @text_change.ChangeSet(
      source_length=source.length(),
      changes=[@text_change.ReplaceRange(start=6, delete_len=1, inserted=repl)],
    )
    try! attachment.apply_changes(changes)
    b.keep(attachment.state())
  })
}
