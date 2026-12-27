// ===== JSON Lexer Tests =====

///|
test "tokenize simple braces" {
  let source_id = @diagnostic.SourceId("json-lexer-simple-braces")
  let tokens = @json.lex(source_id, "{}")
  inspect(@json.print_token_infos(tokens.tokens()), content="{(1), }(1)")
}

///|
test "tokenize simple brackets" {
  let source_id = @diagnostic.SourceId("json-lexer-simple-brackets")
  let tokens = @json.lex(source_id, "[]")
  inspect(@json.print_token_infos(tokens.tokens()), content="[(1), ](1)")
}

///|
test "tokenize colon" {
  let source_id = @diagnostic.SourceId("json-lexer-colon")
  let tokens = @json.lex(source_id, ":")
  inspect(@json.print_token_infos(tokens.tokens()), content=":(1)")
}

///|
test "tokenize comma" {
  let source_id = @diagnostic.SourceId("json-lexer-comma")
  let tokens = @json.lex(source_id, ",")
  inspect(@json.print_token_infos(tokens.tokens()), content=",(1)")
}

///|
test "tokenize simple string" {
  let source_id = @diagnostic.SourceId("json-lexer-simple-string")
  let tokens = @json.lex(source_id, "\"hello\"")
  inspect(@json.print_token_infos(tokens.tokens()), content="<string>(7)")
}

///|
test "tokenize string with escape" {
  let source_id = @diagnostic.SourceId("json-lexer-string-escape")
  let tokens = @json.lex(source_id, "\"hello\\nworld\"")
  inspect(@json.print_token_infos(tokens.tokens()), content="<string>(14)")
}

///|
test "tokenize empty string" {
  let source_id = @diagnostic.SourceId("json-lexer-empty-string")
  let tokens = @json.lex(source_id, "\"\"")
  inspect(@json.print_token_infos(tokens.tokens()), content="<string>(2)")
}

///|
test "tokenize integer" {
  let source_id = @diagnostic.SourceId("json-lexer-integer")
  let tokens = @json.lex(source_id, "42")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(2)")
}

///|
test "tokenize decimal number" {
  let source_id = @diagnostic.SourceId("json-lexer-decimal")
  let tokens = @json.lex(source_id, "3.14")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(4)")
}

///|
test "tokenize scientific notation" {
  let source_id = @diagnostic.SourceId("json-lexer-scientific")
  let tokens = @json.lex(source_id, "1e10")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(4)")
}

///|
test "tokenize negative zero" {
  let source_id = @diagnostic.SourceId("json-lexer-negative-zero")
  let tokens = @json.lex(source_id, "-0")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(2)")
}

///|
test "tokenize negative decimal with exponent" {
  let source_id = @diagnostic.SourceId("json-lexer-negative-decimal-exponent")
  let tokens = @json.lex(source_id, "-2.5E-3")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(7)")
}

///|
test "tokenize true" {
  let source_id = @diagnostic.SourceId("json-lexer-true")
  let tokens = @json.lex(source_id, "true")
  inspect(@json.print_token_infos(tokens.tokens()), content="true(4)")
}

///|
test "tokenize false" {
  let source_id = @diagnostic.SourceId("json-lexer-false")
  let tokens = @json.lex(source_id, "false")
  inspect(@json.print_token_infos(tokens.tokens()), content="false(5)")
}

///|
test "tokenize null" {
  let source_id = @diagnostic.SourceId("json-lexer-null")
  let tokens = @json.lex(source_id, "null")
  inspect(@json.print_token_infos(tokens.tokens()), content="null(4)")
}

///|
test "tokenize whitespace spaces" {
  let source_id = @diagnostic.SourceId("json-lexer-whitespace-spaces")
  let tokens = @json.lex(source_id, "   ")
  inspect(@json.print_token_infos(tokens.tokens()), content=" (3)")
}

///|
test "tokenize whitespace tabs" {
  let source_id = @diagnostic.SourceId("json-lexer-whitespace-tabs")
  let tokens = @json.lex(source_id, "\t\t")
  inspect(@json.print_token_infos(tokens.tokens()), content=" (2)")
}

///|
test "tokenize whitespace mixed" {
  let source_id = @diagnostic.SourceId("json-lexer-whitespace-mixed")
  let tokens = @json.lex(source_id, " \t\n\r ")
  inspect(@json.print_token_infos(tokens.tokens()), content=" (5)")
}

///|
test "tokenize full JSON object" {
  let source_id = @diagnostic.SourceId("json-lexer-full-object")
  let tokens = @json.lex(source_id, "{\"key\": 42, \"arr\": [1, true, null]}")
  let s = @json.print_token_infos(tokens.tokens())
  inspect(s.contains("{"), content="true")
  inspect(s.contains("}"), content="true")
  inspect(s.contains("<string>"), content="true")
  inspect(s.contains("<number>"), content="true")
  inspect(s.contains("["), content="true")
  inspect(s.contains("]"), content="true")
  inspect(s.contains("true"), content="true")
  inspect(s.contains("null"), content="true")
  inspect(s.contains("EOF"), content="false")
}

///|
test "tokenize empty input" {
  let source_id = @diagnostic.SourceId("json-lexer-empty-input")
  let tokens = @json.lex(source_id, "")
  inspect(@json.print_token_infos(tokens.tokens()), content="")
}

///|
test "tokenize number then comma" {
  let source_id = @diagnostic.SourceId("json-lexer-number-comma")
  let tokens = @json.lex(source_id, "1,2")
  inspect(
    @json.print_token_infos(tokens.tokens()),
    content="<number>(1), ,(1), <number>(1)",
  )
}

///|
test "tokenize string with unicode escape" {
  let source_id = @diagnostic.SourceId("json-lexer-unicode-escape")
  let tokens = @json.lex(source_id, "\"\\u0041\"")
  inspect(@json.print_token_infos(tokens.tokens()), content="<string>(8)")
}

///|
test "tokenize invalid string escape preserves following comma" {
  let source_id = @diagnostic.SourceId("json-lexer-invalid-escape")
  let tokens = @json.lex(source_id, "\"a\\q,1")
  inspect(
    @json.print_token_infos(tokens.tokens()),
    content="<error>(4), ,(1), <number>(1)",
  )
  inspect(tokens.diagnostics().length(), content="1")
  let diag = tokens.diagnostics().items()[0]
  inspect(diag.message, content="Invalid escape sequence")
  inspect(diag.labels[0].span.source_id.0, content="json-lexer-invalid-escape")
}

///|
test "tokenize string with non-BMP character" {
  let source_id = @diagnostic.SourceId("json-lexer-string-non-bmp")
  let tokens = @json.lex(source_id, "\"😈\"")
  inspect(@json.print_token_infos(tokens.tokens()), content="<string>(4)")
}

///|
test "tokenize unexpected non-BMP character as one error token" {
  let source_id = @diagnostic.SourceId("json-lexer-unexpected-non-bmp")
  let tokens = @json.lex(source_id, "😈")
  inspect(@json.print_token_infos(tokens.tokens()), content="<error>(2)")
  inspect(tokens.diagnostics().length(), content="1")
  let diag = tokens.diagnostics().items()[0]
  inspect(diag.message, content="Unexpected character: 😈")
  inspect(
    diag.labels[0].span.source_id.0,
    content="json-lexer-unexpected-non-bmp",
  )
}

///|
test "tokenize nested structure" {
  let source_id = @diagnostic.SourceId("json-lexer-nested-structure")
  let tokens = @json.lex(source_id, "{\"a\":{\"b\":1}}")
  let s = @json.print_token_infos(tokens.tokens())
  // Should have two LBrace, two RBrace
  let lbrace_count = tokens
    .tokens()
    .iter()
    .filter(t => t.token == LBrace)
    .count()
  let rbrace_count = tokens
    .tokens()
    .iter()
    .filter(t => t.token == RBrace)
    .count()
  inspect(lbrace_count, content="2")
  inspect(rbrace_count, content="2")
  inspect(s.contains("EOF"), content="false")
}

///|
test "step_lex returns Done on empty input" {
  let result = @json.json_step_lexer(@loom.LexCursor(""))
  let is_done = match result {
    Done => true
    _ => false
  }
  inspect(is_done, content="true")
}

///|
test "step_lex returns Done past end" {
  let result = @json.json_step_lexer(@loom.LexCursor("x", base=1))
  let is_done = match result {
    Done => true
    _ => false
  }
  inspect(is_done, content="true")
}

///|
test "tokenize whitespace between tokens preserved" {
  let source_id = @diagnostic.SourceId("json-lexer-whitespace-between-tokens")
  let tokens = @json.lex(source_id, "[ 1 , 2 ]")
  let has_whitespace = tokens.tokens().iter().any(t => t.token == Whitespace)
  inspect(has_whitespace, content="true")
  // Count whitespace tokens: before 1, after 1, after comma, after 2 = 4
  let ws_count = tokens
    .tokens()
    .iter()
    .filter(t => t.token == Whitespace)
    .count()
  inspect(ws_count, content="4")
}

///|
test "tokenize zero" {
  let source_id = @diagnostic.SourceId("json-lexer-zero")
  let tokens = @json.lex(source_id, "0")
  inspect(@json.print_token_infos(tokens.tokens()), content="<number>(1)")
}

///|
test "token byte_length matches raw text" {
  let source_id = @diagnostic.SourceId("json-lexer-token-length")
  let tokens = @json.lex(source_id, "\"hello\"")
  // StringLit("\"hello\"") should have len=7 (including quotes)
  let str_token = tokens.tokens()[0]
  inspect(str_token.len, content="7")
}
