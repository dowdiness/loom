///|
fn assert_inline_angle_parser_matches_fresh(
  source_id : @diagnostic.SourceId,
  parser : @reactive.ReactiveParser,
  source : String,
  expected_html : String,
) -> Unit raise {
  let fresh = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  assert_eq(parser.source().read_or_abort(), source)
  let syntax = parser.syntax_tree().read_or_abort()
  let fresh_syntax = fresh.syntax_tree().read_or_abort()
  let diagnostics = parser.diagnostics().read_or_abort()
  let fresh_diagnostics = fresh.diagnostics().read_or_abort()
  assert_eq(syntax, fresh_syntax)
  assert_eq(diagnostics, fresh_diagnostics)
  assert_eq(parser_block_ast(parser), parser_block_ast(fresh))
  let ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, syntax, diagnostics,
  )
  let fresh_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, fresh_syntax, fresh_diagnostics,
  )
  assert_eq(ir, fresh_ir)
  assert_eq(
    @markdown.project_markdown_roles(syntax),
    @markdown.project_markdown_roles(fresh_syntax),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_to_mdast_json(ir),
    @markdown.experimental_markdown_ir_to_mdast_json(fresh_ir),
  )
  let html = @markdown.experimental_markdown_ir_to_commonmark_html_with_raw_html_policy(
    ir,
    Passthrough,
  )
  assert_eq(
    html,
    @markdown.experimental_markdown_ir_to_commonmark_html_with_raw_html_policy(
      fresh_ir,
      Passthrough,
    ),
  )
  assert_eq(html, Ok(expected_html))
}

///|
fn assert_inline_angle_incremental_parity(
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
  assert_inline_angle_parser_matches_fresh(
    source_id, incremental, updated, expected_html,
  )
}

///|
test "incremental inline angle candidates match fresh parsing at every boundary" {
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "URI construction",
      "<http://foo.bar.baz\n",
      TestEdit::insert("<http://foo.bar.baz".length(), 1),
      "<http://foo.bar.baz>\n",
      "<p><a href=\"http://foo.bar.baz\">http://foo.bar.baz</a></p>\n",
    ),
    (
      "URI construction before CRLF",
      "<http://foo.bar.baz\r\n",
      TestEdit::insert("<http://foo.bar.baz".length(), 1),
      "<http://foo.bar.baz>\r\n",
      "<p><a href=\"http://foo.bar.baz\">http://foo.bar.baz</a></p>\n",
    ),
    (
      "URI construction before CR",
      "<http://foo.bar.baz\r",
      TestEdit::insert("<http://foo.bar.baz".length(), 1),
      "<http://foo.bar.baz>\r",
      "<p><a href=\"http://foo.bar.baz\">http://foo.bar.baz</a></p>\n",
    ),
    (
      "URI construction at EOF",
      "<http://foo.bar.baz",
      TestEdit::insert("<http://foo.bar.baz".length(), 1),
      "<http://foo.bar.baz>",
      "<p><a href=\"http://foo.bar.baz\">http://foo.bar.baz</a></p>\n",
    ),
    (
      "code to URI precedence",
      "`<https://foo.bar.`baz>`\n",
      TestEdit::delete(0, 1),
      "<https://foo.bar.`baz>`\n",
      "<p><a href=\"https://foo.bar.%60baz\">https://foo.bar.`baz</a>`</p>\n",
    ),
    (
      "URI to code precedence",
      "<https://foo.bar.`baz>`\n",
      TestEdit::insert(0, 1),
      "`<https://foo.bar.`baz>`\n",
      "<p><code>&lt;https://foo.bar.</code>baz&gt;`</p>\n",
    ),
    (
      "code to inline HTML precedence",
      "`<a href=\"`\">`\n",
      TestEdit::delete(0, 1),
      "<a href=\"`\">`\n",
      "<p><a href=\"`\">`</p>\n",
    ),
    (
      "inline HTML to code precedence",
      "<a href=\"`\">`\n",
      TestEdit::insert(0, 1),
      "`<a href=\"`\">`\n",
      "<p><code>&lt;a href=&quot;</code>&quot;&gt;`</p>\n",
    ),
    (
      "crossing autolink construction",
      "[foo<https://example.com/?search=](uri)\n",
      TestEdit::insert("[foo<https://example.com/?search=](uri)".length(), 1),
      "[foo<https://example.com/?search=](uri)>\n",
      "<p>[foo<a href=\"https://example.com/?search=%5D(uri)\">https://example.com/?search=](uri)</a></p>\n",
    ),
    (
      "email destruction",
      "<foo@bar.example.com>\n",
      TestEdit::new("<foo".length(), 1, 0),
      "<foobar.example.com>\n",
      "<p>&lt;foobar.example.com&gt;</p>\n",
    ),
    (
      "delimiter-bearing HTML construction",
      "x <a title='*'y</a>\n",
      TestEdit::insert("x <a title='*'".length(), 1),
      "x <a title='*'>y</a>\n",
      "<p>x <a title='*'>y</a></p>\n",
    ),
    (
      "multiline trailing-space HTML construction",
      "<a href=\"foo  \nbar\"\n",
      TestEdit::insert("<a href=\"foo  \nbar\"".length(), 1),
      "<a href=\"foo  \nbar\">\n",
      "<p><a href=\"foo  \nbar\"></p>\n",
    ),
    (
      "multiline backslash HTML construction",
      "<a href=\"foo\\\nbar\"\n",
      TestEdit::insert("<a href=\"foo\\\nbar\"".length(), 1),
      "<a href=\"foo\\\nbar\">\n",
      "<p><a href=\"foo\\\nbar\"></p>\n",
    ),
  ]
  for angle_case in cases {
    let (label, source, edit, updated, expected_html) = angle_case
    assert_inline_angle_incremental_parity(
      @diagnostic.SourceId("markdown-inline-angle-incremental-" + label),
      label,
      source,
      edit,
      updated,
      expected_html,
    )
  }
}

///|
test "CommonMark example 91 edits and restores match fresh parsing" {
  let source_id = @diagnostic.SourceId(
    "markdown-commonmark-example-91-incremental",
  )
  let fixture = commonmark_html_fixture_case_by_example(91).unwrap()
  let source = fixture.source
  let expected = fixture.expected_html
  let parser = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  assert_inline_angle_parser_matches_fresh(source_id, parser, source, expected)

  guard source.find("\n---\nof dashes") is Some(anchor_start) else {
    fail("expected example 91 underline anchor")
  }
  let underline_start = anchor_start + 1
  let invalid_underline = source[:underline_start].to_owned() +
    "-x-" +
    source[underline_start + 3:].to_owned()
  apply_test_edit(
    parser,
    TestEdit::new(underline_start, 3, 3),
    invalid_underline,
  )
  assert_inline_angle_parser_matches_fresh(
    source_id, parser, invalid_underline, "<h2>`Foo</h2>\n<p>`</p>\n<p><a title=\"a lot\n-x-\nof dashes\"/></p>\n",
  )
  apply_test_edit(parser, TestEdit::new(underline_start, 3, 3), source)
  assert_inline_angle_parser_matches_fresh(source_id, parser, source, expected)

  guard source.find("a lot") is Some(content_start) else {
    fail("expected example 91 multiline content anchor")
  }
  let inserted = "very "
  let edited_content = source[:content_start].to_owned() +
    inserted +
    source[content_start:].to_owned()
  apply_test_edit(
    parser,
    TestEdit::insert(content_start, inserted.length()),
    edited_content,
  )
  assert_inline_angle_parser_matches_fresh(
    source_id, parser, edited_content, "<h2>`Foo</h2>\n<p>`</p>\n<h2>&lt;a title=&quot;very a lot</h2>\n<p>of dashes&quot;/&gt;</p>\n",
  )
  apply_test_edit(
    parser,
    TestEdit::delete(content_start, content_start + inserted.length()),
    source,
  )
  assert_inline_angle_parser_matches_fresh(source_id, parser, source, expected)
}

///|
test "inline angle index invalidation is isolated across parser sessions" {
  let source_id_a = @diagnostic.SourceId("markdown-inline-angle-session-a")
  let source_a = "x <!--open\n"
  let updated_a = "x <!--open-->\n"
  let parser_a = @reactive.ReactiveParser(
    source_id_a, source_a, @markdown.markdown_language,
  )
  let source_id_b = @diagnostic.SourceId("markdown-inline-angle-session-b")
  let source_b = "x <?pi?>\n"
  let updated_b = "x <?pi\n"
  let parser_b = @reactive.ReactiveParser(
    source_id_b, source_b, @markdown.markdown_language,
  )
  apply_test_edit(
    parser_a,
    TestEdit::insert("x <!--open".length(), "-->".length()),
    updated_a,
  )
  apply_test_edit(
    parser_b,
    TestEdit::new("x <?pi".length(), "?>".length(), 0),
    updated_b,
  )
  let fresh_a = @reactive.ReactiveParser(
    source_id_a, updated_a, @markdown.markdown_language,
  )
  let fresh_b = @reactive.ReactiveParser(
    source_id_b, updated_b, @markdown.markdown_language,
  )
  assert_eq(
    parser_a.syntax_tree().read_or_abort(),
    fresh_a.syntax_tree().read_or_abort(),
  )
  assert_eq(
    parser_b.syntax_tree().read_or_abort(),
    fresh_b.syntax_tree().read_or_abort(),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id_a,
      parser_a.syntax_tree().read_or_abort(),
      parser_a.diagnostics().read_or_abort(),
    ),
    @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id_a,
      fresh_a.syntax_tree().read_or_abort(),
      fresh_a.diagnostics().read_or_abort(),
    ),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id_b,
      parser_b.syntax_tree().read_or_abort(),
      parser_b.diagnostics().read_or_abort(),
    ),
    @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id_b,
      fresh_b.syntax_tree().read_or_abort(),
      fresh_b.diagnostics().read_or_abort(),
    ),
  )
}
