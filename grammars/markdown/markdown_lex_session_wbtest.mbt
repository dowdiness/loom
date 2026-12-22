// Chunked Markdown lexer regression tests and 1024-line fence benchmark.

///|
fn session_test_source(line_count : Int32, indent : String) -> String {
  let out = StringBuilder()
  out.write_string("- item\n")
  out.write_string(indent + "```\n")
  for i = 0; i < line_count; i = i + 1 {
    out.write_string(indent + "code_" + i.to_string() + "\n")
  }
  out.write_string(indent + "```\n")
  out.to_string()
}

///|
test "quoted fence ownership bands tokenize owned and unowned lines" {
  let opening = "> 10. > ```\n"
  for
    (prefix, owned) in [
      (">     > ", true),
      (">        > ", true),
      ("> \t  > ", true),
      (">\t  > ", true),
      (">    > ", false),
      (">         > ", false),
      ("> \t> ", false),
      ("> ", false),
    ] {
    let source = opening + prefix + "code\n>     > ```\n"
    let tokens = @lexer.tokenize(source)
    let has_code_text = tokens.iter().any(tok => tok.token is CodeText("code"))
    if has_code_text != owned {
      fail(
        "prefix \{@debug.to_string(prefix)}: expected owned=\{owned}, got has_code_text=\{has_code_text}",
      )
    }
  }
}

///|
test "interleaved reactive parsers stay independent across edits" {
  let source_id_a = @diagnostic.SourceId("markdown-session-a")
  let source_id_b = @diagnostic.SourceId("markdown-session-b")
  let source_a = session_test_source(16, "  ")
  let source_b = session_test_source(16, "    ")
  let parser_a = @reactive.ReactiveParser(
    source_a,
    @cst.language,
    source_id=source_id_a,
  )
  let parser_b = @reactive.ReactiveParser(
    source_b,
    @cst.language,
    source_id=source_id_b,
  )
  let code_a = source_a.find("code_8").unwrap()
  let code_b = source_b.find("code_8").unwrap()
  let inserted = "x_"
  let edited_a = source_a[:code_a].to_owned() +
    inserted +
    source_a[code_a:].to_owned()
  let edited_b = source_b[:code_b].to_owned() +
    inserted +
    source_b[code_b:].to_owned()
  apply_test_edit(
    parser_a,
    TestEdit::insert(code_a, inserted.length()),
    edited_a,
  )
  apply_test_edit(
    parser_b,
    TestEdit::insert(code_b, inserted.length()),
    edited_b,
  )
  let fresh_a = @reactive.ReactiveParser(
    edited_a,
    @cst.language,
    source_id=source_id_a,
  )
  let fresh_b = @reactive.ReactiveParser(
    edited_b,
    @cst.language,
    source_id=source_id_b,
  )
  assert_eq(
    parser_a.syntax_tree().read_or_abort(),
    fresh_a.syntax_tree().read_or_abort(),
  )
  assert_eq(
    parser_b.syntax_tree().read_or_abort(),
    fresh_b.syntax_tree().read_or_abort(),
  )
  apply_test_edit(
    parser_a,
    TestEdit::delete(code_a, code_a + inserted.length()),
    source_a,
  )
  apply_test_edit(
    parser_b,
    TestEdit::delete(code_b, code_b + inserted.length()),
    source_b,
  )
  let restored_fresh_a = @reactive.ReactiveParser(
    source_a,
    @cst.language,
    source_id=source_id_a,
  )
  let restored_fresh_b = @reactive.ReactiveParser(
    source_b,
    @cst.language,
    source_id=source_id_b,
  )
  assert_eq(
    parser_a.syntax_tree().read_or_abort(),
    restored_fresh_a.syntax_tree().read_or_abort(),
  )
  assert_eq(
    parser_b.syntax_tree().read_or_abort(),
    restored_fresh_b.syntax_tree().read_or_abort(),
  )
  assert_eq(parser_block_ast(parser_a), parser_block_ast(restored_fresh_a))
  assert_eq(parser_block_ast(parser_b), parser_block_ast(restored_fresh_b))
}

///|
test "integrated session replay: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let source_id = @diagnostic.SourceId("markdown-session-bench")
  let lexer = @lexer.new()
  b.bench(() => b.keep(lexer.lex(source, source_id~).tokens().length()))
}

///|
test "integrated stateless replay control: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let source_id = @diagnostic.SourceId("markdown-stateless-bench")
  b.bench(() => b.keep(@lexer.new().lex(source, source_id~).tokens().length()))
}

///|
test "incremental: production marker delimiter relex matches detached tokenize" {
  let source_id = @diagnostic.SourceId("markdown-incremental-marker-relex")
  let source = "1. one\n2. two\n"
  let new_source = "1. one\n2) two\n"
  let edit : TestEdit = {
    start: "1. one\n2".length(),
    old_len: ".".length(),
    new_len: ")".length(),
  }
  let _ = assert_test_edit_matches_full_parse(
    source_id, "production marker delimiter relex", source, edit, new_source, @cst.language,
  )
}
