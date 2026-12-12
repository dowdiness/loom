// #908 / #973 session-owned Markdown lexer tests.
//
// Compares `MarkdownLexSession` against the stateless `markdown_lex_step`
// reference and pins mode-carried fence indentation and session lifecycle.

///|
fn session_tokenize_for_test(source : String) -> Array[@loom.TokenInfo[Token]] {
  let session = MarkdownLexSession()
  wbtest_tokenize_with_modes(
    fn(src, pos, mode) { session.step(src, pos, mode) },
    source,
  ).0
}

///|
fn baseline_tokenize_for_test(source : String) -> Array[@loom.TokenInfo[Token]] {
  wbtest_tokenize_with_modes(markdown_lex_step, source).0
}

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
fn session_test_line_starts(source : String) -> Array[Int32] {
  let starts : Array[Int32] = [0]
  let mut cursor = 0
  while cursor < source.length() {
    let line_end = find_line_end(source, cursor)
    let next = line_end_including_break(source, line_end)
    if next < source.length() {
      starts.push(next)
    }
    if next <= cursor {
      break
    }
    cursor = next
  }
  starts
}

///|
test "integrated session tokenization matches baseline" {
  for
    source in [
      "# heading\nparagraph\n",
      "- one\n  - two\n  text\n",
      "> quote\n> continuation\n",
      session_test_source(32, "  "),
      "- outer\n  > quote\n  ```\n  code\n  ```\n",
    ] {
    assert_eq(
      session_tokenize_for_test(source),
      baseline_tokenize_for_test(source),
    )
  }
}

///|
test "lexer mode carries fence length, character, opening indent, and quote indents" {
  let (_, plain_mode) = MarkdownLexSession().step("      ~~~~\n", 6, LineStart)
  assert_true(
    plain_mode == CodeBlock(fence_len=4, fence_char='~', opening_indent=6),
  )
  let (_, root_mode) = MarkdownLexSession().step("```\n", 0, LineStart)
  assert_true(
    root_mode == CodeBlock(fence_len=3, fence_char='`', opening_indent=0),
  )
  let quoted_source = "> ```\n> code\n"
  let (_, quoted_mode) = MarkdownLexSession().step(
    quoted_source,
    "> ".length(),
    BlockQuoteLineStart,
  )
  assert_true(
    quoted_mode ==
    QuotedCodeBlock(fence_len=3, fence_char='`', opening_indent=2, quote_indents=[
      0,
    ]),
  )
}

///|
test "quoted fence ownership bands agree between session and stateless stepping" {
  let opening = "> 10. > ```\n"
  let fence_pos = "> 10. > ".length()
  let (_, opening_mode) = MarkdownLexSession().step(
    opening,
    fence_pos,
    BlockQuoteLineStart,
  )
  assert_true(
    opening_mode ==
    QuotedCodeBlock(fence_len=3, fence_char='`', opening_indent=8, quote_indents=[
      0, 4,
    ]),
  )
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
    let session = MarkdownLexSession()
    let (_, session_mode) = session.step(
      source,
      opening.length() - 1,
      opening_mode,
    )
    let (_, cold_mode) = markdown_lex_step(
      source,
      opening.length() - 1,
      opening_mode,
    )
    assert_true(session_mode == cold_mode)
    assert_true(session_mode == (if owned { opening_mode } else { LineStart }))
    if owned {
      let (step, mode) = session.step(source, opening.length(), session_mode)
      let (cold_step, _) = markdown_lex_step(
        source,
        opening.length(),
        cold_mode,
      )
      for path, prefix_step in [step, cold_step] {
        match prefix_step {
          @loom.LexStep::Token(tok, len~) => {
            assert_true(tok is BlockQuoteMarker)
            let next_offset = opening.length() + len
            if next_offset != opening.length() + prefix.length() {
              fail(
                "prefix \{@debug.to_string(prefix)}, path \{path}: \{next_offset}",
              )
            }
          }
          _ => fail("expected the complete owned quote prefix")
        }
      }
      let (body, _) = session.step(
        source,
        opening.length() + prefix.length(),
        mode,
      )
      match body {
        @loom.LexStep::Token(tok, len~) => {
          assert_true(tok is CodeText("code"))
          assert_eq(
            opening.length() + prefix.length() + len,
            opening.length() + prefix.length() + 4,
          )
        }
        _ => fail("expected code after the list-owned quote prefix")
      }
    }
  }
}

///|
fn assert_lex_step_equal_for_test(
  actual : @loom.LexStep[Token],
  actual_mode : MarkdownLexMode,
  expected : @loom.LexStep[Token],
  expected_mode : MarkdownLexMode,
  source : String,
) -> Unit raise {
  assert_true(actual_mode == expected_mode)
  assert_eq(
    next_lex_step_offset(actual, 0, source),
    next_lex_step_offset(expected, 0, source),
  )
  match (actual, expected) {
    (
      @loom.LexStep::Token(actual_tok, len=actual_len),
      @loom.LexStep::Token(expected_tok, len=expected_len),
    ) => {
      assert_eq(actual_tok, expected_tok)
      assert_eq(actual_len, expected_len)
    }
    (
      @loom.LexStep::Invalid(
        offset=actual_at,
        len=actual_width,
        message=actual_message,
      ),
      @loom.LexStep::Invalid(
        offset=expected_at,
        len=expected_width,
        message=expected_message,
      ),
    ) => {
      assert_eq(actual_at, expected_at)
      assert_eq(actual_width, expected_width)
      assert_eq(actual_message, expected_message)
    }
    (
      @loom.LexStep::Incomplete(expected=actual_expected),
      @loom.LexStep::Incomplete(expected=expected_expected),
    ) => assert_eq(actual_expected, expected_expected)
    (@loom.LexStep::Done, @loom.LexStep::Done) => ()
    _ => fail("lex step variants differ")
  }
}

///|
test "integrated sessions remain independent when interleaved" {
  let first = session_test_source(32, "  ")
  let second = session_test_source(32, "    ")
  let first_mode_in = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=2,
  )
  let second_mode_in = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=4,
  )
  let first_session = MarkdownLexSession()
  let second_session = MarkdownLexSession()
  let first_positions = session_test_line_starts(first)
  let second_positions = session_test_line_starts(second)
  for i = 1; i < first_positions.length() - 1; i = i + 1 {
    let first_pos = first_positions[i]
    let second_pos = second_positions[i]
    let (first_step, first_mode) = first_session.step(
      first, first_pos, first_mode_in,
    )
    let (second_step, second_mode) = second_session.step(
      second, second_pos, second_mode_in,
    )
    let (first_expected, first_expected_mode) = markdown_lex_step(
      first, first_pos, first_mode_in,
    )
    let (second_expected, second_expected_mode) = markdown_lex_step(
      second, second_pos, second_mode_in,
    )
    assert_lex_step_equal_for_test(
      first_step, first_mode, first_expected, first_expected_mode, first,
    )
    assert_lex_step_equal_for_test(
      second_step, second_mode, second_expected, second_expected_mode, second,
    )
  }
}

///|
test "integrated session replaces cache on source change" {
  let first = session_test_source(16, "  ")
  let second = session_test_source(16, "    ")
  let first_mode_in = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=2,
  )
  let second_mode_in = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=4,
  )
  let session = MarkdownLexSession()
  let first_pos = session_test_line_starts(first)[8]
  let second_pos = session_test_line_starts(second)[8]
  let (first_step, first_mode) = session.step(first, first_pos, first_mode_in)
  let (second_step, second_mode) = session.step(
    second, second_pos, second_mode_in,
  )
  let (first_expected, first_expected_mode) = markdown_lex_step(
    first, first_pos, first_mode_in,
  )
  let (second_expected, second_expected_mode) = markdown_lex_step(
    second, second_pos, second_mode_in,
  )
  assert_lex_step_equal_for_test(
    first_step, first_mode, first_expected, first_expected_mode, first,
  )
  assert_lex_step_equal_for_test(
    second_step, second_mode, second_expected, second_expected_mode, second,
  )
}

///|
test "parser sessions keep fenced relex state independent" {
  let source_a = session_test_source(48, "  ")
  let source_b = session_test_source(48, "    ")
  let inserted = "edited_"
  guard source_a.find("code_24") is Some(code_a) else {
    fail("expected source A edit anchor")
  }
  guard source_b.find("code_24") is Some(code_b) else {
    fail("expected source B edit anchor")
  }
  let updated_a = source_a[:code_a].to_owned() +
    inserted +
    source_a[code_a:].to_owned()
  let updated_b = source_b[:code_b].to_owned() +
    inserted +
    source_b[code_b:].to_owned()
  let edit_a = TestEdit::insert(code_a, inserted.length())
  let edit_b = TestEdit::insert(code_b, inserted.length())
  let source_id_a = @diagnostic.SourceId("markdown-session-parser-a")
  let source_id_b = @diagnostic.SourceId("markdown-session-parser-b")
  let parser_a = @reactive.ReactiveParser(
    source_id_a, source_a, markdown_language,
  )
  let parser_b = @reactive.ReactiveParser(
    source_id_b, source_b, markdown_language,
  )
  apply_test_edit(parser_a, edit_a, updated_a)
  apply_test_edit(parser_b, edit_b, updated_b)
  let fresh_a = @reactive.ReactiveParser(
    source_id_a, updated_a, markdown_language,
  )
  let fresh_b = @reactive.ReactiveParser(
    source_id_b, updated_b, markdown_language,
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
    parser_a.diagnostics().read_or_abort(),
    fresh_a.diagnostics().read_or_abort(),
  )
  assert_eq(
    parser_b.diagnostics().read_or_abort(),
    fresh_b.diagnostics().read_or_abort(),
  )
  assert_eq(parser_block_ast(parser_a), parser_block_ast(fresh_a))
  assert_eq(parser_block_ast(parser_b), parser_block_ast(fresh_b))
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
    source_id_a, source_a, markdown_language,
  )
  let restored_fresh_b = @reactive.ReactiveParser(
    source_id_b, source_b, markdown_language,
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
fn session_replay_workload(source : String, positions : Array[Int32]) -> Int32 {
  let session = MarkdownLexSession()
  let mode = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=2,
  )
  let mut checksum = 0
  for i = 1; i < positions.length() - 1; i = i + 1 {
    let (step, _) = session.step(source, positions[i], mode)
    checksum += next_lex_step_offset(step, positions[i], source)
  }
  checksum
}

///|
fn stateless_replay_workload(
  source : String,
  positions : Array[Int32],
) -> Int32 {
  let mode = MarkdownLexMode::CodeBlock(
    fence_len=3,
    fence_char='`',
    opening_indent=2,
  )
  let mut checksum = 0
  for i = 1; i < positions.length() - 1; i = i + 1 {
    let (step, _) = markdown_lex_step(source, positions[i], mode)
    checksum += next_lex_step_offset(step, positions[i], source)
  }
  checksum
}

///|
test "integrated session replay: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let positions = session_test_line_starts(source)
  b.bench(() => b.keep(session_replay_workload(source, positions)))
}

///|
test "integrated stateless replay control: 1024 lines" (b : @bench.T) {
  let source = session_test_source(1024, "  ")
  let positions = session_test_line_starts(source)
  b.bench(() => b.keep(stateless_replay_workload(source, positions)))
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
    source_id, "production marker delimiter relex", source, edit, new_source, markdown_language,
  )
}
