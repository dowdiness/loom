// One parser owns blockquotes of every depth. Each case below was parsed
// differently at depth one and deeper, or depended on which one ran first.
// Expected HTML is the output of the CommonMark reference implementation unless
// a test says otherwise.

///|
fn block_quote_html(source : String) -> String raise {
  let source_id = @diagnostic.SourceId("markdown-block-quote-level")
  let (cst, diagnostics) = @cst.parse(source_id, source)
  assert_true(diagnostics.is_empty())
  @ir.to_html_checked(
    @ir.from_syntax(source_id, @seam.SyntaxNode(cst), diagnostics~),
    Passthrough,
  )
}

///|
test "blank line splits nested blockquotes" {
  inspect(
    block_quote_html(">> a\n\n>> b\n"),
    content=(
      #|<blockquote>
      #|<blockquote>
      #|<p>a</p>
      #|</blockquote>
      #|</blockquote>
      #|<blockquote>
      #|<blockquote>
      #|<p>b</p>
      #|</blockquote>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "a thematic-looking underline does not end its blockquote" {
  inspect(
    block_quote_html("> a\n> ---\n> b\n"),
    content=(
      #|<blockquote>
      #|<h2>a</h2>
      #|<p>b</p>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "setext headings: indented marker, lazy text and nested multi-line text" {
  inspect(
    block_quote_html("> a\n > ---\n"),
    content=(
      #|<blockquote>
      #|<h2>a</h2>
      #|</blockquote>
      #|
    ),
  )
  inspect(
    block_quote_html("> a\nb\n> ---\n"),
    content=(
      #|<blockquote>
      #|<h2>a
      #|b</h2>
      #|</blockquote>
      #|
    ),
  )
  inspect(
    block_quote_html(">> a\n>> b\n>> ===\n"),
    content=(
      #|<blockquote>
      #|<blockquote>
      #|<h1>a
      #|b</h1>
      #|</blockquote>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "a quoted line of whitespace at the end adds nothing to an item" {
  assert_eq(
    block_quote_html("> - a\n>\n>\t"),
    "<blockquote>\n<ul>\n<li>a</li>\n</ul>\n</blockquote>\n",
  )
}

///|
test "an empty quoted line ends a nested paragraph" {
  inspect(
    block_quote_html(">> b\n>  > \n"),
    content=(
      #|<blockquote>
      #|<blockquote>
      #|<p>b</p>
      #|</blockquote>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "a setext heading in a list item is followed by the item's next block" {
  for source in ["- Bar\n  ===\n  baz\n", "- Bar\n  ---\n  baz\n"] {
    let level = if source.contains("=") { 1 } else { 2 }
    assert_eq(
      block_quote_html(source),
      "<ul>\n<li>\n<h\{level}>Bar</h\{level}>\nbaz</li>\n</ul>\n",
    )
  }
}

///|
/// `2.` cannot interrupt a paragraph of its own container, but an unquoted line
/// belongs to the container around the quote, whose paragraph is not open.
test "a list marker outside the quote ends it" {
  for
    case in [
      ("> a\n2. x\n", "</blockquote>\n<ol start=\"2\">\n<li>x</li>\n</ol>\n"),
      ("> a\n  - x\n", "</blockquote>\n<ul>\n<li>x</li>\n</ul>\n"),
    ] {
    let (source, tail) = case
    assert_eq(block_quote_html(source), "<blockquote>\n<p>a</p>\n" + tail)
  }
  inspect(
    block_quote_html("> a\n    ---\n  2. x\n"),
    content=(
      #|<blockquote>
      #|<p>a
      #|---</p>
      #|</blockquote>
      #|<ol start="2">
      #|<li>x</li>
      #|</ol>
      #|
    ),
  )
  inspect(
    block_quote_html("- > a\n  2. x\n"),
    content=(
      #|<ul>
      #|<li>
      #|<blockquote>
      #|<p>a</p>
      #|</blockquote>
      #|<ol start="2">
      #|<li>x</li>
      #|</ol>
      #|</li>
      #|</ul>
      #|
    ),
  )
}

///|
test "list item padding counts before content that opens with a delimiter" {
  inspect(
    block_quote_html("-  [\n   ===\n  a\n"),
    content=(
      #|<ul>
      #|<li>
      #|<h1>[</h1>
      #|</li>
      #|</ul>
      #|<p>a</p>
      #|
    ),
  )
}

///|
test "a quote after a list item is not absorbed by the item" {
  inspect(
    block_quote_html("1. a\n>>\n> b\n"),
    content=(
      #|<ol>
      #|<li>a</li>
      #|</ol>
      #|<blockquote>
      #|<blockquote>
      #|</blockquote>
      #|<p>b</p>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "text after a quoted reference definition continues lazily" {
  inspect(
    block_quote_html(">\n>> [r]: /u\n>b\n"),
    content=(
      #|<blockquote>
      #|<blockquote>
      #|<p>b</p>
      #|</blockquote>
      #|</blockquote>
      #|
    ),
  )
}

///|
/// The inline analysis pass decides where a span ends. Emission used to test
/// the tokens again, and aborted on an ordered marker inside inline HTML.
test "inline HTML may span a line that looks like an ordered item" {
  inspect(
    block_quote_html(">-<!--\n>0. -->\n"),
    content=(
      #|<blockquote>
      #|<p>-<!--
      #|0. --></p>
      #|</blockquote>
      #|
    ),
  )
}

///|
/// The lexer keeps its fence mode after an indented opener, so the paragraph
/// that follows used to reach lowering as recovery tokens and abort there.
test "a hard break may open the paragraph after indented fence-like code" {
  inspect(
    block_quote_html("    ```\n\\\na\n"),
    content=(
      #|<pre><code>```
      #|</code></pre>
      #|<p><br />
      #|a</p>
      #|
    ),
  )
}

///|
/// Known deviation: the whole line is kept as one raw HTML span here, so its
/// backslash is not a hard break as it is in CommonMark (`<div><br />`).
test "a backslash that closes inline HTML does not abort lowering" {
  inspect(
    block_quote_html("a\n    <div>\\\nb\n"),
    content=(
      #|<p>a
      #|<div>\
      #|b</p>
      #|
    ),
  )
}

///|
test "edits that change quote depth or column match a full parse" {
  let source_id = @diagnostic.SourceId("markdown-block-quote-level-edit")
  for
    case in [
      (">>\n>>", 0, 0, ">"),
      (">>>\n>>", 0, 1, ""),
      (">> \t>", 0, 0, " "),
      (" >> \t>", 0, 1, ""),
      (">>---\n>\\\n >-\n", 3, 1, "\n"),
      (">- a\n>- > \t+", 5, 0, "   "),
      (">2. + [r]:/\n>\n>      []()", 11, 2, ""),
      // The list's own text stays the same, but its tab now reaches another
      // column.
      (">- \tb", 0, 0, " "),
    ] {
    let (source, start, deleted, inserted) = case
    let updated = source[:start].to_owned() +
      inserted +
      source[start + deleted:].to_owned()
    ignore(
      assert_test_edit_matches_full_parse(
        source_id,
        "quote level",
        source,
        TestEdit(start, deleted, inserted.length()),
        updated,
        @cst.language,
      ),
    )
  }
}

///|
/// The item's content starts at column 6, so five columns are too many for a
/// root block and too few for the item's: the line is paragraph text.
test "an opener between two containers' columns continues the item paragraph" {
  for
    case in [
      ("# h", "# h"),
      ("---", "---"),
      ("> q", "&gt; q"),
      ("```", "```"),
      ("- x", "- x"),
      ("<!--", "<!--"),
    ] {
    let (opener, text) = case
    assert_eq(
      block_quote_html("1.    a\n     \{opener}\n"),
      "<ol>\n<li>a\n\{text}</li>\n</ol>\n",
    )
  }
  inspect(
    block_quote_html("1.    a\n   # h\n"),
    content=(
      #|<ol>
      #|<li>a</li>
      #|</ol>
      #|<h1>h</h1>
      #|
    ),
  )
}

///|
test "a list item opens with indented code whatever its first character is" {
  for case in [("`a`", "`a`"), ("[r]", "[r]"), ("<b>", "&lt;b&gt;"), ("a", "a")] {
    let (code, text) = case
    assert_eq(
      block_quote_html("-     \{code}\n"),
      "<ul>\n<li>\n<pre><code>\{text}\n</code></pre>\n</li>\n</ul>\n",
    )
  }
}

///|
/// One rule decides every line after quoted text: consume the markers it
/// carries, then ask whether the rest can open a block in that container.
test "block-looking text continues a quoted paragraph or heading" {
  for
    case in [
      (">a\n><b>\n>--", "<h2>a\n<b></h2>\n"),
      (">a\n>2. -\n>---", "<h2>a\n2. -</h2>\n"),
      (">a\n>     # b\n>---", "<h2>a\n# b</h2>\n"),
      (">a\n>  *\n>--", "<h2>a\n*</h2>\n"),
      (">a\n>  ---", "<h2>a</h2>\n"),
      (">a\n>    ---", "<h2>a</h2>\n"),
      (">a\n>     ---", "<p>a\n---</p>\n"),
      (">a\n     >  - b", "<p>a\n&gt;  - b</p>\n"),
      // The lexer calls a break after a marker blank; here the marker is text.
      (">a\n>2. >\n>=", "<h1>a\n2. &gt;</h1>\n"),
      (">a\n>2. >#\n>-", "<h2>a\n2. &gt;#</h2>\n"),
      (">a\n>2. >***\n>=", "<h1>a\n2. &gt;***</h1>\n"),
    ] {
    let (source, content) = case
    assert_eq(
      block_quote_html(source),
      "<blockquote>\n\{content}</blockquote>\n",
    )
  }
  for case in [("***", "<hr />\n"), ("- b", "<ul>\n<li>b</li>\n</ul>\n")] {
    let (opener, block) = case
    assert_eq(
      block_quote_html(">>a\n    ***\n>>  \{opener}"),
      "<blockquote>\n<blockquote>\n<p>a\n***</p>\n\{block}</blockquote>\n</blockquote>\n",
    )
  }
}

///|
/// Items count from the innermost one the line still belongs to, and items
/// inside a quote only on a line that carries the quote's marker.
test "a line is measured from the containers it carries" {
  for
    case in [
      (
        ">- >a\n    # b", "<blockquote>\n<ul>\n<li>\n<blockquote>\n<p>a\n# b</p>\n</blockquote>\n</li>\n</ul>\n</blockquote>\n",
      ),
      (
        ">- a\n\t\t***\n  ---", "<blockquote>\n<ul>\n<li>a\n***</li>\n</ul>\n</blockquote>\n<hr />\n",
      ),
      (
        "- - - a\n     # h", "<ul>\n<li>\n<ul>\n<li>\n<ul>\n<li>a</li>\n</ul>\n<h1>h</h1>\n</li>\n</ul>\n</li>\n</ul>\n",
      ),
      (
        "> - - a\n>   # b", "<blockquote>\n<ul>\n<li>\n<ul>\n<li>a</li>\n</ul>\n<h1>b</h1>\n</li>\n</ul>\n</blockquote>\n",
      ),
      (
        "> - - a\n>   b", "<blockquote>\n<ul>\n<li>\n<ul>\n<li>a\nb</li>\n</ul>\n</li>\n</ul>\n</blockquote>\n",
      ),
      ("1. a\n   2. b", "<ol>\n<li>a\n2. b</li>\n</ol>\n"),
      ("1. a\n   1.", "<ol>\n<li>a\n1.</li>\n</ol>\n"),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}

///|
test "tabs after a quoted list marker reach source tab stops" {
  for case in [("*a*", "<em>a</em>"), ("[r]", "[r]"), ("`a`", "<code>a</code>")] {
    let (text, html) = case
    assert_eq(
      block_quote_html("> -\t  \{text}"),
      "<blockquote>\n<ul>\n<li>\{html}</li>\n</ul>\n</blockquote>\n",
    )
  }
}

///|
test "an item or quote ends where its lines stop carrying it" {
  inspect(
    block_quote_html("> \t-\n \ta"),
    content=(
      #|<blockquote>
      #|<ul>
      #|<li></li>
      #|</ul>
      #|</blockquote>
      #|<pre><code>a
      #|</code></pre>
      #|
    ),
  )
  inspect(
    block_quote_html(">-\t  \tb\n       --"),
    content=(
      #|<blockquote>
      #|<ul>
      #|<li>
      #|<pre><code> b
      #|</code></pre>
      #|</li>
      #|</ul>
      #|</blockquote>
      #|<pre><code>   --
      #|</code></pre>
      #|
    ),
  )
  inspect(
    block_quote_html("> - <b>\n> c"),
    content=(
      #|<blockquote>
      #|<ul>
      #|<li>
      #|<b>
      #|</li>
      #|</ul>
      #|<p>c</p>
      #|</blockquote>
      #|
    ),
  )
}

///|
test "an empty heading keeps its quotes open" {
  assert_eq(
    block_quote_html(">>#\n>"),
    "<blockquote>\n<blockquote>\n<h1></h1>\n</blockquote>\n</blockquote>\n",
  )
}

///|
test "a tab in the quote marker indents a list item's later blocks" {
  assert_eq(
    block_quote_html(">- <b>\n>\ta\n"),
    "<blockquote>\n<ul>\n<li>\n<b>\na\n</li>\n</ul>\n</blockquote>\n",
  )
  assert_eq(
    block_quote_html(">- - a\n>\t# b"),
    "<blockquote>\n<ul>\n<li>\n<ul>\n<li>a</li>\n</ul>\n<h1>b</h1>\n</li>\n</ul>\n</blockquote>\n",
  )
}

///|
test "a later paragraph of a list item may be a setext heading" {
  for quote in ["", "> "] {
    let item = "<ul>\n<li>\n<p>a</p>\n<h1>b</h1>\n</li>\n</ul>\n"
    let blank = quote.trim_end()
    assert_eq(
      block_quote_html("\{quote}- a\n\{blank}\n\{quote}  b\n\{quote}  ="),
      if quote == "" {
        item
      } else {
        "<blockquote>\n\{item}</blockquote>\n"
      },
    )
  }
}

///|
/// A trailing `>` in code keeps the spaces after it, which the lexer reads as a
/// blank rest of the line.
test "indented code keeps the end of a line that ends in a quote marker" {
  assert_eq(
    block_quote_html("    >    \n    b"),
    "<pre><code>&gt;    \nb\n</code></pre>\n",
  )
}

///|
/// Spans that overlap used to be emitted both, and the parser aborted.
test "of overlapping links, code and HTML one wins" {
  for
    case in [
      ("[](<!--\n2. -->", "[](<!--\n2. -->"),
      ("[](<!--\nx -->", "[](<!--\nx -->"),
      ("[](<!--\n[-->]()", "[](<!--\n[-->]()"),
      ("[*[](]()- )", "[*<a href=\"%5D()-\"></a>"),
      ("[[](<x:y>]()<", "<a href=\"\">[](&lt;x:y&gt;</a>&lt;"),
      ("[a][b][r]*\n\n[r]: /u", "[a]<a href=\"/u\">b</a>*"),
      ("[]([]()[)]()", "<a href=\"%5B%5D()%5B\"></a>]()"),
      // A bracket inside HTML or an autolink cannot open a link.
      ("[<!--[-->]()", "<a href=\"\"><!--[--></a>"),
      // A link's target hides a backtick, so code starts at the next one.
      ("[](`)`[`]()", "<a href=\"%60\"></a><code>[</code>]()"),
      ("[[](`)`](u)`]", "[<a href=\"%60\"></a><code>](u)</code>]"),
      ("<ab:[>]()", "<a href=\"ab:%5B\">ab:[</a>]()"),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), "<p>\{html}</p>\n")
  }
}

///|
/// Each level used to read the closing line's markers again, measuring every
/// marker from the start of the line. The old cost was cubic in the depth.
test "a line that closes deep quotes is read once" {
  let depth = 256
  let source = ">".repeat(depth) + "a\n" + ">  ".repeat(depth / 2) + "# b"
  let html = block_quote_html(source)
  assert_eq(html.split("<blockquote>").count(), depth + 1)
  assert_true(html.contains("<h1>b</h1>"))
}

///|
/// The item's blocks used to be tried in a fixed order, once each, so a block
/// that came out of order was parsed outside the item.
test "an item keeps its blocks in any order" {
  let cases = [
    // A block after a nested list, back at the outer item's column.
    (
      "- x\n  - c\n   ***", "<ul>\n<li>x\n<ul>\n<li>c</li>\n</ul>\n<hr />\n</li>\n</ul>\n",
    ),
    (
      "1. x\n   - c\n    # h", "<ol>\n<li>x\n<ul>\n<li>c</li>\n</ul>\n<h1>h</h1>\n</li>\n</ol>\n",
    ),
    // An empty quote, with and without a blank line in front of it.
    ("- x\n  >\n", "<ul>\n<li>x\n<blockquote>\n</blockquote>\n</li>\n</ul>\n"),
    // Content that starts on the line after the marker.
    ("-\n  x\n  =\n  # b", "<ul>\n<li>\n<h1>x</h1>\n<h1>b</h1>\n</li>\n</ul>\n"),
    ("-\n  x\n  =\n\n  b", "<ul>\n<li>\n<h1>x</h1>\n<p>b</p>\n</li>\n</ul>\n"),
  ]
  for case in cases {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}

///|
/// The rest of a definition's paragraph cannot open a block that would not
/// interrupt a paragraph.
test "text after a quoted reference definition may look like a block" {
  for
    case in [
      ("<b>", "<p><b></p>"),
      ("<b>\n> ===", "<h1><b></h1>"),
      ("2. x", "<p>2. x</p>"),
      ("-", "<p>-</p>"),
    ] {
    let (source, html) = case
    assert_eq(
      block_quote_html("> [r]: /u\n> \{source}"),
      "<blockquote>\n\{html}\n</blockquote>\n",
    )
  }
}

///|
test "definitions and the text after them keep their container" {
  for
    case in [
      (
        ">- #\n>   [a]: x\n>   <b>\nc", "<blockquote>\n<ul>\n<li>\n<h1></h1>\n<b>\nc</li>\n</ul>\n</blockquote>\n",
      ),
      (
        ">\t- [a]: x\n>   [b]: y\n>   c", "<blockquote>\n<ul>\n<li>c</li>\n</ul>\n</blockquote>\n",
      ),
      (
        "> [a]: x\n>     [b]: y\n\n[b]", "<blockquote>\n</blockquote>\n<p><a href=\"y\">b</a></p>\n",
      ),
      ("[a]: x\n2. y", "<p>2. y</p>\n"),
      ("- [a]: x\n  2. y", "<ul>\n<li>2. y</li>\n</ul>\n"),
      // Indentation counts from the container, not from the line start.
      (
        "- a\n\n    [a]: x\n\n[a]", "<ul>\n<li>\n<p>a</p>\n</li>\n</ul>\n<p><a href=\"x\">a</a></p>\n",
      ),
      ("-\n    [a]:x\n  =\nb", "<ul>\n<li>=\nb</li>\n</ul>\n"),
      (
        ">\t  [a]:x\nb", "<blockquote>\n<pre><code>[a]:x\n</code></pre>\n</blockquote>\n<p>b</p>\n",
      ),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}

///|
/// The code block took the blank line after it, which hid it from the list.
test "a blank line after indented code makes its list loose" {
  assert_eq(
    block_quote_html("-     a\n\n  #\n- b"),
    "<ul>\n<li>\n<pre><code>a\n</code></pre>\n<h1></h1>\n</li>\n<li>\n<p>b</p>\n</li>\n</ul>\n",
  )
}

///|
/// The value was cut at the column of the quote's first marker, and later
/// markers at another column became part of the code.
test "quoted code is measured from each line's own marker" {
  for
    case in [
      (">     a\n >     b", "<pre><code>a\nb\n</code></pre>"),
      (">     > a\n >     > b", "<pre><code>&gt; a\n&gt; b\n</code></pre>"),
      ("> #\n  >     c", "<h1></h1>\n<pre><code>c\n</code></pre>"),
    ] {
    let (source, html) = case
    assert_eq(
      block_quote_html(source),
      "<blockquote>\n\{html}\n</blockquote>\n",
    )
  }
}

///|
/// What a bracket or `*` pairs with depends on the whole paragraph.
test "an edit after a link or emphasis pairs its brackets again" {
  let source_id = @diagnostic.SourceId("markdown-inline-pairing")
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "delete the parenthesis of a later target",
    "[[](]()]()]()",
    TestEdit(8, 1, 0),
    "[[](]()])]()",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    source_id,
    "close a bracket that emphasis holds",
    "*[*x",
    TestEdit(4, 0, 1),
    "*[*x]",
  )
}

///|
/// After a fence opener the lexer reads raw lines, even if the parser finds that
/// the opener is indented code or in another container.
test "the lexer's fence mode does not outlive an opener that is code" {
  for
    case in [
      (
        "> a\n> >     ```\n> > q\n", "<blockquote>\n<p>a</p>\n<blockquote>\n<pre><code>```\n</code></pre>\n<p>q</p>\n</blockquote>\n</blockquote>\n",
      ),
      (
        "> a\n> >     ```\n> >     more\n", "<blockquote>\n<p>a</p>\n<blockquote>\n<pre><code>```\nmore\n</code></pre>\n</blockquote>\n</blockquote>\n",
      ),
      (
        ">\t- a\n>\t    ```\n>--", "<blockquote>\n<ul>\n<li>a\n<pre><code></code></pre>\n</li>\n</ul>\n<p>--</p>\n</blockquote>\n",
      ),
      (
        "+ >\t-    ]\n   >    \t~~~\n> ", "<ul>\n<li>\n<blockquote>\n<ul>\n<li>]\n<pre><code></code></pre>\n</li>\n</ul>\n</blockquote>\n</li>\n</ul>\n<blockquote>\n</blockquote>\n",
      ),
      (
        ">1. \t```\n\t", "<blockquote>\n<ol>\n<li>\n<pre><code>```\n</code></pre>\n</li>\n</ol>\n</blockquote>\n",
      ),
      ("\t```\n  \nr", "<pre><code>```\n</code></pre>\n<p>r</p>\n"),
      (
        ">     ```\n>       \na\n", "<blockquote>\n<pre><code>```\n</code></pre>\n</blockquote>\n<p>a</p>\n",
      ),
      (
        "    ```\n    a\n    ```\n     \t\n    b", "<pre><code>```\na\n```\n \t\nb\n</code></pre>\n",
      ),
      (
        ">     >\t```\n> > q\n", "<blockquote>\n<pre><code>&gt;\t```\n</code></pre>\n<blockquote>\n<p>q</p>\n</blockquote>\n</blockquote>\n",
      ),
      (
        "- a\n  - > <div>\n    > > ```\n    > > q\n", "<ul>\n<li>a\n<ul>\n<li>\n<blockquote>\n<div>\n> ```\n> q\n</blockquote>\n</li>\n</ul>\n</li>\n</ul>\n",
      ),
      (
        "1.  >     > ```\n    >     > ls\n    >     > ```\n    > > q\n", "<ol>\n<li>\n<blockquote>\n<pre><code>&gt; ```\n&gt; ls\n&gt; ```\n</code></pre>\n<blockquote>\n<p>q</p>\n</blockquote>\n</blockquote>\n</li>\n</ol>\n",
      ),
      (
        ">     ```\n>     ls\n>     ```\n> > note\n", "<blockquote>\n<pre><code>```\nls\n```\n</code></pre>\n<blockquote>\n<p>note</p>\n</blockquote>\n</blockquote>\n",
      ),
      (
        ">- ```\n\n```\n```", "<blockquote>\n<ul>\n<li>\n<pre><code></code></pre>\n</li>\n</ul>\n</blockquote>\n<pre><code></code></pre>\n",
      ),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}

///|
/// The definition scan used to run on into the next container.
test "a definition ends with its paragraph" {
  for
    case in [
      (
        "- a\n  - b\n\n    [note]:\n***\nnext\n", "<ul>\n<li>a\n<ul>\n<li>\n<p>b</p>\n<p>[note]:</p>\n</li>\n</ul>\n</li>\n</ul>\n<hr />\n<p>next</p>\n",
      ),
      (
        "-   a\n\n    [note]:\n```\ncode\n```\n", "<ul>\n<li>\n<p>a</p>\n<p>[note]:</p>\n</li>\n</ul>\n<pre><code>code\n</code></pre>\n",
      ),
      ("> [r]:\n>", "<blockquote>\n<p>[r]:</p>\n</blockquote>\n"),
      ("> [r]: /u \"t\n> t2\"", "<blockquote>\n</blockquote>\n"),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}
