///|
fn projection_attachment_test_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @reactive.ReactiveParser {
  try! @reactive.ReactiveParser(source_id, source, @markdown.markdown_language)
}

///|
fn direct_block_from_syntax_parser(
  parser : @reactive.ReactiveParser,
) -> @markdown.Block {
  let snapshot = parser.snapshot().read_or_abort()
  @markdown.experimental_markdown_ir_to_block(
    @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      parser.source_id(),
      snapshot.syntax,
      snapshot.diagnostics,
    ),
  )
}

///|
fn fresh_direct_block(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @markdown.Block {
  direct_block_from_syntax_parser(
    projection_attachment_test_parser(source_id, source),
  )
}

///|
test "markdown projection attachment matches the direct Block adapter" {
  let source_id = @diagnostic.SourceId("markdown-projection-attachment-initial")
  let parser = projection_attachment_test_parser(
    source_id, "# heading [ref]\n\nparagraph\n\n[ref]: /url \"title\"\n",
  )
  let attachment = @markdown.attach_markdown_projection(parser)
  assert_eq(attachment.projection(), direct_block_from_syntax_parser(parser))
  attachment.dispose()
}

///|
test "markdown projection attachment stays in parity across edit and reversal" {
  let source_id = @diagnostic.SourceId("markdown-projection-attachment-edit")
  let source = "alpha [x]\n\nbeta\n\n[x]: /one\n"
  let updated = "alpha [x]\n\nBETA\n\n[x]: /two\n"
  let parser = projection_attachment_test_parser(source_id, source)
  let attachment = @markdown.attach_markdown_projection(parser)
  apply_test_edit(
    parser,
    TestEdit::new(0, source.length(), updated.length()),
    updated,
  )
  assert_eq(attachment.projection(), direct_block_from_syntax_parser(parser))
  attachment.collect()
  assert_eq(attachment.projection(), direct_block_from_syntax_parser(parser))
  apply_test_edit(
    parser,
    TestEdit::new(0, updated.length(), source.length()),
    source,
  )
  assert_eq(attachment.projection(), direct_block_from_syntax_parser(parser))
  attachment.dispose()
}

///|
test "markdown projection attachment matches fresh Block families and recovery" {
  let fixtures = [
    ("# heading [x]\n\n[x]: /one\n", "## heading [x]\n\n[x]: /two\n"),
    ("> quote\n\n- first\n- second\n", "> changed\n\n1. first\n2. second\n"),
    ("```mbt\nlet x = 1\n```\n", "~~~mbt\nlet answer = 42\n~~~\n"),
    ("# prefix\n\n[unclosed\n", "# prefix\n\n[changed!\n"),
  ]
  for index, fixture in fixtures {
    let (source, updated) = fixture
    let source_id = @diagnostic.SourceId(
      "markdown-projection-attachment-family-" + index.to_string(),
    )
    let parser = projection_attachment_test_parser(source_id, source)
    let attachment = @markdown.attach_markdown_projection(parser)
    apply_test_edit(
      parser,
      TestEdit::new(0, source.length(), updated.length()),
      updated,
    )
    assert_eq(attachment.projection(), fresh_direct_block(source_id, updated))
    apply_test_edit(
      parser,
      TestEdit::new(0, updated.length(), source.length()),
      source,
    )
    assert_eq(attachment.projection(), fresh_direct_block(source_id, source))
    attachment.dispose()
  }
}

///|
test "markdown projection attachment disposal is idempotent" {
  let parser = projection_attachment_test_parser(
    @diagnostic.SourceId("markdown-projection-attachment-dispose"),
    "# heading\n",
  )
  let attachment = @markdown.attach_markdown_projection(parser)
  ignore(attachment.projection())
  attachment.dispose()
  attachment.dispose()
  ignore(direct_block_from_syntax_parser(parser))
}

///|
test "markdown projection attachment exposes immutable ReadOnlyArray Block values" {
  let parser = projection_attachment_test_parser(
    @diagnostic.SourceId("markdown-projection-attachment-detached"),
    "# heading\n\nparagraph\n",
  )
  let attachment = @markdown.attach_markdown_projection(parser)
  match attachment.projection() {
    Document(children) => {
      let readonly_children : ReadOnlyArray[@markdown.Block] = children
      assert_eq(readonly_children.length(), 2)
    }
    _ => fail("expected a document projection")
  }
  assert_eq(attachment.projection(), direct_block_from_syntax_parser(parser))
  attachment.dispose()
}

///|
test "derive_ast with ReadOnlyArray Block backdates on trivia and no-op edits" {
  let id = @diagnostic.SourceId("markdown-derive-ast-backdate")
  let source = "# Hello\n\nworld\n"
  let parser = @reactive.ReactiveParser(id, source, @markdown.markdown_language)
  let mut fold_calls = 0
  let ast = parser.derive_ast(fn(node, recurse) {
    fold_calls += 1
    @markdown.markdown_fold_node(node, recurse)
  })
  let mut downstream_runs = 0
  let block_count = @incr.Derived(
    parser.runtime(),
    () => {
      downstream_runs += 1
      match ast.read_or_abort() {
        Document(blocks) => blocks.length()
        _ => 0
      }
    },
    label="markdown_block_count",
  )
  assert_eq(block_count.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Blank-line spacing edit: AST is structurally equal so downstream backdates.
  let trivia_edit = try! @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.ReplaceRange(start=8, delete_len=0, inserted="\n"),
  ])
  try! parser.apply_changes(trivia_edit)
  assert_eq(block_count.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Identical source replacement: syntax_view backdates and skips fold.
  let fold_calls_before_noop = fold_calls
  parser.replace_source(parser.source().read_or_abort())
  assert_eq(block_count.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_calls, fold_calls_before_noop)
}
