///|
fn assert_entity_reference_incremental_projection_parity(
  source_id : @diagnostic.SourceId,
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
  expected_html : String,
) -> Unit raise {
  ignore(
    markdown_incremental_edit_reuse_count(
      source_id, label, source, edit, updated,
    ),
  )
  let incremental = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  apply_test_edit(incremental, edit, updated)
  let fresh = @reactive.ReactiveParser(
    source_id, updated, @markdown.markdown_language,
  )
  let incremental_syntax = incremental.syntax_tree().read_or_abort()
  let fresh_syntax = fresh.syntax_tree().read_or_abort()
  let incremental_diagnostics = incremental.diagnostics().read_or_abort()
  let fresh_diagnostics = fresh.diagnostics().read_or_abort()
  let incremental_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, incremental_syntax, incremental_diagnostics,
  )
  let fresh_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, fresh_syntax, fresh_diagnostics,
  )
  assert_eq(incremental_diagnostics, fresh_diagnostics)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  assert_eq(incremental_ir, fresh_ir)
  assert_eq(
    @markdown.project_markdown_roles(incremental_syntax),
    @markdown.project_markdown_roles(fresh_syntax),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_to_mdast_json(incremental_ir),
    @markdown.experimental_markdown_ir_to_mdast_json(fresh_ir),
  )
  let incremental_html = @markdown.experimental_markdown_ir_to_commonmark_html(
    incremental_ir,
  )
  assert_eq(
    incremental_html,
    @markdown.experimental_markdown_ir_to_commonmark_html(fresh_ir),
  )
  inspect(incremental_html, content=expected_html)
}

///|
test "incremental entities: construction, destruction, boundaries, and neighbors match fresh" {
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "named reference construction",
      "&copy\n\nTail\n",
      TestEdit::insert("&copy".length(), 1),
      "&copy;\n\nTail\n",
      "<p>©</p>\n<p>Tail</p>\n",
    ),
    (
      "numeric reference destruction",
      "&#35;\n\nTail\n",
      TestEdit::new("&#35".length(), 1, 1),
      "&#35x\n\nTail\n",
      "<p>&amp;#35x</p>\n<p>Tail</p>\n",
    ),
    (
      "numeric reference exceeds seven digit boundary",
      "&#1114111;\n\nTail\n",
      TestEdit::insert("&#1114111".length(), 1),
      "&#11141111;\n\nTail\n",
      "<p>&amp;#11141111;</p>\n<p>Tail</p>\n",
    ),
    (
      "named reference leaves the authoritative table",
      "&copy;\n\nTail\n",
      TestEdit::insert("&copy".length(), 1),
      "&copyx;\n\nTail\n",
      "<p>&amp;copyx;</p>\n<p>Tail</p>\n",
    ),
    (
      "neighboring inline text changes beside a stable reference",
      "left &copy; right\n\nTail\n",
      TestEdit::new("left &copy; ".length(), "right".length(), 5),
      "left &copy; RIGHT\n\nTail\n",
      "<p>left © RIGHT</p>\n<p>Tail</p>\n",
    ),
  ]
  for entity_case in cases {
    let (label, source, edit, updated, expected_html) = entity_case
    assert_entity_reference_incremental_projection_parity(
      @diagnostic.SourceId("markdown-entity-incremental-" + label),
      label,
      source,
      edit,
      updated,
      expected_html,
    )
  }
}
