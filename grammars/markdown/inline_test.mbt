///|
test "inline: bold" {
  let block = @markdown.parse(
    "**bold**\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><strong>bold</strong></p>
      #|
    ),
  )
}

///|
test "inline: italic" {
  let block = @markdown.parse(
    "*italic*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><em>italic</em></p>
      #|
    ),
  )
}

///|
test "inline: emphasis honors preceding backslash parity" {
  inspect(
    @markdown.parse(
      "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>\<em>em</em></p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\" + "\\" + "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>\\<em>em</em></p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\" + "\\" + "\\" + "*em*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>\*em*</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\* literal *unclosed\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>* literal *unclosed</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\* literal!*unclosed\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>* literal!*unclosed</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "[x](\\*u) tail*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><a href="*u">x</a> tail*</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a **b** c*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a <strong>b</strong> c*</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "[\\*literal*](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><a href="/">*literal*</a></p>
      #|
    ),
  )
}

///|
test "inline: escaped emphasis stays literal beside non-BMP text" {
  inspect(
    @markdown.parse(
      "\\*😈*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*😈*</p>
      #|
    ),
  )
}

///|
test "inline: escaped and unmatched emphasis stays literal" {
  inspect(
    @markdown.parse(
      "\\*a b**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a b**</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\*\\*literal**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>**literal**</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a \\*b***\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a *b***</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a \\*b\nc**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a *b
      #|c**</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "\\*a [oops tail*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a [oops tail*</p>
      #|
    ),
  )
}

///|
test "inline: literal emphasis markers stay container-local" {
  inspect(
    @markdown.parse(
      "\\*a [x**](/) b*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>*a <a href="/">x**</a> b*</p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "[\\*\\*😈**](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><a href="/">**😈**</a></p>
      #|
    ),
  )
  inspect(
    @markdown.parse(
      "- \\*a \\*b**\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<ul>
      #|<li>*a *b**</li>
      #|</ul>
      #|
    ),
  )
}

///|
test "inline: italic can contain bold" {
  let block = @markdown.parse(
    "*foo **bar** baz*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><em>foo <strong>bar</strong> baz</em></p>
      #|
    ),
  )
}

///|
test "inline: ordered marker can remain paragraph text inside multiline emphasis" {
  let block = @markdown.parse(
    "*foo\n2. bar*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><em>foo
      #|2. bar</em></p>
      #|
    ),
  )
}

///|
test "inline: unmatched emphasis stays literal at ordered list boundaries" {
  let block = @markdown.parse(
    "1. *foo\n2. bar*\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<ol>
      #|<li>*foo</li>
      #|<li>bar*</li>
      #|</ol>
      #|
    ),
  )
}

///|
test "inline: inline code" {
  let block = @markdown.parse(
    "`code`\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><code>code</code></p>
      #|
    ),
  )
}

///|
test "inline: link" {
  let block = @markdown.parse(
    "[click](http://example.com)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><a href="http://example.com">click</a></p>
      #|
    ),
  )
}

///|
test "inline: link destination preserves balanced parentheses" {
  let block = @markdown.parse(
    "[wiki](page_(C).html)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><a href="page_(C).html">wiki</a></p>
      #|
    ),
  )
}

///|
test "inline: link destination preserves delimiter characters" {
  let block = @markdown.parse(
    "[api](docs/*items*`v1`)\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p><a href="docs/*items*%60v1%60">api</a></p>
      #|
    ),
  )
}

///|
test "inline: bold inside paragraph" {
  let block = @markdown.parse(
    "Hello **world** end\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<p>Hello <strong>world</strong> end</p>
      #|
    ),
  )
}

///|
test "inline: bold in heading" {
  let block = @markdown.parse(
    "# **Bold** title\n",
    source_id=@diagnostic.SourceId("markdown-inline-test-document"),
  ).html()
  inspect(
    block,
    content=(
      #|<h1><strong>Bold</strong> title</h1>
      #|
    ),
  )
}

///|
test "inline: equal-length code span preserves unequal interior delimiter run" {
  inspect(
    @markdown.parse(
      "`a``b`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><code>a``b</code></p>
      #|
    ),
  )
}

///|
test "inline: unmatched code-span run preserves following inline syntax" {
  inspect(
    @markdown.parse(
      "``unclosed *em* [link](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>``unclosed <em>em</em> <a href="/">link</a></p>
      #|
    ),
  )
}

///|
test "inline: escaped outer run stays literal before a later code span" {
  inspect(
    @markdown.parse(
      "\\`literal `code`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p>`literal <code>code</code></p>
      #|
    ),
  )
}

///|
test "inline: escaped literal backtick joins text in link display" {
  inspect(
    @markdown.parse(
      "[\\`literal](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><a href="/">`literal</a></p>
      #|
    ),
  )
}

///|
test "inline: even backslash parity permits a code span" {
  inspect(
    @markdown.parse(
      "\\\\``code``\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content="<p>\\<code>code</code></p>\n",
  )
}

///|
test "inline: backslash before code-span closer remains raw content" {
  inspect(
    @markdown.parse(
      "`a\\`\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content="<p><code>a\\</code></p>\n",
  )
}

///|
test "inline: emphasis delegates maximal code spans to the container index" {
  inspect(
    @markdown.parse(
      "*`a``b`*\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><em><code>a``b</code></em></p>
      #|
    ),
  )
}

///|
test "inline: link text delegates maximal code spans to the container index" {
  inspect(
    @markdown.parse(
      "[`a``b`](/)\n",
      source_id=@diagnostic.SourceId("markdown-inline-test-document"),
    ).html(),
    content=(
      #|<p><a href="/"><code>a``b</code></a></p>
      #|
    ),
  )
}
