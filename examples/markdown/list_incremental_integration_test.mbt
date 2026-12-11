///|
fn list_incremental_html(ir : @markdown.MarkdownIR) -> String raise {
  match
    @markdown.experimental_markdown_ir_to_commonmark_html_with_raw_html_policy(
      ir,
      Escape,
    ) {
    Ok(html) => html
    Err(error) => fail(@debug.to_string(error))
  }
}

///|
fn assert_list_incremental_parity(
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
) -> Unit raise {
  let source_id = @diagnostic.SourceId("markdown-list-incremental-" + label)
  let incremental = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  assert_true(edit.start >= 0 && edit.old_len >= 0 && edit.new_len >= 0)
  assert_true(edit.old_end() <= source.length())
  assert_true(edit.new_end() <= updated.length())
  assert_eq(source[:edit.start].to_owned(), updated[:edit.start].to_owned())
  assert_eq(
    source[edit.old_end():].to_owned(),
    updated[edit.new_end():].to_owned(),
  )
  apply_test_edit(incremental, edit, updated)
  let fresh = @reactive.ReactiveParser(
    source_id, updated, @markdown.markdown_language,
  )
  let incremental_syntax = incremental.syntax_tree().read_or_abort()
  let fresh_syntax = fresh.syntax_tree().read_or_abort()
  let (direct_cst, direct_diagnostics) = try! @markdown.parse_cst(
    source_id, updated,
  )
  let direct_syntax = @seam.SyntaxNode::from_cst(direct_cst)
  if incremental_syntax.cst_node() != direct_cst {
    fail(
      label +
      "\ninc=" +
      @debug.to_string(incremental_syntax) +
      "\ndirect=" +
      @debug.to_string(direct_syntax),
    )
  }
  assert_true(fresh_syntax.cst_node() == direct_cst)
  assert_eq(
    incremental.diagnostics().read_or_abort(),
    fresh.diagnostics().read_or_abort(),
  )
  assert_eq(fresh.diagnostics().read_or_abort(), direct_diagnostics)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  assert_eq(
    @markdown.project_markdown_roles(incremental_syntax),
    @markdown.project_markdown_roles(fresh_syntax),
  )
  assert_eq(
    @markdown.project_markdown_roles(fresh_syntax),
    @markdown.project_markdown_roles(direct_syntax),
  )
  let incremental_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    incremental_syntax,
    incremental.diagnostics().read_or_abort(),
  )
  let fresh_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    fresh_syntax,
    fresh.diagnostics().read_or_abort(),
  )
  let direct_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, direct_syntax, direct_diagnostics,
  )
  assert_eq(incremental_ir, fresh_ir)
  assert_eq(fresh_ir, direct_ir)
  assert_eq(
    list_incremental_html(incremental_ir),
    list_incremental_html(fresh_ir),
  )
  assert_eq(list_incremental_html(fresh_ir), list_incremental_html(direct_ir))
  ignore(
    markdown_incremental_edit_reuse_count(
      source_id, label, source, edit, updated,
    ),
  )
}

///|
test "list incremental construction destruction boundaries content and recovery stay fresh-parity" {
  let cases : Array[(String, String, TestEdit, String)] = [
    (
      "construction",
      "- a\n- b\n",
      TestEdit::new("- a\n".length(), 3, 5),
      "- a\n  - b\n",
    ),
    (
      "destruction",
      "- a\n  - b\n",
      TestEdit::delete("- a\n".length(), "- a\n  - b\n".length()),
      "- a\n",
    ),
    (
      "boundary-movement",
      "- a\n- b\n",
      TestEdit::insert("- a\n".length(), 1),
      "- a\n\n- b\n",
    ),
    ("content-edit", "- foo\n", TestEdit::new(2, 3, 3), "- bar\n"),
    ("malformed-intermediate", "- [a](u)\n", TestEdit::new(2, 6, 2), "- [a\n"),
    (
      "blank-blockquote-boundary",
      "- a\n\n  >\n\n  b\n",
      TestEdit::new("- a\n\n  >\n\n  ".length(), 1, 1),
      "- a\n\n  >\n\n  c\n",
    ),
  ]
  for case in cases {
    let (label, source, edit, updated) = case
    assert_list_incremental_parity(label, source, edit, updated)
  }
}
