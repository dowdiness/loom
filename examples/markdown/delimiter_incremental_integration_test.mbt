///|
test "incremental delimiter edit matches fresh projections" {
  let source_id = @diagnostic.SourceId(
    "markdown-delimiter-incremental-opener-change",
  )
  let source = "Before *alpha* after\n\nTail paragraph\n"
  let updated = "Before _alpha* after\n\nTail paragraph\n"
  let edit = TestEdit::new("Before ".length(), 1, 1)
  assert_delimiter_incremental_projection_parity(
    source_id, "markdown emphasis opener changes from asterisk to underscore", source,
    edit, updated, "<p>Before _alpha* after</p>\n<p>Tail paragraph</p>\n",
  )
}

///|
fn assert_delimiter_incremental_projection_parity(
  source_id : @diagnostic.SourceId,
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
  expected_html : String,
) -> Unit raise {
  assert_markdown_incremental_edit_matches_full_parse(
    source_id, label, source, edit, updated,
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
  let incremental_block = parser_block_ast(incremental)
  let fresh_block = parser_block_ast(fresh)
  let incremental_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, incremental_syntax, incremental_diagnostics,
  )
  let fresh_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, fresh_syntax, fresh_diagnostics,
  )
  let incremental_roles = @markdown.project_markdown_roles(incremental_syntax)
  let fresh_roles = @markdown.project_markdown_roles(fresh_syntax)

  inspect(incremental_block, content=@debug.to_string(fresh_block))
  guard incremental_ir == fresh_ir else {
    fail(
      "expected incremental MarkdownIR to match a fresh projection: " + label,
    )
  }
  guard incremental_roles == fresh_roles else {
    fail(
      "expected incremental delimiter roles to match a fresh projection: " +
      label,
    )
  }
  inspect(
    @markdown.experimental_markdown_ir_to_block(incremental_ir),
    content=@debug.to_string(incremental_block),
  )
  let actual_html = @markdown.experimental_markdown_ir_to_commonmark_html(
    incremental_ir,
  )
  guard actual_html == expected_html else {
    fail(
      "unexpected incremental CommonMark HTML: " +
      label +
      "\nexpected: " +
      @debug.to_string(expected_html) +
      "\nactual:   " +
      @debug.to_string(actual_html),
    )
  }

  let role_parser = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  let role_attachment = @markdown.attach_markdown_role_spans(role_parser)
  apply_test_edit(role_parser, edit, updated)
  guard role_attachment.spans() == fresh_roles else {
    role_attachment.dispose()
    fail(
      "expected attached delimiter roles to match a fresh projection: " + label,
    )
  }
  role_attachment.dispose()
}

///|
test "incremental delimiter run-length and flanking edits match fresh projections" {
  let source_id = @diagnostic.SourceId(
    "markdown-delimiter-incremental-flanking-matrix",
  )
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "markdown partial triple opener becomes a strong opener",
      "***foo**\n\nTail\n",
      TestEdit::delete(0, 1),
      "**foo**\n\nTail\n",
      "<p><strong>foo</strong></p>\n<p>Tail</p>\n",
    ),
    (
      "markdown whitespace edit makes an asterisk opener left-flanking",
      "x * b* z\n\nTail\n",
      TestEdit::delete("x *".length(), "x * ".length()),
      "x *b* z\n\nTail\n",
      "<p>x <em>b</em> z</p>\n<p>Tail</p>\n",
    ),
    (
      "markdown punctuation edit makes an underscore opener eligible",
      "a_b_.\n\nTail\n",
      TestEdit::new(0, 1, 1),
      "._b_.\n\nTail\n",
      "<p>.<em>b</em>.</p>\n<p>Tail</p>\n",
    ),
  ]
  for case in cases {
    let (label, source, edit, updated, expected_html) = case
    assert_delimiter_incremental_projection_parity(
      source_id, label, source, edit, updated, expected_html,
    )
  }
}

///|
test "incremental delimiter semantic-boundary edits match fresh projections" {
  let source_id = @diagnostic.SourceId(
    "markdown-delimiter-incremental-boundary-matrix",
  )
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "markdown rule-of-three middle run gains a marker",
      "*a**a*\n\nTail\n",
      TestEdit::insert("*a**".length(), "*".length()),
      "*a***a*\n\nTail\n",
      "<p><em>a</em>*<em>a</em></p>\n<p>Tail</p>\n",
    ),
    (
      "markdown adjacent nested strong closer gains a marker",
      "*foo**bar*baz*\n\nTail\n",
      TestEdit::insert("*foo**bar*".length(), "*".length()),
      "*foo**bar**baz*\n\nTail\n",
      "<p><em>foo<strong>bar</strong>baz</em></p>\n<p>Tail</p>\n",
    ),
    (
      "markdown link label gains a scoped delimiter marker",
      "*[bar](/url)\n\nTail\n",
      TestEdit::insert("*[bar".length(), "*".length()),
      "*[bar*](/url)\n\nTail\n",
      "<p>*<a href=\"/url\">bar*</a></p>\n<p>Tail</p>\n",
    ),
    (
      "markdown code span content becomes an opaque delimiter marker",
      "_a `x`_\n\nTail\n",
      TestEdit::new("_a `".length(), "x".length(), "_".length()),
      "_a `_`_\n\nTail\n",
      "<p><em>a <code>_</code></em></p>\n<p>Tail</p>\n",
    ),
    (
      "markdown CommonMark Unicode punctuation adjacency gains a marker",
      "*£bravo.\n\nTail\n",
      TestEdit::insert("*£".length(), "*".length()),
      "*£*bravo.\n\nTail\n",
      "<p>*£*bravo.</p>\n<p>Tail</p>\n",
    ),
  ]
  for case in cases {
    let (label, source, edit, updated, expected_html) = case
    assert_delimiter_incremental_projection_parity(
      source_id, label, source, edit, updated, expected_html,
    )
  }
}
