///|
fn assert_html_block_incremental_projection_parity(
  source_id : @diagnostic.SourceId,
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
  expected_html : String,
) -> Int32 raise {
  // Check CST and diagnostics before making any claim about reuse.
  let reuse_count = markdown_incremental_edit_reuse_count(
    source_id, label, source, edit, updated,
  )
  let incremental = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  apply_test_edit(incremental, edit, updated)
  let fresh = @reactive.ReactiveParser(source_id, updated, @markdown.markdown_language)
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
  assert_eq(incremental_ir, fresh_ir)
  let incremental_html = match
    @markdown.experimental_markdown_ir_to_commonmark_html_with_raw_html_policy(
      incremental_ir,
      Passthrough,
    ) {
    Ok(html) => html
    Err(_) => abort("Passthrough raw HTML policy cannot reject valid HTML")
  }
  let fresh_html = match
    @markdown.experimental_markdown_ir_to_commonmark_html_with_raw_html_policy(
      fresh_ir,
      Passthrough,
    ) {
    Ok(html) => html
    Err(_) => abort("Passthrough raw HTML policy cannot reject valid HTML")
  }
  assert_eq(incremental_html, fresh_html)
  inspect(fresh_html, content=expected_html)
  reuse_count
}

///|
fn assert_html_closing_character_edit_falls_back(
  source_id : @diagnostic.SourceId,
  label : String,
  prefix : String,
  original : String,
  replacement : String,
  suffix : String,
) -> Unit raise {
  let source = prefix + original + suffix
  let updated = prefix + replacement + suffix
  let reuse_count = assert_html_block_incremental_projection_parity(
    source_id,
    label,
    source,
    TestEdit::new(prefix.length(), original.length(), replacement.length()),
    updated,
    updated,
  )
  // A damaged terminator can extend the HTML block beyond the old splice range.
  inspect(reuse_count != 1, content="true")
}

///|
test "incremental HTML type-1 terminator edits fall back after projection parity" {
  let source_id = @diagnostic.SourceId("markdown-html-incremental-type-1-terminators")
  let cases : Array[(String, String, String, String, String)] = [
    (
      "markdown pre closing angle edit falls back", "<pre>\nbody\n</pre", ">", "x",
      "\n\nTail\n",
    ),
    (
      "markdown script closing angle edit falls back", "<script>\nbody\n</script",
      ">", "x", "\n\nTail\n",
    ),
    (
      "markdown mixed-case style closing angle edit falls back", "<STYLE>\nbody\n</StYlE",
      ">", "x", "\n\nTail\n",
    ),
    (
      "markdown textarea closing angle edit falls back", "<textarea>\nbody\n</textarea",
      ">", "x", "\n\nTail\n",
    ),
    (
      "markdown script closing tag-name edit falls back", "<script>\nbody\n</scrip",
      "t", "x", ">\n\nTail\n",
    ),
  ]
  for case in cases {
    let (label, prefix, original, replacement, suffix) = case
    assert_html_closing_character_edit_falls_back(
      source_id, label, prefix, original, replacement, suffix,
    )
  }
}

///|
test "incremental HTML type-2 terminator edits fall back after projection parity" {
  let source_id = @diagnostic.SourceId("markdown-html-incremental-type-2-terminators")
  let cases : Array[(String, String, String, String, String)] = [
    (
      "markdown comment terminator edit falls back", "<!--\nbody\n--", ">", "x",
      "\n\nTail\n",
    ),
    (
      "markdown processing-instruction terminator edit falls back", "<?pi\nbody\n?",
      ">", "x", "\n\nTail\n",
    ),
    (
      "markdown CDATA terminator edit falls back", "<![CDATA[\nbody\n]]", ">", "x",
      "\n\nTail\n",
    ),
    (
      "markdown declaration terminator edit falls back", "<!DOCTYPE html", ">", "x",
      "\n\nTail\n",
    ),
  ]
  for case in cases {
    let (label, prefix, original, replacement, suffix) = case
    assert_html_closing_character_edit_falls_back(
      source_id, label, prefix, original, replacement, suffix,
    )
  }
}

///|
test "incremental HTML body edits retain safe block reuse after projection parity" {
  let source_id = @diagnostic.SourceId("markdown-html-incremental-body-edits")
  let cases : Array[(String, String, String, String, String, String)] = [
    (
      "markdown pre body edit retains safe block reuse", "<pre>\n", "body", "BODY",
      "\n</pre>\n\nTail\n", "<pre>\nBODY\n</pre>\n<p>Tail</p>\n",
    ),
    (
      "markdown comment body edit retains safe block reuse", "<!--\n", "body", "BODY",
      "\n-->\n\nTail\n", "<!--\nBODY\n-->\n<p>Tail</p>\n",
    ),
  ]
  for case in cases {
    let (label, prefix, original, replacement, suffix, expected_html) = case
    let source = prefix + original + suffix
    let updated = prefix + replacement + suffix
    let reuse_count = assert_html_block_incremental_projection_parity(
      source_id,
      label,
      source,
      TestEdit::new(prefix.length(), original.length(), replacement.length()),
      updated,
      expected_html,
    )
    inspect(reuse_count, content="1")
  }
}

///|
test "incremental HTML type-7 boundary edits match fresh parse" {
  let source_id = @diagnostic.SourceId("markdown-html-incremental-type-7-boundaries")
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "create type 7 continuation inside paragraph",
      "Foo\n href=\"bar\">\nbaz\n",
      TestEdit::insert("Foo\n".length(), 2),
      "Foo\n<a href=\"bar\">\nbaz\n",
      "<p>Foo\n<a href=\"bar\">\nbaz</p>\n",
    ),
    (
      "type 7 becomes interrupting type 6",
      "Foo\n<x>\nbaz\n",
      TestEdit::new("Foo\n<".length(), 1, 3),
      "Foo\n<div>\nbaz\n",
      "<p>Foo</p>\n<div>\nbaz\n",
    ),
    (
      "blank line splits standalone type 7 block",
      "<x>\nbody\nTail\n",
      TestEdit::insert("<x>\nbody\n".length(), 1),
      "<x>\nbody\n\nTail\n",
      "<x>\nbody\n<p>Tail</p>\n",
    ),
  ]
  for case in cases {
    let (label, source, edit, updated, expected_html) = case
    ignore(
      assert_html_block_incremental_projection_parity(
        source_id, label, source, edit, updated, expected_html,
      ),
    )
  }
}

///|
test "incremental HTML type-1 cross-tag termination matches fresh parse" {
  let prefix = "<pre>\nbody\n</"
  ignore(
    assert_html_block_incremental_projection_parity(
      @diagnostic.SourceId("markdown-html-incremental-type-1-cross-tag"),
      "replace matching terminator with another type 1 terminator",
      prefix + "pre>\n*tail*\n",
      TestEdit::new(prefix.length(), 3, 6),
      prefix + "script>\n*tail*\n",
      "<pre>\nbody\n</script>\n<p><em>tail</em></p>\n",
    ),
  )
}

///|
test "incremental HTML container boundary edits match fresh parse" {
  let source_id = @diagnostic.SourceId("markdown-html-incremental-containers")
  let cases : Array[(String, String, String, String, String, String)] = [
    (
      "blockquote text becomes a type 6 HTML block", "> ", "text", "<div>", "\n> foo\n\nbar\n",
      "<blockquote>\n<div>\nfoo\n</blockquote>\n<p>bar</p>\n",
    ),
    (
      "blockquote HTML block becomes paragraph text", "> ", "<div>", "text", "\n> foo\n\nbar\n",
      "<blockquote>\n<p>text\nfoo</p>\n</blockquote>\n<p>bar</p>\n",
    ),
    (
      "list item text becomes a type 6 HTML block", "- ", "text", "<div>", "\n- foo\n",
      "<ul>\n<li>\n<div>\n</li>\n<li>foo</li>\n</ul>\n",
    ),
    (
      "adding a list marker bounds a root HTML block", "", "", "- ", "<div>\n- foo\n",
      "<ul>\n<li>\n<div>\n</li>\n<li>foo</li>\n</ul>\n",
    ),
    (
      "removing a blockquote marker widens the HTML block", "", "> ", "", "<div>\n> foo\n\nbar\n",
      "<div>\n> foo\n<p>bar</p>\n",
    ),
    (
      "quoted HTML body edit preserves container semantics", "> <div>\n> ", "foo",
      "FOO", "\n\nbar\n", "<blockquote>\n<div>\nFOO\n</blockquote>\n<p>bar</p>\n",
    ),
  ]
  for case in cases {
    let (label, prefix, original, replacement, suffix, expected_html) = case
    let source = prefix + original + suffix
    let updated = prefix + replacement + suffix
    ignore(
      assert_html_block_incremental_projection_parity(
        source_id,
        label,
        source,
        TestEdit::new(
          prefix.length(),
          original.length(),
          replacement.length(),
        ),
        updated,
        expected_html,
      ),
    )
  }
}
