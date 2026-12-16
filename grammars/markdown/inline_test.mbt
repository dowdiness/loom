///|
test "inline: bold" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "**bold**\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Bold(<ReadOnlyArray: [Text("bold")]>)]>)]>,
      #|)
    ),
  )
}

///|
test "inline: italic" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "*italic*\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Italic(<ReadOnlyArray: [Text("italic")]>)]>)]>,
      #|)
    ),
  )
}

///|
test "inline: emphasis honors preceding backslash parity" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\" + "\\" + "*em*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("\\"), Italic(<ReadOnlyArray: [Text("em")]>)]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\" + "\\" + "\\" + "\\" + "*em*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("\\\\"), Italic(<ReadOnlyArray: [Text("em")]>)]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\" + "\\" + "\\" + "*em*\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("\\*em*")]>)]>)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\* literal *unclosed\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("* literal *unclosed")]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\* literal!*unclosed\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("* literal!*unclosed")]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "[x](\\*u) tail*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Link(<ReadOnlyArray: [Text("x")]>, "\\*u"), Text(" tail*")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a **b** c*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Text("*a "), Bold(<ReadOnlyArray: [Text("b")]>), Text(" c*")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "[\\*literal*](/)\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [Text("*literal*")]>, "/")]>)]>,
      #|)
    ),
  )
}

///|
test "inline: escaped emphasis stays literal beside non-BMP text" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*😈*\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*😈*")]>)]>)
    ),
  )
}

///|
test "inline: escaped and unmatched emphasis stays literal" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a b**\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*a b**")]>)]>)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*\\*literal**\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("**literal**")]>)]>)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a \\*b***\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*a *b***")]>)]>)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a \\*b\nc**\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("*a *b"), Text(" "), Text("c**")]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a [oops tail*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("*a "), Text("["), Text("oops tail*")]>)]>,
      #|)
    ),
  )
}

///|
test "inline: literal emphasis markers stay container-local" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\*a [x**](/) b*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Text("*a "), Link(<ReadOnlyArray: [Text("x**")]>, "/"), Text(" b*")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "[\\*\\*😈**](/)\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [Text("**😈**")]>, "/")]>)]>,
      #|)
    ),
  )
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "- \\*a \\*b**\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      UnorderedList(
      #|        <ReadOnlyArray:
      #|          [UnorderedListItem(<ReadOnlyArray: [Text("*a *b**")]>)]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: italic can contain bold" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "*foo **bar** baz*\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [
      #|            Italic(
      #|              <ReadOnlyArray:
      #|                [Text("foo "), Bold(<ReadOnlyArray: [Text("bar")]>), Text(" baz")]>,
      #|            ),
      #|          ]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: ordered marker can remain paragraph text inside multiline emphasis" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "*foo\n2. bar*\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Italic(<ReadOnlyArray: [Text("foo"), Text("2. "), Text("bar")]>)]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: unmatched emphasis stays literal at ordered list boundaries" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "1. *foo\n2. bar*\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      OrderedList(
      #|        <ReadOnlyArray:
      #|          [
      #|            OrderedListItem(
      #|              <ReadOnlyArray: [Text("*foo")]>,
      #|              Some({ start: 1, delimiter: Period }),
      #|            ),
      #|            OrderedListItem(
      #|              <ReadOnlyArray: [Text("bar*")]>,
      #|              Some({ start: 2, delimiter: Period }),
      #|            ),
      #|          ]>,
      #|        Some({ start: 1, delimiter: Period }),
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: inline code" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "`code`\n",
  )
  inspect(
    block,
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [InlineCode("code")]>)]>)
    ),
  )
}

///|
test "inline: link" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "[click](http://example.com)\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Link(<ReadOnlyArray: [Text("click")]>, "http://example.com")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: link destination preserves balanced parentheses" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "[wiki](page_(C).html)\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Link(<ReadOnlyArray: [Text("wiki")]>, "page_(C).html")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: link destination preserves delimiter characters" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "[api](docs/*items*`v1`)\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Link(<ReadOnlyArray: [Text("api")]>, "docs/*items*`v1`")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: bold inside paragraph" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "Hello **world** end\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [Text("Hello "), Bold(<ReadOnlyArray: [Text("world")]>), Text(" end")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: bold in heading" {
  let block = @ir.parse_block_ast(
    @diagnostic.SourceId("markdown-inline-test-document"),
    "# **Bold** title\n",
  )
  inspect(
    block,
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Heading(
      #|        1,
      #|        <ReadOnlyArray:
      #|          [Bold(<ReadOnlyArray: [Text("Bold")]>), Text(" title")]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: equal-length code span preserves unequal interior delimiter run" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "`a``b`\n",
    ),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [InlineCode("a``b")]>)]>)
    ),
  )
}

///|
test "inline: unmatched code-span run preserves following inline syntax" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "``unclosed *em* [link](/)\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [
      #|      Paragraph(
      #|        <ReadOnlyArray:
      #|          [
      #|            Text("``"),
      #|            Text("unclosed "),
      #|            Italic(<ReadOnlyArray: [Text("em")]>),
      #|            Text(" "),
      #|            Link(<ReadOnlyArray: [Text("link")]>, "/"),
      #|          ]>,
      #|      ),
      #|    ]>,
      #|)
    ),
  )
}

///|
test "inline: escaped outer run stays literal before a later code span" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\`literal `code`\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("`literal "), InlineCode("code")]>)]>,
      #|)
    ),
  )
}

///|
test "inline: escaped literal backtick joins text in link display" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "[\\`literal](/)\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [Text("`literal")]>, "/")]>)]>,
      #|)
    ),
  )
}

///|
test "inline: even backslash parity permits a code span" {
  match
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "\\\\``code``\n",
    ) {
    Document([Paragraph([Text(prefix), InlineCode(value)])]) => {
      inspect(prefix, content="\\")
      inspect(value, content="code")
    }
    _ => inspect(false, content="even backslash parity permits a code span")
  }
}

///|
test "inline: backslash before code-span closer remains raw content" {
  match
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "`a\\`\n",
    ) {
    Document([Paragraph([InlineCode(value)])]) => inspect(value, content="a\\")
    _ => inspect(false, content="backslash before closer remains code content")
  }
}

///|
test "inline: emphasis delegates maximal code spans to the container index" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "*`a``b`*\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Italic(<ReadOnlyArray: [InlineCode("a``b")]>)]>)]>,
      #|)
    ),
  )
}

///|
test "inline: link text delegates maximal code spans to the container index" {
  inspect(
    @ir.parse_block_ast(
      @diagnostic.SourceId("markdown-inline-test-document"),
      "[`a``b`](/)\n",
    ),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [InlineCode("a``b")]>, "/")]>)]>,
      #|)
    ),
  )
}
