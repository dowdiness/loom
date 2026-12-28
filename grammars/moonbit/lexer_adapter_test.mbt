///|
test "official lexer adapter keeps ASI and EOF" {
  let tokens = @moonbit-example.tokenize(
    @diagnostic.SourceId("moonbit-lexer-asi"),
    "let x = 1\nlet y = 2\n",
  )
  let summary = tokens
    .iter()
    .map(fn(info) { info.token.to_string() + ":" + info.len.to_string() })
    .to_array()
  debug_inspect(
    summary,
    content=(
      #|[
      #|  "\"let\"/LetToken:3",
      #|  "Whitespace:1",
      #|  "LIDENT/LidentToken:1",
      #|  "Whitespace:1",
      #|  "\"=\"/EqualToken:1",
      #|  "Whitespace:1",
      #|  "INT/IntToken:1",
      #|  "SEMI/SemiToken:0",
      #|  "NEWLINE/NewlineToken:1",
      #|  "\"let\"/LetToken:3",
      #|  "Whitespace:1",
      #|  "LIDENT/LidentToken:1",
      #|  "Whitespace:1",
      #|  "\"=\"/EqualToken:1",
      #|  "Whitespace:1",
      #|  "INT/IntToken:1",
      #|  "SEMI/SemiToken:0",
      #|  "NEWLINE/NewlineToken:1",
      #|]
    ),
  )
}

///|
test "official lexer diagnostics are preserved" {
  let result = @moonbit-example.lex_moonbit(
    @diagnostic.SourceId("moonbit-lexer-preservation"),
    "let x = `",
  )
  inspect(result.diagnostics().length(), content="1")
}

///|
test "official lexer diagnostics retain supplied source IDs independently of names" {
  let source = "let x = `"
  let source_a = @diagnostic.SourceId("moonbit-lexer-a")
  let source_b = @diagnostic.SourceId("moonbit-lexer-b")
  let result_a = @moonbit-example.lex_moonbit(
    source_a,
    source,
    name="first.mbt",
  )
  let result_b = @moonbit-example.lex_moonbit(
    source_b,
    source,
    name="second.mbt",
  )
  let diagnostic_a = result_a.diagnostics().items()[0]
  let diagnostic_b = result_b.diagnostics().items()[0]
  inspect(diagnostic_a.origin.0, content="lexer")
  inspect(diagnostic_a.code.unwrap().0, content="moonbitlang/lexer")
  guard diagnostic_a.labels[0].style is @diagnostic.LabelStyle::Primary else {
    fail("expected a primary lexer label")
  }
  inspect(diagnostic_a.labels[0].span.source_id.0, content="moonbit-lexer-a")
  inspect(diagnostic_b.labels[0].span.source_id.0, content="moonbit-lexer-b")
}

///|
test "official lexer unicode spaces and BOM are classified as Whitespace" {
  let cases = [
    ("fullwidth-space", "let\u{3000}x = 1"),
    ("nbsp", "let\u{00A0}x = 1"),
    ("leading-bom", "\u{FEFF}let x = 1"),
    ("form-feed-and-vtab", "let\u{000C}\u{000B}x = 1"),
  ]
  for pair in cases {
    let (label, source) = pair
    let source_id = @diagnostic.SourceId("moonbit-unicode-" + label)
    let lexed = @moonbit-example.lex_moonbit(source_id, source)
    assert_eq(lexed.diagnostics().length(), 0)
    assert_true(lexed.tokens().iter().any(info => info.token == Whitespace))
    assert_true(!lexed.tokens().iter().any(info => info.token == Error))
    let (shell, parse_diags) = @moonbit-example.parse_moonbit(source_id, source)
    assert_false(shell.contains_errors)
    assert_eq(parse_diags.length(), 0)
  }
  let invalid = @moonbit-example.lex_moonbit(
    @diagnostic.SourceId("moonbit-invalid-backtick"),
    "let x = `",
  )
  assert_eq(invalid.diagnostics().length(), 1)
  assert_true(invalid.tokens().iter().any(info => info.token == Error))
}

///|
test "a diagnostic covers an illegal non-BMP character completely" {
  let result = @moonbit-example.lex_moonbit(
    @diagnostic.SourceId("moonbit-illegal-non-bmp"),
    "x \u{10000}",
  )
  let ranges = result
    .diagnostics()
    .items()
    .map(d => {
      let range = d.labels[0].span.range
      (range.start.value, range.end.value)
    })
  assert_true(ranges == [(2, 4)])
}
