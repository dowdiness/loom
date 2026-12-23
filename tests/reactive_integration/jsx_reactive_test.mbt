///|
test "derive_ast with ReadOnlyArray JsxNode backdates on trivia and no-op edits" {
  let id = @diagnostic.SourceId("jsx-derive-ast-backdate")
  let source = "<div id=\"a\"><span/></div>"
  let parser = @reactive.ReactiveParser(source, @jsx.jsx_language, source_id=id)
  let mut fold_calls = 0
  let ast = parser.derive_ast(fn(node, recurse) {
    fold_calls += 1
    @jsx.jsx_fold_node(node, recurse)
  })
  let mut downstream_runs = 0
  let root_children = @incr.Derived(
    parser.runtime(),
    () => {
      downstream_runs += 1
      match ast.read_or_abort() {
        Root(children~) => children.length()
        _ => 0
      }
    },
    label="jsx_root_children",
  )
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Attribute whitespace-only edit: AST is structurally equal so downstream backdates.
  let trivia_edit = try! @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start: 4, end: 5, text: "   ", }],
  )
  try! parser.apply_changes(trivia_edit)
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)

  // Identical source replacement: syntax_view backdates and skips fold.
  let fold_calls_before_noop = fold_calls
  parser.replace_source(parser.source().read_or_abort())
  assert_eq(root_children.read_or_abort(), 1)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_calls, fold_calls_before_noop)
}
