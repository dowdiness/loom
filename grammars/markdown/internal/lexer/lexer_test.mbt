///|
test "lexer: heading" {
  let tokens = @lexer.tokenize("# Hello\n")
  inspect(@debug.to_string(tokens[0].token), content="HeadingMarker(1)")
  inspect(@debug.to_string(tokens[1].token), content="Text(\"Hello\")")
  inspect(@debug.to_string(tokens[2].token), content="Newline")
  inspect(@debug.to_string(tokens[3].token), content="EOF")
}

///|
test "lexer: h2 heading" {
  let tokens = @lexer.tokenize("## World\n")
  inspect(@debug.to_string(tokens[0].token), content="HeadingMarker(2)")
  inspect(@debug.to_string(tokens[1].token), content="Text(\"World\")")
}

///|
test "lexer: paragraph text preserves spaces" {
  let tokens = @lexer.tokenize("hello world\n")
  inspect(@debug.to_string(tokens[0].token), content="Text(\"hello world\")")
  inspect(@debug.to_string(tokens[1].token), content="Newline")
}

///|
test "lexer: paragraph text keeps non-BMP character in one token" {
  let tokens = @lexer.tokenize("hello 😈 world\n")
  inspect(
    @debug.to_string(tokens[0].token),
    content="Text(\"hello 😈 world\")",
  )
  inspect(tokens[0].len, content="14")
}

///|
test "lexer: CRLF paragraph newline" {
  let tokens = @lexer.tokenize("hello\r\n")
  inspect(@debug.to_string(tokens[0].token), content="Text(\"hello\")")
  inspect(@debug.to_string(tokens[1].token), content="Newline")
  inspect(tokens[1].len, content="2")
}

///|
test "lexer: whitespace-only CRLF line is blank" {
  let tokens = @lexer.tokenize(" \t\r\nnext")
  inspect(@debug.to_string(tokens[0].token), content="BlankLine")
  inspect(tokens[0].len, content="4")
  inspect(@debug.to_string(tokens[1].token), content="Text(\"next\")")
}

///|
test "lexer: code fence with info" {
  let tokens = @lexer.tokenize("```python\ncode here\n```\n")
  inspect(
    @debug.to_string(tokens[0].token),
    content="CodeFenceOpen(3, \"python\")",
  )
  inspect(@debug.to_string(tokens[1].token), content="Newline")
  inspect(@debug.to_string(tokens[2].token), content="CodeText(\"code here\")")
  inspect(@debug.to_string(tokens[3].token), content="Newline")
  inspect(@debug.to_string(tokens[4].token), content="CodeFenceClose")
  // CodeFenceClose now consumes trailing newline, so EOF is next
  inspect(@debug.to_string(tokens[5].token), content="EOF")
}

///|
test "lexer: code fence info and text keep non-BMP characters" {
  let tokens = @lexer.tokenize("```😈\ncode 😈\n```\n")
  inspect(
    @debug.to_string(tokens[0].token),
    content="CodeFenceOpen(3, \"😈\")",
  )
  inspect(tokens[0].len, content="5")
  inspect(@debug.to_string(tokens[2].token), content="CodeText(\"code 😈\")")
  inspect(tokens[2].len, content="7")
}

///|
test "lexer: inline markers" {
  let tokens = @lexer.tokenize("**bold** and *italic*\n")
  inspect(@debug.to_string(tokens[0].token), content="Star")
  inspect(@debug.to_string(tokens[1].token), content="Star")
  inspect(@debug.to_string(tokens[2].token), content="Text(\"bold\")")
  inspect(@debug.to_string(tokens[3].token), content="Star")
  inspect(@debug.to_string(tokens[4].token), content="Star")
  inspect(@debug.to_string(tokens[5].token), content="Text(\" and \")")
  inspect(@debug.to_string(tokens[6].token), content="Star")
  inspect(@debug.to_string(tokens[7].token), content="Text(\"italic\")")
  inspect(@debug.to_string(tokens[8].token), content="Star")
}

///|
test "lexer: underscore markers are one-character public facts" {
  let tokens = @lexer.tokenize("__bold__ and _italic_\n")
  inspect(
    tokens.map(token => @debug.to_string(token.token)).join("|"),
    content="Underscore|Underscore|Text(\"bold\")|Underscore|Underscore|Text(\" and \")|Underscore|Text(\"italic\")|Underscore|Newline|EOF",
  )
}

///|
test "lexer: list marker consumes trailing space" {
  let tokens = @lexer.tokenize("- item\n")
  inspect(@debug.to_string(tokens[0].token), content="ListMarker")
  inspect(@debug.to_string(tokens[1].token), content="Text(\"item\")")
}

///|
test "lexer: ordered list marker consumes full marker text" {
  let tokens = @lexer.tokenize("01. item\n")
  inspect(
    @debug.to_string(tokens[0].token),
    content="OrderedListMarker({ start: 1, delimiter: Period })",
  )
  inspect(@debug.to_string(tokens[1].token), content="Text(\"item\")")
}

///|
test "lexer: blank line" {
  let tokens = @lexer.tokenize("\n\n")
  // First \n from empty line -> BlankLine, second \n -> BlankLine
  inspect(@debug.to_string(tokens[0].token), content="BlankLine")
}

///|
test "lexer: code fence backtick count matching" {
  let tokens = @lexer.tokenize("````\n```\n````\n")
  inspect(@debug.to_string(tokens[0].token), content="CodeFenceOpen(4, \"\")")
  inspect(@debug.to_string(tokens[2].token), content="CodeText(\"```\")")
  inspect(@debug.to_string(tokens[4].token), content="CodeFenceClose")
}

///|
test "lexer: link brackets" {
  let tokens = @lexer.tokenize("[text](url)\n")
  inspect(@debug.to_string(tokens[0].token), content="LeftBracket")
  inspect(@debug.to_string(tokens[1].token), content="Text(\"text\")")
  inspect(@debug.to_string(tokens[2].token), content="RightBracket")
  inspect(@debug.to_string(tokens[3].token), content="LeftParen")
  inspect(@debug.to_string(tokens[4].token), content="Text(\"url\")")
  inspect(@debug.to_string(tokens[5].token), content="RightParen")
}

///|
test "lexer: typed angle candidates expose source facts without splitting ordinary text" {
  let uri = @lexer.tokenize("<https://foo.bar.`baz>`\n")
  inspect(
    uri.map(token => @debug.to_string(token.token)).join("|"),
    content="Text(\"<\")|Text(\"https://foo.bar.\")|Backtick|Text(\"baz\")|Text(\">\")|Backtick|Newline|EOF",
  )
  let email = @lexer.tokenize("<foo@bar.example>\n")
  inspect(
    email.map(token => @debug.to_string(token.token)).join("|"),
    content="Text(\"<\")|Text(\"foo@bar.example\")|Text(\">\")|Newline|EOF",
  )
  let inline_html = @lexer.tokenize("<i>text</i>\n")
  inspect(
    inline_html.map(token => @debug.to_string(token.token)).join("|"),
    content="Text(\"<\")|Text(\"i\")|Text(\">\")|Text(\"text\")|Text(\"<\")|Text(\"/i\")|Text(\">\")|Newline|EOF",
  )
  let backtick_html = @lexer.tokenize("<a href=\"`\">`\n")
  inspect(
    backtick_html.map(token => @debug.to_string(token.token)).join("|"),
    content="Text(\"<\")|Text(\"a href=\\\"\")|Backtick|Text(\"\\\"\")|Text(\">\")|Backtick|Newline|EOF",
  )
  let escaped_html = @lexer.tokenize("\\<i>\n")
  inspect(
    escaped_html.map(token => @debug.to_string(token.token)).join("|"),
    content="Text(\"\\\\<i\")|Text(\">\")|Newline|EOF",
  )
}

///|
test "lexer: baseline indentation exposes normal line-start tokens" {
  let tokens = @lexer.tokenize("    `code`\n  # heading\n")
  inspect(@debug.to_string(tokens[0].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(tokens[1].token), content="Backtick")
  inspect(@debug.to_string(tokens[2].token), content="Text(\"code\")")
  inspect(@debug.to_string(tokens[3].token), content="Backtick")
  inspect(@debug.to_string(tokens[4].token), content="Newline")
  inspect(@debug.to_string(tokens[5].token), content="Indentation(\"  \")")
  inspect(@debug.to_string(tokens[6].token), content="HeadingMarker(1)")
  inspect(@debug.to_string(tokens[7].token), content="Text(\"heading\")")
}

///|
test "lexer: baseline indentation preserves marker candidates" {
  let heading = @lexer.tokenize("  # heading\n")
  inspect(@debug.to_string(heading[0].token), content="Indentation(\"  \")")
  inspect(@debug.to_string(heading[1].token), content="HeadingMarker(1)")

  let quote = @lexer.tokenize("    > quote\n")
  inspect(@debug.to_string(quote[0].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(quote[1].token), content="BlockQuoteMarker")

  let list = @lexer.tokenize("    - item\n")
  inspect(@debug.to_string(list[0].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(list[1].token), content="ListMarker")

  let fence = @lexer.tokenize("    ```\n")
  inspect(@debug.to_string(fence[0].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(fence[1].token), content="CodeFenceOpen(3, \"\")")
}

///|
test "lexer: list-relative indentation exposes inline candidates" {
  let tokens = @lexer.tokenize("- item\n    `code`\n")
  inspect(@debug.to_string(tokens[3].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(tokens[4].token), content="Backtick")
  inspect(@debug.to_string(tokens[5].token), content="Text(\"code\")")
  inspect(@debug.to_string(tokens[6].token), content="Backtick")
}

///|
test "lexer: list-relative indentation preserves marker candidates" {
  let heading = @lexer.tokenize("- item\n    # heading\n")
  inspect(@debug.to_string(heading[3].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(heading[4].token), content="HeadingMarker(1)")

  let quote = @lexer.tokenize("- item\n    > quote\n")
  inspect(@debug.to_string(quote[3].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(quote[4].token), content="BlockQuoteMarker")

  let list = @lexer.tokenize("- item\n    - nested\n")
  inspect(@debug.to_string(list[3].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(list[4].token), content="ListMarker")

  let fence = @lexer.tokenize("- item\n    ```\n")
  inspect(@debug.to_string(fence[3].token), content="Indentation(\"    \")")
  inspect(@debug.to_string(fence[4].token), content="CodeFenceOpen(3, \"\")")
}

///|
test "lexer: list-content indentation preserves quote candidate" {
  let tokens = @lexer.tokenize("- item\n  > quote\n")
  inspect(@debug.to_string(tokens[3].token), content="Indentation(\"  \")")
  inspect(@debug.to_string(tokens[4].token), content="BlockQuoteMarker")
}

///|
test "lexer: indented thematic break preserves indentation token" {
  let tokens = @lexer.tokenize("  ---\n")
  inspect(@debug.to_string(tokens[0].token), content="Indentation(\"  \")")
  inspect(@debug.to_string(tokens[1].token), content="ThematicBreak")
}

///|
test "lexer: type 7 HTML opens a block after a list marker" {
  let tokens = @lexer.tokenize("- <b>\n")
  inspect(@debug.to_string(tokens[1].token), content="HtmlBlockOpen(\"<b>\")")
}

///|
test "lexer: three-space-prefixed closing fence closes code block" {
  let tokens = @lexer.tokenize("   ```\ncode\n   ```\n")
  inspect(@debug.to_string(tokens[5].token), content="CodeFenceClose")
}

///|
test "lexer: deeply nested list fence closes beyond column four" {
  let tokens = @lexer.tokenize(
    "- a\n  - b\n      ~~~~\n      code\n      ~~~~\n",
  )
  inspect(
    tokens.map(token => @debug.to_string(token.token)).join("|"),
    content="ListMarker|Text(\"a\")|Newline|Indentation(\"  \")|ListMarker|Text(\"b\")|Newline|Indentation(\"      \")|CodeFenceOpen(4, \"\")|Newline|CodeText(\"      code\")|Newline|CodeFenceClose|EOF",
  )
}

///|
test "lexer: inline backtick runs are maximal and escaped runs remain visible" {
  let runs = @lexer.tokenize("``code```\n")
  inspect(@debug.to_string(runs[0].token), content="Backtick")
  inspect(runs[0].len, content="2")
  inspect(@debug.to_string(runs[1].token), content="Text(\"code\")")
  inspect(@debug.to_string(runs[2].token), content="Backtick")
  inspect(runs[2].len, content="3")

  let escaped = @lexer.tokenize("\\`literal\n")
  inspect(escaped[0].len, content="1")
  inspect(@debug.to_string(escaped[1].token), content="EscapedDelimiter('`')")
}

///|
test "lexer: an escaped backtick is a token apart from the rest of its run (#1149)" {
  let lengths = (source : String) => {
    @lexer.tokenize(source).map(token => token.len).filter(len => len > 0)
  }
  debug_inspect(lengths("\\```a"), content="[1, 1, 2, 1]")
  debug_inspect(lengths("\\`"), content="[1, 1]")
  // The first backslash escapes the second one, not the backtick.
  debug_inspect(lengths("\\\\```a"), content="[2, 3, 1]")
  debug_inspect(lengths("\\\\\\```a"), content="[3, 1, 2, 1]")
}

///|
test "lexer: only a delimiter behind an odd number of backslashes is escaped" {
  let delimiters = (source : String) => {
    @lexer.tokenize(source)
    .map(token => token.token)
    .filter(token => token is (EscapedDelimiter(_) | Backtick))
  }
  debug_inspect(delimiters("\\>a"), content="[EscapedDelimiter('>')]")
  debug_inspect(delimiters("\\\\>a"), content="[]")
  debug_inspect(
    delimiters("\\``a"),
    content="[EscapedDelimiter('`'), Backtick]",
  )
  debug_inspect(delimiters("\\\\``a"), content="[Backtick]")
}

///|
test "lines of a quoted fence have one token per quote marker" {
  let tokens = @lexer.tokenize("> - > ```\n>   > a\n")
  let kinds = tokens.map(info => @debug.to_string(info.token))
  assert_eq(kinds.filter(kind => kind == "BlockQuoteMarker").length(), 4)
}
