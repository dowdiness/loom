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
