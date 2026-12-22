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
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 6, end: 7, text: "2", }],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
test "incremental: edit value in array matches full reparse" {
  let source_id = @diagnostic.SourceId("json-incremental-array-value")
  let source = "[1, 2, 3]"
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 4, end: 5, text: "9", }],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
test "incremental: edit inside large object reuses unchanged sibling subtrees" {
  let source_id = @diagnostic.SourceId("json-incremental-reuse-siblings")
  let source = "{\"first\": {\"alpha\": [1, 2, 3, 4, 5]}, \"second\": {\"beta\": [6, 7, 8, 9, 10]}}"
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 21, end: 22, text: "99", }],
  )
  let reused = @testing.assert_changes_match_full_parse(
    source,
    changes,
    @json.json_language,
    source_id~,
  )
  inspect(reused > 0, content="true")
}

///|
test "incremental: nested array beyond max depth stays equivalent" {
  let source_id = @diagnostic.SourceId("json-incremental-deep-nesting")
  let source = nested_array_source(520, "1")
  let leaf_pos = 520
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: leaf_pos, end: leaf_pos + 1, text: "2", },
    ],
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      @json.json_language,
      source_id~,
    ),
  )
}

///|
test "incremental: reactive parser derive_ast tracks edits" {
  let source_id = @diagnostic.SourceId("json-incremental-reactive-ast")
  let source = "{\"a\": 1, \"b\": [true, null]}"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let ast = parser.derive_ast(@json.json_fold_node)
  inspect(ast.read_or_abort().to_string().contains("1"), content="true")
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 6, end: 7, text: "42", }],
  )
  try! parser.apply_changes(changes)
  inspect(ast.read_or_abort().to_string().contains("42"), content="true")
}

///|
test "incremental: reactive derive_ast backdates on trivia and no-op edits" {
  let source_id = @diagnostic.SourceId("json-reactive-backdate")
  let source = "{\"a\": 1, \"b\": [true, null]}"
  let parser = @reactive.ReactiveParser(source, @json.json_language, source_id~)
  let mut fold_calls = 0
  let ast = parser.derive_ast(fn(node, recurse) {
    fold_calls += 1
    @json.json_fold_node(node, recurse)
  })
  let mut downstream_runs = 0
  let summary = @incr.Derived(
    parser.runtime(),
    () => {
      downstream_runs += 1
      match ast.read_or_abort() {
        Object(entries) => entries.length()
        _ => 0
      }
    },
    label="json_ast_summary",
  )
  assert_eq(summary.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Whitespace-only edit: AST is structurally equal so downstream backdates.
  let trivia_edit = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 5, end: 6, text: "   ", }],
  )
  try! parser.apply_changes(trivia_edit)
  assert_eq(summary.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Identical source replacement: syntax_view backdates and skips fold.
  let fold_calls_before_noop = fold_calls
  parser.replace_source(parser.source().read_or_abort())
  assert_eq(summary.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_calls, fold_calls_before_noop)
}
