// settings_attachment_wbtest.mbt — whitebox integration regressions for
// baseline preservation across rejections and composed changes.

///|
test "projection rejection preserves accepted baseline behavior" {
  let source_id = @diagnostic.SourceId("json-settings-projection-baseline")
  let a = SettingsAttachment(source_id, "{\"gain\":1}")
  let before = match a.current_result() {
    Ok(doc) => doc
    Err(_) => abort("expected an accepted initial document")
  }
  let id_before = before.settings()[0].id
  a.replace_source("{\"gain\":\"loud\"}")
  inspect(a.state(), content="ProjectionBlocked")
  a.replace_source("{\"gain\":2}")
  inspect(a.state(), content="Current")
  let after = match a.current_result() {
    Ok(doc) => doc
    Err(_) => abort("expected recovery to accept the document")
  }
  @debug.assert_eq(after.settings()[0].id, id_before)
}

///|
test "failed candidate does not consume ids from accepted baseline" {
  let source = "{\"a\":1,\"b\":2}"
  let a = SettingsAttachment(
    @diagnostic.SourceId("json-settings-no-id-leak"),
    source,
  )
  // Insert invalid setting `"c":"bad",` at offset 1 -> rejected at projection
  try! a.apply_changes(
    try! @text_change.ChangeSet(source_length=source.length(), changes=[
      @text_change.ReplaceRange(
        start=1,
        delete_len=0,
        inserted="\"c\":\"bad\",",
      ),
    ]),
  )
  inspect(a.state(), content="ProjectionBlocked")
  let retained = a.last_good().unwrap()
  inspect(retained.settings()[0].id, content="setting#0")
  inspect(retained.settings()[1].id, content="setting#1")

  // Fix `"bad"` -> `0` (offset 5, delete 5) -> now valid; `c` gets `setting#2`, `a`/`b` keep `setting#0`/`setting#1`
  let broken_len = "{\"c\":\"bad\",\"a\":1,\"b\":2}".length()
  try! a.apply_changes(
    try! @text_change.ChangeSet(source_length=broken_len, changes=[
      @text_change.ReplaceRange(start=5, delete_len=5, inserted="0"),
    ]),
  )
  inspect(a.state(), content="Current")
  let recovered = match a.current_result() {
    Ok(doc) => doc
    Err(msg) => abort("expected recovery, got: " + msg)
  }
  @debug.assert_eq(recovered.settings().map(s => (s.key, s.id)), [
    ("c", "setting#2"),
    ("a", "setting#0"),
    ("b", "setting#1"),
  ])
}
