///|
test "json role view matches pure initial projection" {
  let source_id = @diagnostic.SourceId("json-role-view-initial")
  let source = "{ \"name\": \"Alice\" }"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let roles = parser.view(@json.roles, label="json_role_spans")
  defer roles.detach()
  let expected = @json.roles(parser.syntax_tree().read_or_abort())
  assert_eq(roles.current(), expected)
}

///|
test "json role view updates after syntax parser edit" {
  let source_id = @diagnostic.SourceId("json-role-view-edit")
  let source = "{ \"name\": \"Alice\" }"
  let updated = "{ \"name\": \"Bob\" }"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let roles = parser.view(@json.roles, label="json_role_spans")
  defer roles.detach()
  try! parser.apply_changes(
    try! @text_change.ChangeSet::without_source(old_length=source.length(), edits=[
      @text_change.Edit::{ start: 11, end: 16, text: "Bob", },
    ]),
  )
  let fresh_parser = @reactive.ReactiveParser(
    updated,
    @json.json_language,
    source_id~,
  )
  let expected = @json.roles(
    fresh_parser.syntax_tree().read_or_abort(),
  )
  assert_eq(roles.current(), expected)
}

///|
test "json role view survives parser runtime gc" {
  let source_id = @diagnostic.SourceId("json-role-view-gc")
  let source = "{ \"name\": \"Alice\" }"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let roles = parser.view(@json.roles, label="json_role_spans")
  defer roles.detach()
  parser.runtime().gc()
  let fresh_parser = @reactive.ReactiveParser(
    source,
    @json.json_language,
    source_id~,
  )
  let expected = @json.roles(
    fresh_parser.syntax_tree().read_or_abort(),
  )
  assert_eq(roles.current(), expected)
}

///|
test "json role view exports editor-neutral spans" {
  let source_id = @diagnostic.SourceId("json-role-view-export")
  let source = "{\"a\": [\"x\", 1]}"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let roles = parser.view(@json.roles, label="json_role_spans")
  defer roles.detach()
  let expected = @json.export_roles(
    @json.roles(parser.syntax_tree().read_or_abort()),
  )
  assert_eq(@json.export_roles(roles.current()), expected)
  assert_true(parser.diagnostics().read_or_abort().is_empty())
}

///|
test "json role view keeps diagnostics parser-owned" {
  let source_id = @diagnostic.SourceId("json-role-view-diagnostics")
  let source = "{\"a\" 1}"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let roles = parser.view(@json.roles, label="json_role_spans")
  defer roles.detach()
  let spans = roles.current()
  let exported = @json.export_roles(spans)
  let diagnostics = parser.diagnostics().read_or_abort()
  assert_true(diagnostics.length() > 0)
  assert_true(spans.any(span => span.role() == Error))
  assert_true(exported.any(span => span.role() == "error"))
}
