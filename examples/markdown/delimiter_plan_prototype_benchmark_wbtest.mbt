// Reusable adoption-gate benchmark matrix for Issue #883.
//
// The representative excerpt mixes ordinary README prose with CommonMark
// delimiter boundaries. Synthetic delimiter-heavy rows remain in
// delimiter_performance_wbtest.mbt and are not substituted for this corpus.
// The measured online-resolver candidate was rejected, so this file preserves
// only the production oracle and informational control workloads.

///|
fn delimiter_plan_representative_excerpt() -> String {
  let section =
    #|# Parser integration guide
    #|
    #|The *ordinary emphasis* path and the **strong emphasis** path should stay
    #|predictable when a [link label](/guide) appears in otherwise normal prose.
    #|Use `moon check` before committing, and keep \*escaped markers\* literal.
    #|
    #|Identifiers such as snake_case_value use intraword underscores. An
    #|unmatched *marker remains text, while *a***a* exercises the odd-match rule.
    #|The scoped form *outside [*inside*](/guide) tail* must not cross the label.
    #|
    #|- Parse the source and retain **diagnostics**.
    #|- Compare *syntax* and MarkdownIR after an incremental edit.
    #|- Leave `*opaque*` delimiters inside code spans untouched.
    #|
    #|```moonbit
    #|let value = "*not emphasis inside a fence*"
    #|```
    #|
    #|<span data-mode="example">Inline HTML control</span>
    #|
  section.repeat(16)
}

///|
fn delimiter_plan_plain_control(source : String) -> String {
  let out = StringBuilder()
  for character in source {
    match character {
      '*' | '_' | '`' | '[' | ']' | '(' | ')' | '/' => out.write_char('x')
      _ => out.write_char(character)
    }
  }
  out.to_string()
}

///|
fn delimiter_plan_mixed_control(section_count : Int32) -> String {
  let out = StringBuilder()
  for i in 0..<section_count {
    out.write_string("## Section \{i}\n\n")
    out.write_string(
      "Paragraph with **bold**, *italic*, `code`, and [link](/url).\n\n",
    )
    out.write_string("- first item\n- second item\n\n")
    out.write_string("```moonbit\nfn item() -> Int { 1 }\n```\n\n")
  }
  out.to_string()
}

///|
fn delimiter_plan_fenced_control(block_count : Int32) -> String {
  let out = StringBuilder()
  for i in 0..<block_count {
    out.write_string("```moonbit\n")
    out.write_string("fn item_\{i}() -> Int { \{i} }\n")
    out.write_string("```\n")
  }
  out.to_string()
}

///|
fn delimiter_plan_find(source : String, target : String) -> Int32 {
  for i = 0; i <= source.length() - target.length(); i = i + 1 {
    if source[i:i + target.length()].to_owned() == target {
      return i
    }
  }
  -1
}

///|
fn delimiter_plan_edit_fixture() -> (String, String, TestEdit) {
  let source = delimiter_plan_representative_excerpt()
  let start = delimiter_plan_find(source, "*ordinary emphasis*")
  guard start >= 0 else { abort("delimiter-plan edit target not found") }
  (
    source,
    source[:start].to_owned() + "_" + source[start + 1:].to_owned(),
    TestEdit::new(start, 1, 1),
  )
}

///|
fn delimiter_plan_new_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @reactive.ReactiveParser {
  try! @reactive.ReactiveParser(source_id, source, markdown_language)
}

///|
fn delimiter_plan_parser_ir(
  source_id : @diagnostic.SourceId,
  parser : @reactive.ReactiveParser,
) -> MarkdownIR {
  experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    parser.syntax_tree().read_or_abort(),
    parser.diagnostics().read_or_abort(),
  )
}

///|
fn assert_delimiter_plan_parser_matches_fresh(
  source_id : @diagnostic.SourceId,
  label : String,
  parser : @reactive.ReactiveParser,
  source : String,
) -> Unit raise {
  let fresh = delimiter_plan_new_parser(source_id, source)
  guard parser.source().read_or_abort() == source else {
    fail("unexpected delimiter-plan source: " + label)
  }
  assert_eq(
    parser.syntax_tree().read_or_abort(),
    fresh.syntax_tree().read_or_abort(),
  )
  assert_eq(
    parser.diagnostics().read_or_abort(),
    fresh.diagnostics().read_or_abort(),
  )
  assert_eq(
    delimiter_plan_parser_ir(source_id, parser),
    delimiter_plan_parser_ir(source_id, fresh),
  )
}

///|
fn delimiter_plan_parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  parse_cst(source_id, source) catch {
    _ => abort("delimiter-plan representative parse failed")
  }
}

///|
fn benchmark_delimiter_plan_cst(
  b : @bench.T,
  source_id : @diagnostic.SourceId,
  source : String,
) -> Unit {
  b.bench(() => {
    let (cst, diagnostics) = delimiter_plan_parse_cst(source_id, source)
    b.keep(cst)
    b.keep(diagnostics)
  })
}

///|
fn benchmark_delimiter_plan_cst_ir(
  b : @bench.T,
  source_id : @diagnostic.SourceId,
  source : String,
) -> Unit {
  b.bench(() => {
    let (cst, diagnostics) = delimiter_plan_parse_cst(source_id, source)
    let ir = experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id,
      @seam.SyntaxNode::from_cst(cst),
      diagnostics,
    )
    b.keep(cst)
    b.keep(ir)
  })
}

///|
test "delimiter prototype: representative oracle is deterministic" {
  let source = delimiter_plan_representative_excerpt()
  let source_id = @diagnostic.SourceId("markdown-delimiter-prototype-oracle")
  let (first_cst, first_diagnostics) = delimiter_plan_parse_cst(
    source_id, source,
  )
  let (second_cst, second_diagnostics) = delimiter_plan_parse_cst(
    source_id, source,
  )
  assert_eq(first_cst, second_cst)
  assert_eq(first_diagnostics, second_diagnostics)
  assert_eq(first_diagnostics.length(), 0)
  let first_ir = experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    @seam.SyntaxNode::from_cst(first_cst),
    first_diagnostics,
  )
  let second_ir = experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    @seam.SyntaxNode::from_cst(second_cst),
    second_diagnostics,
  )
  assert_eq(first_ir, second_ir)
}

///|
test "delimiter prototype: incremental edit and restore match fresh parses" {
  let source_id = @diagnostic.SourceId(
    "markdown-delimiter-prototype-incremental",
  )
  let (source, edited, edit) = delimiter_plan_edit_fixture()
  let parser = delimiter_plan_new_parser(source_id, source)
  try! apply_test_edit(parser, edit, edited)
  assert_delimiter_plan_parser_matches_fresh(
    source_id, "after edit", parser, edited,
  )
  try! apply_test_edit(parser, edit, source)
  assert_delimiter_plan_parser_matches_fresh(
    source_id, "after restore", parser, source,
  )
}

///|
test "delimiter prototype: representative CST" (b : @bench.T) {
  benchmark_delimiter_plan_cst(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-representative"),
    delimiter_plan_representative_excerpt(),
  )
}

///|
test "delimiter prototype: representative CST and MarkdownIR" (b : @bench.T) {
  benchmark_delimiter_plan_cst_ir(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-representative-ir"),
    delimiter_plan_representative_excerpt(),
  )
}

///|
test "delimiter prototype: matched plain CST" (b : @bench.T) {
  let source = delimiter_plan_representative_excerpt()
  benchmark_delimiter_plan_cst(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-plain"),
    delimiter_plan_plain_control(source),
  )
}

///|
test "delimiter prototype: mixed Markdown CST" (b : @bench.T) {
  benchmark_delimiter_plan_cst(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-mixed"),
    delimiter_plan_mixed_control(64),
  )
}

///|
test "delimiter prototype: HTML control CST" (b : @bench.T) {
  benchmark_delimiter_plan_cst(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-html"),
    "<div>\nraw <span>payload</span>\n</div>\n\n".repeat(128),
  )
}

///|
test "delimiter prototype: fenced-code control CST" (b : @bench.T) {
  benchmark_delimiter_plan_cst(
    b,
    @diagnostic.SourceId("markdown-delimiter-prototype-fenced"),
    delimiter_plan_fenced_control(128),
  )
}

///|
test "delimiter prototype: representative tokenize only" (b : @bench.T) {
  let source = delimiter_plan_representative_excerpt()
  b.bench(() => {
    let tokens = tokenize(source) catch {
      _ => abort("delimiter-plan representative tokenize failed")
    }
    b.keep(tokens)
  })
}

///|
test "delimiter prototype: representative incremental edit and restore" (
  b : @bench.T,
) {
  let source_id = @diagnostic.SourceId(
    "markdown-delimiter-prototype-incremental",
  )
  let (source, edited, edit) = delimiter_plan_edit_fixture()
  let parser = delimiter_plan_new_parser(source_id, source)
  ignore(parser.syntax_tree().read_or_abort())
  b.bench(() => {
    try! apply_test_edit(parser, edit, edited)
    b.keep(parser.syntax_tree().read_or_abort())
    try! apply_test_edit(parser, edit, source)
    b.keep(parser.syntax_tree().read_or_abort())
  })
}
