// settings_attachment_test.mbt — blackbox behavior matrix for the semantic
// settings attachment.

///|
fn doc_id_of(doc : @json-settings.SettingsDoc, key : String) -> String? {
  for s in doc.settings() {
    if s.key == key {
      return Some(s.id)
    }
  }
  None
}

///|
fn ok_doc(
  result : Result[@json-settings.SettingsDoc, String],
) -> @json-settings.SettingsDoc {
  match result {
    Ok(doc) => doc
    Err(msg) => abort("expected Ok settings doc, got Err: " + msg)
  }
}

///|
fn single_change(
  source_len : Int32,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @text_change.ChangeSet {
  try! @text_change.ChangeSet::without_source(old_length=source_len, edits=[
    @text_change.Edit::{ start, end: start + delete_len, text: inserted, },
  ])
}

///|
test "initial valid object projects to Current with two settings" {
  let source_id = @diagnostic.SourceId("json-settings-initial-valid")
  let a = @json-settings.SettingsAttachment(
    source_id, "{\"gain\":1,\"cutoff\":2}",
  )
  inspect(a.state(), content="Current")
  let doc = ok_doc(a.current_result())
  @debug.assert_eq(doc.settings().map(s => s.key), ["gain", "cutoff"])
  @debug.assert_eq(doc.settings().map(s => s.value), [1.0, 2.0])
  @debug.assert_eq(doc.settings().map(s => s.id), ["setting#0", "setting#1"])
}

///|
test "malformed source blocks at parser, retains last good" {
  let source_id = @diagnostic.SourceId("json-settings-parser-blocked-last-good")
  let a = @json-settings.SettingsAttachment(
    source_id, "{\"gain\":1,\"cutoff\":2}",
  )
  let good = ok_doc(a.current_result())
  a.replace_source("{\"gain\":}")
  inspect(a.state(), content="ParserBlocked")
  assert_true(a.current_result() is Err(_))
  assert_true(a.last_good() == Some(good))
}

///|
test "projection-invalid value blocks at projection, retains last good" {
  let source_id = @diagnostic.SourceId(
    "json-settings-projection-blocked-last-good",
  )
  let a = @json-settings.SettingsAttachment(source_id, "{\"gain\":1}")
  let good = ok_doc(a.current_result())
  a.replace_source("{\"gain\":\"loud\"}")
  inspect(a.state(), content="ProjectionBlocked")
  assert_true(a.current_result() is Err(_))
  assert_true(a.last_good() == Some(good))
}

///|
test "recovery after failure returns Current and keeps unchanged-key id" {
  let source_id = @diagnostic.SourceId("json-settings-recovery")
  let a = @json-settings.SettingsAttachment(source_id, "{\"gain\":1}")
  let id_before = doc_id_of(ok_doc(a.current_result()), "gain")
  a.replace_source("{\"gain\":}")
  inspect(a.state(), content="ParserBlocked")
  a.replace_source("{\"gain\":5}")
  inspect(a.state(), content="Current")
  let id_after = doc_id_of(ok_doc(a.current_result()), "gain")
  inspect(ok_doc(a.current_result()).settings()[0].value, content="5")
  @debug.assert_eq(id_before, id_after)
}

///|
test "apply_changes preserves ids through the edited value" {
  let source_id = @diagnostic.SourceId("json-settings-apply-edit-value")
  let source = "{\"gain\":1,\"cutoff\":2}"
  let a = @json-settings.SettingsAttachment(source_id, source)
  let before = ok_doc(a.current_result())
  let gain_before = doc_id_of(before, "gain")
  let cutoff_before = doc_id_of(before, "cutoff")
  try! a.apply_changes(single_change(source.length(), 8, 1, "10"))
  inspect(a.state(), content="Current")
  let after = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(after, "gain"), gain_before)
  @debug.assert_eq(doc_id_of(after, "cutoff"), cutoff_before)
  inspect(after.settings()[0].value, content="10")
}

///|
test "apply_changes insertion preserves trailing settings' ids" {
  let source_id = @diagnostic.SourceId("json-settings-apply-edit-insertion")
  let source = "{\"a\":1,\"b\":2}"
  let a = @json-settings.SettingsAttachment(source_id, source)
  let before = ok_doc(a.current_result())
  let a_id = doc_id_of(before, "a")
  let b_id = doc_id_of(before, "b")
  try! a.apply_changes(single_change(source.length(), 1, 0, "\"c\":0,"))
  inspect(a.state(), content="Current")
  let after = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(after, "a"), a_id)
  @debug.assert_eq(doc_id_of(after, "b"), b_id)
  @debug.assert_eq(doc_id_of(after, "c"), Some("setting#2"))
}

///|
test "duplicate keys block at projection and retain last good" {
  let source_id = @diagnostic.SourceId("json-settings-duplicate-keys")
  let a = @json-settings.SettingsAttachment(source_id, "{\"a\":1}")
  let good = ok_doc(a.current_result())
  a.replace_source("{\"a\":1,\"a\":2}")
  inspect(a.state(), content="ProjectionBlocked")
  assert_true(a.last_good() == Some(good))
}

///|
test "initial malformed source has no last_good" {
  let source_id = @diagnostic.SourceId("json-settings-initial-malformed")
  let a = @json-settings.SettingsAttachment(source_id, "{")
  inspect(a.state(), content="ParserBlocked")
  assert_true(a.last_good() is None)
}

///|
test "fresh IDs fill baseline holes without colliding with preserved suffix IDs" {
  let source = "{\"a\":1,\"b\":2,\"c\":3}"
  let a = @json-settings.SettingsAttachment(
    @diagnostic.SourceId("json-settings-id-holes"),
    source,
  )
  let initial = ok_doc(a.current_result())
  let retired_id = doc_id_of(initial, "b").unwrap()
  try! a.apply_changes(single_change(source.length(), 7, 6, ""))
  let retained = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(retained, "a"), doc_id_of(initial, "a"))
  @debug.assert_eq(doc_id_of(retained, "c"), doc_id_of(initial, "c"))
  try! a.apply_changes(single_change(13, 7, 0, "\"d\":4,\"e\":5,"))
  let current = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(current, "a"), doc_id_of(retained, "a"))
  @debug.assert_eq(doc_id_of(current, "c"), doc_id_of(retained, "c"))
  @debug.assert_eq(doc_id_of(current, "d"), Some(retired_id))
  let next_id = doc_id_of(current, "e").unwrap()
  for setting in initial.settings() {
    assert_true(next_id != setting.id)
  }
}

///|
test "adjacent edits recovering from syntax error preserve setting ID" {
  let source = "{\"a\":1}"
  let a = @json-settings.SettingsAttachment(
    @diagnostic.SourceId("json-settings-adjacent-recovery"),
    source,
  )
  let initial = ok_doc(a.current_result())
  let id_a = doc_id_of(initial, "a")
  // Delete leading '{' -> invalid JSON `"a":1}`
  try! a.apply_changes(single_change(source.length(), 0, 1, ""))
  assert_true(a.state() is @json-settings.SettingsState::ParserBlocked)
  // Replace `"a"` with `{"a"` -> valid JSON `{"a":1}`
  try! a.apply_changes(single_change(source.length() - 1, 0, 3, "{\"a\""))
  let recovered = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(recovered, "a"), id_a)
}

///|
test "replace_source changing only outer values preserves unchanged setting IDs" {
  let source = "{\"a\":1,\"b\":2,\"c\":3}"
  let a = @json-settings.SettingsAttachment(
    @diagnostic.SourceId("json-settings-replace-source-ids"),
    source,
  )
  let initial = ok_doc(a.current_result())
  a.replace_source("{\"a\":5,\"b\":2,\"c\":4}")
  let updated = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(updated, "a"), doc_id_of(initial, "a"))
  @debug.assert_eq(doc_id_of(updated, "b"), doc_id_of(initial, "b"))
  @debug.assert_eq(doc_id_of(updated, "c"), doc_id_of(initial, "c"))
}

///|
test "history overflow past 256 rejected edits preserves unchanged setting IDs" {
  let source = "{\"a\":1,\"b\":2,\"c\":3}"
  let a = @json-settings.SettingsAttachment(
    @diagnostic.SourceId("json-settings-history-overflow-ids"),
    source,
  )
  let initial = ok_doc(a.current_result())
  // Enter invalid state
  try! a.apply_changes(single_change(source.length(), 0, 1, ""))
  let mut cur_len = source.length() - 1
  // Stay invalid past max_transition_history (256)
  for _ in 0..<256 {
    try! a.apply_changes(single_change(cur_len, cur_len, 0, " "))
    cur_len += 1
  }
  assert_true(a.state() is @json-settings.SettingsState::ParserBlocked)
  // Recover with outer values changed
  try! a.apply_changes(
    single_change(cur_len, 0, cur_len, "{\"a\":5,\"b\":2,\"c\":4}"),
  )
  let recovered = ok_doc(a.current_result())
  @debug.assert_eq(doc_id_of(recovered, "a"), doc_id_of(initial, "a"))
  @debug.assert_eq(doc_id_of(recovered, "b"), doc_id_of(initial, "b"))
  @debug.assert_eq(doc_id_of(recovered, "c"), doc_id_of(initial, "c"))
}
