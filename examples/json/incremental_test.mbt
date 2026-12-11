///|
fn nested_array_source(depth : Int32, leaf : String) -> String {
  let builder = StringBuilder()
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_char('[')
  }
  builder.write_string(leaf)
  for _i = 0; _i < depth; _i = _i + 1 {
    builder.write_char(']')
  }
  builder.to_string()
}

///|
test "incremental: edit value in object matches full reparse" {
  let source_id = @diagnostic.SourceId("json-incremental-object-value")
  let source = "{\"a\": 1}"
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=6, delete_len=1, inserted="2"),
  ])
  ignore(
    @testing.assert_changes_match_full_parse(
      source_id, source, changes, @json.json_language,
    ),
  )
}

///|
test "incremental: edit value in array matches full reparse" {
  let source_id = @diagnostic.SourceId("json-incremental-array-value")
  let source = "[1, 2, 3]"
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=4, delete_len=1, inserted="9"),
  ])
  ignore(
    @testing.assert_changes_match_full_parse(
      source_id, source, changes, @json.json_language,
    ),
  )
}

///|
test "incremental: edit inside large object reuses unchanged sibling subtrees" {
  let source_id = @diagnostic.SourceId("json-incremental-reuse-siblings")
  let source = "{\"first\": {\"alpha\": [1, 2, 3, 4, 5]}, \"second\": {\"beta\": [6, 7, 8, 9, 10]}}"
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=21, delete_len=1, inserted="99"),
  ])
  let reused = @testing.assert_changes_match_full_parse(
    source_id, source, changes, @json.json_language,
  )
  inspect(reused > 0, content="true")
}

///|
test "incremental: nested array beyond max depth stays equivalent" {
  let source_id = @diagnostic.SourceId("json-incremental-deep-nesting")
  let source = nested_array_source(520, "1")
  let leaf_pos = 520
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=leaf_pos, delete_len=1, inserted="2"),
  ])
  ignore(
    @testing.assert_changes_match_full_parse(
      source_id, source, changes, @json.json_language,
    ),
  )
}

///|
test "incremental: reactive parser derive_ast tracks edits" {
  let source_id = @diagnostic.SourceId("json-incremental-reactive-ast")
  let source = "{\"a\": 1, \"b\": [true, null]}"
  let parser = @reactive.ReactiveParser(source_id, source, @json.json_language)
  let ast = parser.derive_ast(
    @loom.CstFold(fn(node, _) { @json.syntax_node_to_json(node) }),
  )
  inspect(ast.read_or_abort().to_string().contains("1"), content="true")
  let changes = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=6, delete_len=1, inserted="42"),
  ])
  try! parser.apply_changes(changes)
  inspect(ast.read_or_abort().to_string().contains("42"), content="true")
}
