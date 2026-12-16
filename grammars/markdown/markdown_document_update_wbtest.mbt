///|
fn document_update_replace(
  source : String,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> String {
  source[:start].to_owned() + inserted + source[start + delete_len:].to_owned()
}

///|
fn document_update_match_indexes(
  update : MarkdownDocumentUpdate,
  previous : MarkdownPreviousUpdate?,
) -> Array[Int32?] {
  update
  .top_level_blocks(previous~)
  .map(block => block.matched_previous_block_index())
}

///|
fn assert_document_update_matches_direct(
  parser : @reactive.ReactiveParser,
  update : MarkdownDocumentUpdate,
  extensions : MarkdownExtensions,
) -> Unit raise {
  let snapshot = parser.snapshot().read_or_abort()
  let direct = experimental_markdown_ir_from_syntax_snapshot(
    snapshot,
    extensions~,
  )
  assert_eq(update.document().semantic_read().ir(), direct)
  assert_eq(
    update.top_level_blocks(previous=None).length(),
    direct.children().length(),
  )
}

///|
test "document updates gate matches by the accepted direct previous update" {
  let source = "Alpha.\n\nBeta.\n"
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-gating"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser)

  let initial = updates.document_update()
  assert_eq(document_update_match_indexes(initial, None), [None, None])

  let repeated = updates.document_update()
  assert_eq(
    document_update_match_indexes(repeated, Some(initial.as_previous())),
    [Some(0), Some(1)],
  )

  let skipped = updates.document_update()
  assert_eq(
    document_update_match_indexes(skipped, Some(initial.as_previous())),
    [None, None],
  )
  assert_eq(
    document_update_match_indexes(skipped, Some(repeated.as_previous())),
    [Some(0), Some(1)],
  )
}

///|
test "document updates expose only unchanged direct-previous blocks" {
  let source = "Alpha.\n\nBeta.\n\nGamma.\n"
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-local-edit"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser)
  let initial = updates.document_update()

  let beta = source.find("Beta").unwrap()
  let changed = document_update_replace(source, beta, 1, "Z")
  apply_test_edit(parser, TestEdit::replace(beta, beta + 1, beta + 1), changed)
  let update = updates.document_update()
  assert_document_update_matches_direct(
    parser,
    update,
    MarkdownExtensions::none(),
  )
  assert_eq(
    document_update_match_indexes(update, Some(initial.as_previous())),
    [Some(0), None, Some(2)],
  )
  assert_eq(document_update_match_indexes(update, None), [None, None, None])
}

///|
test "document updates reject a previous update from another producer" {
  let source = "Alpha.\n\nBeta.\n"
  let first_parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-first-producer"),
    source,
    @cst.language,
  )
  let first = MarkdownDocumentUpdates(first_parser).document_update()
  let replacement_parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-replacement-producer"),
    source,
    @cst.language,
  )
  let replacement = MarkdownDocumentUpdates(replacement_parser).document_update()
  assert_eq(
    document_update_match_indexes(replacement, Some(first.as_previous())),
    [None, None],
  )
}

///|
test "document updates hide matches for insert delete move and definitions" {
  let source = "[ref]: /a\n\nAlpha [x][ref].\n\nBeta.\n"
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-fallbacks"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser)
  let initial = updates.document_update()

  let insertion = source.find("Beta").unwrap()
  let inserted_text = "Inserted.\n\n"
  let inserted_source = document_update_replace(
    source, insertion, 0, inserted_text,
  )
  apply_test_edit(
    parser,
    TestEdit::insert(insertion, inserted_text.length()),
    inserted_source,
  )
  let inserted = updates.document_update()
  assert_eq(
    document_update_match_indexes(inserted, Some(initial.as_previous())),
    [None, None, None],
  )

  apply_test_edit(
    parser,
    TestEdit::delete(insertion, insertion + inserted_text.length()),
    source,
  )
  let deleted = updates.document_update()
  assert_eq(
    document_update_match_indexes(deleted, Some(inserted.as_previous())),
    [None, None],
  )

  let definition = source.find("/a").unwrap() + 1
  let changed_definition = document_update_replace(source, definition, 1, "b")
  apply_test_edit(
    parser,
    TestEdit::replace(definition, definition + 1, definition + 1),
    changed_definition,
  )
  let definition_update = updates.document_update()
  assert_eq(
    document_update_match_indexes(
      definition_update,
      Some(deleted.as_previous()),
    ),
    [None, None],
  )
}

///|
test "document updates preserve task semantics and recover after fallback" {
  let source = "- [ ] first task\n\nParagraph alpha.\n\nTail omega.\n"
  let extensions = MarkdownExtensions::task_list()
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-task-list"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser, extensions~)
  let initial = updates.document_update()
  assert_document_update_matches_direct(parser, initial, extensions)

  let task_position = source.find("[ ]").unwrap() + 1
  let checked_source = document_update_replace(source, task_position, 1, "x")
  apply_test_edit(
    parser,
    TestEdit::replace(task_position, task_position + 1, task_position + 1),
    checked_source,
  )
  let checked = updates.document_update()
  assert_document_update_matches_direct(parser, checked, extensions)
  assert_eq(
    document_update_match_indexes(checked, Some(initial.as_previous())),
    [None, Some(1), Some(2)],
  )

  let tail = checked_source.find("Tail").unwrap()
  let recovered_source = document_update_replace(
    checked_source, tail, 0, "```\n",
  )
  apply_test_edit(parser, TestEdit::insert(tail, 4), recovered_source)
  let recovered = updates.document_update()
  assert_document_update_matches_direct(parser, recovered, extensions)
  assert_eq(
    document_update_match_indexes(recovered, Some(checked.as_previous())),
    [Some(0), Some(1), None],
  )
}

///|
test "document updates fail closed for moves and duplicate block content" {
  let source = "Same.\n\nMiddle.\n\nSame.\n"
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-move"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser)
  let initial = updates.document_update()
  let moved_source = "Same.\n\nSame.\n\nMiddle.\n"
  apply_test_edit(
    parser,
    TestEdit::replace(0, source.length(), moved_source.length()),
    moved_source,
  )
  let moved = updates.document_update()
  assert_eq(document_update_match_indexes(moved, Some(initial.as_previous())), [
    None,
    None,
    None,
  ])
}

///|
test "document updates hide matches while diagnostics are present" {
  let source = "Alpha.\n\nBeta.\n"
  let parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-diagnostics"),
    source,
    @cst.language,
  )
  let updates = MarkdownDocumentUpdates(parser)
  let initial = updates.document_update()
  // With immutable DiagnosticSet, a parser with diagnostics is created via a language that reports one.
  let diag_lang : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
    lexer=@lexer.new(),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        if ctx.peek() is BlankLine {
          ctx.bump(@syntax.BlankLineToken)
        } else {
          let _ = ctx.node(@syntax.ParagraphNode, fn() {
            while !ctx.at_eof() && !(ctx.peek() is BlankLine) {
              if ctx.current_text().data().contains("!") {
                ctx.error_at_current("synthetic diagnostic")
              }
              ctx.bump(@syntax.TextToken)
            }
          })
        }
      }
    },
  )
  let diag_parser = @reactive.ReactiveParser(
    @diagnostic.SourceId("document-update-diagnostics"),
    source,
    diag_lang,
  )
  let diag_updates = MarkdownDocumentUpdates(diag_parser)
  let diag_initial = diag_updates.document_update()
  diag_parser.replace_source(source + "!")
  let dirty = diag_updates.document_update()
  assert_eq(
    document_update_match_indexes(dirty, Some(diag_initial.as_previous())),
    [None, None],
  )
  ignore(initial)
}

///|
test "document update match validation rejects duplicate and invalid indexes" {
  assert_eq(validated_document_update_matches([Some(0), Some(0)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(0), Some(2)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(1), Some(0)], Some(2)), [
    Some(1),
    Some(0),
  ])
}

///|
test "document update nodes belong only to their update document" {
  let source = "Alpha.\n\nBeta.\n"
  let source_id = @diagnostic.SourceId("document-update-node-membership")
  let parser = @reactive.ReactiveParser(source_id, source, @cst.language)
  let update = MarkdownDocumentUpdates(parser).document_update()
  let document = update.document()
  let node = update.top_level_blocks(previous=None)[0].node()
  assert_true(document.source_span(node) is Some(_))
  assert_true(parse(source, source_id~).source_span(node) is None)
}

///|
test "lightweight nodes require their document for source queries" {
  let source_id = @diagnostic.SourceId("lightweight-node-membership")
  let first = parse("Alpha.\n", source_id~)
  let node = first.root().children()[0]
  assert_true(first.source_span(node) is Some(_))

  let second = parse("Alpha.\n", source_id~)
  assert_true(second.source_span(node) is None)
  assert_true(node.view() is MarkdownNodeView::Paragraph)
  assert_true(
    node.children()[0].view() is MarkdownNodeView::Text(value="Alpha."),
  )
}
