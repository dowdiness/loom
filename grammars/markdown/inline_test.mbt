///|
test "inline: bold" {
  let block = @markdown.parse(
    "**bold**\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "*italic*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
    @markdown.parse(
      "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("\\"), Italic(<ReadOnlyArray: [Text("em")]>)]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "\\" + "\\" + "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("\\\\"), Italic(<ReadOnlyArray: [Text("em")]>)]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "\\" + "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("\\*em*")]>)]>)
    ),
  )
  inspect(
    @markdown.parse(
      "\\* literal *unclosed\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("* literal *unclosed")]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "\\* literal!*unclosed\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("* literal!*unclosed")]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "[x](\\*u) tail*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "\\*a **b** c*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "[\\*literal*](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "\\*😈*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*😈*")]>)]>)
    ),
  )
}

///|
test "inline: escaped and unmatched emphasis stays literal" {
  inspect(
    @markdown.parse(
      "\\*a b**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*a b**")]>)]>)
    ),
  )
  inspect(
    @markdown.parse(
      "\\*\\*literal**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("**literal**")]>)]>)
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a \\*b***\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [Text("*a *b***")]>)]>)
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a \\*b\nc**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Text("*a *b"), Text(" "), Text("c**")]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a [oops tail*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "\\*a [x**](/) b*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "[\\*\\*😈**](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [Text("**😈**")]>, "/")]>)]>,
      #|)
    ),
  )
  inspect(
    @markdown.parse(
      "- \\*a \\*b**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
  let block = @markdown.parse(
    "*foo **bar** baz*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "*foo\n2. bar*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "1. *foo\n2. bar*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "`code`\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
  inspect(
    block,
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [InlineCode("code")]>)]>)
    ),
  )
}

///|
test "inline: link" {
  let block = @markdown.parse(
    "[click](http://example.com)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "[wiki](page_(C).html)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "[api](docs/*items*`v1`)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "Hello **world** end\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
  let block = @markdown.parse(
    "# **Bold** title\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).to_block()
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
    @markdown.parse(
      "`a``b`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(<ReadOnlyArray: [Paragraph(<ReadOnlyArray: [InlineCode("a``b")]>)]>)
    ),
  )
}

///|
test "inline: unmatched code-span run preserves following inline syntax" {
  inspect(
    @markdown.parse(
      "``unclosed *em* [link](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "\\`literal `code`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "[\\`literal](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "\\\\``code``\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block() {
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
    @markdown.parse(
      "`a\\`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block() {
    Document([Paragraph([InlineCode(value)])]) => inspect(value, content="a\\")
    _ => inspect(false, content="backslash before closer remains code content")
  }
}

///|
test "inline: emphasis delegates maximal code spans to the container index" {
  inspect(
    @markdown.parse(
      "*`a``b`*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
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
    @markdown.parse(
      "[`a``b`](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).to_block(),
    content=(
      #|Document(
      #|  <ReadOnlyArray:
      #|    [Paragraph(<ReadOnlyArray: [Link(<ReadOnlyArray: [InlineCode("a``b")]>, "/")]>)]>,
      #|)
    ),
  )
}
