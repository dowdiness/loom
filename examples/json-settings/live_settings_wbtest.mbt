// live_settings_wbtest.mbt — whitebox integration regressions for
// baseline preservation across rejections and ordered edit steps.

///|
test "projection rejection preserves accepted baseline behavior" {
  let source_id = @diagnostic.SourceId("json-settings-projection-baseline")
  let a = LiveSettings("{\"gain\":1}", source_id~)
  guard a.state() is Current(before) else {
    abort("expected an accepted initial document")
  }
  let id_before = before.settings()[0].id
  a.replace_source("{\"gain\":\"loud\"}")
  assert_true(a.state() is Rejected(reason=Projection(_), ..))
  a.replace_source("{\"gain\":2}")
  guard a.state() is Current(after) else {
    abort("expected recovery to accept the document")
  }
  @debug.assert_eq(after.settings()[0].id, id_before)
}

///|
test "failed candidate does not consume ids from accepted baseline" {
  let source = "{\"a\":1,\"b\":2}"
  let a = LiveSettings(
    source,
    source_id=@diagnostic.SourceId("json-settings-no-id-leak"),
  )
  // Insert invalid setting `"c":"bad",` at offset 1 -> rejected at projection
  try! a.apply_changes(
    try! @text_change.ChangeSet::without_source(old_length=source.length(), edits=[
      @text_change.Edit::{ start: 1, end: 1, text: "\"c\":\"bad\",", },
    ]),
  )
  guard a.state() is Rejected(reason=Projection(_), last_good=Some(retained)) else {
    abort("expected Projection rejection with retained baseline")
  }
  inspect(retained.settings()[0].id, content="setting#0")
  inspect(retained.settings()[1].id, content="setting#1")

  // Fix `"bad"` -> `0` (offset 5, delete 5) -> now valid; `c` gets `setting#2`, `a`/`b` keep `setting#0`/`setting#1`
  let broken_len = "{\"c\":\"bad\",\"a\":1,\"b\":2}".length()
  try! a.apply_changes(
    try! @text_change.ChangeSet::without_source(old_length=broken_len, edits=[
      @text_change.Edit::{ start: 5, end: 10, text: "0", },
    ]),
  )
  guard a.state() is Current(recovered) else {
    abort("expected recovery to accept the document")
  }
  @debug.assert_eq(recovered.settings().map(s => (s.key, s.id)), [
    ("c", "setting#2"),
    ("a", "setting#0"),
    ("b", "setting#1"),
  ])
}
