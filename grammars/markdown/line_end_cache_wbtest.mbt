// Regression coverage for deep nested block-quote prefix tokenization.

///|
fn line_end_cache_nested_quote_doc(depth : Int32, line_count : Int32) -> String {
  let out = StringBuilder()
  for line = 0; line < line_count; line = line + 1 {
    for prefix = 0; prefix < depth; prefix = prefix + 1 {
      out.write_string("> ")
    }
    out.write_string("payload \{line}\n")
  }
  out.to_string()
}

///|
test "line-end cache preserves deep-prefix tokenization" {
  for depth in [1, 8, 32, 128] {
    let source = line_end_cache_nested_quote_doc(depth, 100)
    let tokens = @lexer.tokenize(source)
    let quote_count = tokens
      .iter()
      .filter(tok => tok.token is BlockQuoteMarker)
      .count()
    assert_eq(quote_count, depth * 100)
  }
}

///|
test "line-end cache preserves quote forms and line terminators" {
  for
    source in [
      "> payload\n", ">payload\r\n", "  > payload\r", "\t> payload\n", "> > payload",
      ">\n", "> \r\n", "> first\n>second\r\n  > third\r> > fourth",
    ] {
    let tokens = @lexer.tokenize(source)
    assert_true(tokens.iter().any(tok => tok.token is BlockQuoteMarker))
  }
}

///|
test "line-end cache resets before earlier incremental relex" {
  let source_id = @diagnostic.SourceId("markdown-line-end-cache-relex")
  let source = line_end_cache_nested_quote_doc(128, 100)
  let parser = @loom.Parser(source_id, source, markdown_language)
  let initial = parser.snapshot()
  let edited = "!" + source[1:].to_owned()
  let edit = TestEdit::replace(0, 1, 1)
  let after = apply_imperative_test_edit(parser, edit, edited)
  let edited_full = markdown_language.parse_once(source_id, edited)
  assert_eq(after.syntax.cst_node(), edited_full.syntax.cst_node())
  let restored = apply_imperative_test_edit(parser, edit, source)
  assert_eq(restored.syntax.cst_node(), initial.syntax.cst_node())
}
