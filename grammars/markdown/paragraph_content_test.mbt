// What a paragraph's lines mean once quote markers, indentation and blanks at
// the ends are gone. Expected output comes from commonmark.js 0.31.2.

///|
fn assert_renders(cases : ArrayView[(String, String)]) -> Unit raise {
  for case in cases {
    let (source, html) = case
    let document = @markdown.parse(source)
    assert_eq(document.html_checked(Passthrough), html, msg=source.escape())
  }
}

///|
/// Remove and restore every character of each source, comparing each step with a
/// full parse.
fn assert_single_edits_match_full_parse(
  sources : ArrayView[String],
) -> Unit raise {
  for source in sources {
    for offset in 0..<source.length() {
      let shorter = source[:offset].to_owned() + source[offset + 1:].to_owned()
      for
        case in [
          (source, TestEdit::delete(offset, offset + 1), shorter),
          (shorter, TestEdit::insert(offset, 1), source),
        ] {
        let (old_source, edit, new_source) = case
        ignore(
          assert_test_edit_matches_full_parse(
            @diagnostic.SourceId("markdown"),
            "",
            old_source,
            edit,
            new_source,
            @cst.language,
          ),
        )
      }
    }
  }
}

///|
test "a tab before a line break is text, and blanks at the end are not (#1153)" {
  assert_renders([
    ("a\t\nb", "<p>a\t\nb</p>\n"),
    ("a \t\nb", "<p>a \t\nb</p>\n"),
    ("[a]\t\nb", "<p>[a]\t\nb</p>\n"),
    ("*a*\t\nb", "<p><em>a</em>\t\nb</p>\n"),
    ("a\t", "<p>a</p>\n"),
    ("a \t ", "<p>a</p>\n"),
    ("`a`\t", "<p><code>a</code></p>\n"),
    ("- a\t\n  b\t", "<ul>\n<li>a\t\nb</li>\n</ul>\n"),
    ("# a\t", "<h1>a</h1>\n"),
    ("# a #\t", "<h1>a</h1>\n"),
    ("a\t\nb\t\n===", "<h1>a\t\nb</h1>\n"),
  ])
}

///|
test "only spaces that end a line make a hard break (#1153)" {
  assert_renders([
    ("a  \nb", "<p>a<br />\nb</p>\n"),
    ("a\t  \nb", "<p>a\t<br />\nb</p>\n"),
    ("a  \t\nb", "<p>a  \t\nb</p>\n"),
    ("a \nb", "<p>a\nb</p>\n"),
  ])
}

///|
test "a paragraph after a definition loses all of its indentation (#1153)" {
  assert_renders([("[a]: /u\n      b", "<p>b</p>\n")])
}

///|
test "a code span has no indentation of its lines (#1151)" {
  assert_renders([
    ("`a\n    b`", "<p><code>a b</code></p>\n"),
    ("- `a\n      b`", "<ul>\n<li><code>a b</code></li>\n</ul>\n"),
    ("> `a\n>     b`", "<blockquote>\n<p><code>a b</code></p>\n</blockquote>\n"),
    // A lazy line has no quote marker.
    ("> `a\n    b`", "<blockquote>\n<p><code>a b</code></p>\n</blockquote>\n"),
    ("`a\n\t\tb`", "<p><code>a b</code></p>\n"),
    ("`a\r\n  b`", "<p><code>a b</code></p>\n"),
    ("`\n  a\n  `", "<p><code>a</code></p>\n"),
  ])
}

///|
test "a code span keeps the blanks inside a line (#1151)" {
  assert_renders([
    ("`a  b`", "<p><code>a  b</code></p>\n"),
    ("`a \n b`", "<p><code>a  b</code></p>\n"),
    ("`a\tb`", "<p><code>a\tb</code></p>\n"),
  ])
}

///|
test "inline HTML has no indentation of its lines (#1151)" {
  assert_renders([
    ("a <b\n   c>", "<p>a <b\nc></p>\n"),
    ("- a <b\n    c>", "<ul>\n<li>a <b\nc></li>\n</ul>\n"),
    ("> a <b\n   c>", "<blockquote>\n<p>a <b\nc></p>\n</blockquote>\n"),
    (
      "> a <!-- x\n>    y -->", "<blockquote>\n<p>a <!-- x\ny --></p>\n</blockquote>\n",
    ),
  ])
}

///|
test "blanks behind a tag that has a line to itself are text (#1153)" {
  assert_renders([
    ("a\n<b>  \nc", "<p>a\n<b><br />\nc</p>\n"),
    ("a\n<b>\t\nc", "<p>a\n<b>\t\nc</p>\n"),
    ("a\n<b> ", "<p>a\n<b></p>\n"),
    ("a\n<b> \n===", "<h1>a\n<b></h1>\n"),
  ])
}

///|
test "the title of an inline link has no indentation of its lines (#1152)" {
  assert_renders([
    ("[a](/u 't\n   u')", "<p><a href=\"/u\" title=\"t\nu\">a</a></p>\n"),
    ("[a](/u 't\r\nu')", "<p><a href=\"/u\" title=\"t\nu\">a</a></p>\n"),
    ("[a](/u 't  \n   u')", "<p><a href=\"/u\" title=\"t  \nu\">a</a></p>\n"),
    (
      "> [a](/u 't\n>    u')", "<blockquote>\n<p><a href=\"/u\" title=\"t\nu\">a</a></p>\n</blockquote>\n",
    ),
  ])
}

///|
test "a definition in a quote can span lines (#1150)" {
  let quote = "<blockquote>\n</blockquote>\n"
  let nested = "<blockquote>\n<blockquote>\n</blockquote>\n</blockquote>\n"
  assert_renders([
    (
      "> [foo\n> bar]: /u\n\n[foo bar]",
      quote + "<p><a href=\"/u\">foo bar</a></p>\n",
    ),
    ("> [foo]:\n> /u\n\n[foo]", quote + "<p><a href=\"/u\">foo</a></p>\n"),
    (
      "> [foo]: /u\n> 't'\n\n[foo]",
      quote + "<p><a href=\"/u\" title=\"t\">foo</a></p>\n",
    ),
    (
      "> [foo]: /u 'a\n> b'\n\n[foo]",
      quote + "<p><a href=\"/u\" title=\"a\nb\">foo</a></p>\n",
    ),
    // A lazy line has no quote marker.
    (
      "> [foo\nbar]: /u\n\n[foo bar]",
      quote + "<p><a href=\"/u\">foo bar</a></p>\n",
    ),
    (
      "> > [foo\n> > bar]:\n> > /u\n\n[foo bar]",
      nested + "<p><a href=\"/u\">foo bar</a></p>\n",
    ),
    (
      "> > [foo]: /u 'a\n> > b'\n\n[foo]",
      nested + "<p><a href=\"/u\" title=\"a\nb\">foo</a></p>\n",
    ),
    (
      "- > [foo\n  > bar]: /u\n\n[foo bar]", "<ul>\n<li>\n<blockquote>\n</blockquote>\n</li>\n</ul>\n<p><a href=\"/u\">foo bar</a></p>\n",
    ),
    (
      "> - [foo\n>   bar]: /u\n\n[foo bar]", "<blockquote>\n<ul>\n<li></li>\n</ul>\n</blockquote>\n<p><a href=\"/u\">foo bar</a></p>\n",
    ),
  ])
}

///|
test "a definition ends with its paragraph (#1150)" {
  assert_renders([
    ("> [a]:\n>\n> /u", "<blockquote>\n<p>[a]:</p>\n<p>/u</p>\n</blockquote>\n"),
    (
      "[a]: /u 'b\n===\nc'\n\n[a]", "<h1>[a]: /u 'b</h1>\n<p>c'</p>\n<p>[a]</p>\n",
    ),
    ("[a]: /u\n===\n[a]", "<p>===\n<a href=\"/u\">a</a></p>\n"),
  ])
}

///|
test "an empty label defines nothing (#1150)" {
  assert_renders([
    ("[]: /u]: /v", "<p>[]: /u]: /v</p>\n"),
    ("-  []: /u]: /v", "<ul>\n<li>[]: /u]: /v</li>\n</ul>\n"),
  ])
}

///|
test "a definition can stand behind a padded list marker (#1150)" {
  assert_renders([
    (
      "-  [a]: /u\n\n[a]", "<ul>\n<li></li>\n</ul>\n<p><a href=\"/u\">a</a></p>\n",
    ),
  ])
}

///|
test "the title of a definition has no indentation of its lines (#1152)" {
  assert_renders([
    ("[a]: /u 't\n   u'\n\n[a]", "<p><a href=\"/u\" title=\"t\nu\">a</a></p>\n"),
    (
      "[a]: /u 't\r\nu'\r\n\r\n[a]", "<p><a href=\"/u\" title=\"t\nu\">a</a></p>\n",
    ),
  ])
}

///|
test "destinations and titles that span lines keep their source (#1150, #1152)" {
  let cases = [
    ("> [a]:\n> /u\n> 't\n>   u'\n\n[a]", "t\n>   u"),
    ("> > [a]: /u\n> > 't'\n\n[a]", "t"),
    ("    \n   [a]: /u 't\r\n  u'\n\n[a]", "t\r\n  u"),
    ("[a](/u 't\n   u')", "t\n   u"),
  ]
  for case in cases {
    let (source, title) = case
    let document = @markdown.parse(source)
    let children = document.root().children()
    let link = children[children.length() - 1].children()[0]
    assert_eq(
      document.selection(link, Destination).map(part => part.text()),
      Some("/u"),
      msg=source.escape(),
    )
    assert_eq(
      document.selection(link, Title).map(part => part.text()),
      Some(title),
      msg=source.escape(),
    )
  }
}

///|
/// The number of characters allowed in a label does not include indentation,
/// for a definition and for the reference to it alike.
test "a definition and its reference measure labels the same way (#1150)" {
  let label = "a\n" + " ".repeat(20) + "b".repeat(990)
  let document = @markdown.parse("[" + label + "]: /u\n\n[" + label + "]")
  assert_eq(
    document.html().has_prefix("<p><a href=\"/u\">"),
    true,
    msg=document.html(),
  )
}

///|
test "edits in paragraphs with prefixes equal a full parse" {
  assert_single_edits_match_full_parse([
    "> [f\n> b]:\n> /u\n> 't\n> u'\n\n[f b]", "> > [f\n> > b]: /u\n> x\n\n[f b]",
    "- > [f\n  > b]: /u\n\n[f b]", "[a]: /u 'b\n===\nc'\n\n[a]", "-  [a]: /u\n\n[a]",
    "> `a\n>     b` <b\n  c>", "> [a](/u 't\n>    u')\n<b>  \nc",
  ])
}

///|
test "a code span can open right behind an escaped backtick (#1149)" {
  assert_renders([
    ("\\``a`", "<p>`<code>a</code></p>\n"),
    ("\\``a`b`", "<p>`<code>a</code>b`</p>\n"),
    ("\\```a``", "<p>`<code>a</code></p>\n"),
    ("\\```a``b", "<p>`<code>a</code>b</p>\n"),
    ("a\\``b``c`", "<p>a`<code>b``c</code></p>\n"),
    ("[\\``](/u)`", "<p>[`<code>](/u)</code></p>\n"),
    // The first backslash escapes the second one, not the backtick.
    ("\\\\``a``", "<p>\\<code>a</code></p>\n"),
    ("\\\\``a`", "<p>\\``a`</p>\n"),
    ("\\`a`", "<p>`a`</p>\n"),
  ])
}

///|
test "a backslash in code does not split the run behind it (#1149)" {
  assert_renders([
    ("``a\\``", "<p><code>a\\</code></p>\n"),
    ("``a\\`b``", "<p><code>a\\`b</code></p>\n"),
    ("`a\\``b`", "<p><code>a\\``b</code></p>\n"),
    ("\\``a\\`", "<p>`<code>a\\</code></p>\n"),
  ])
}

///|
test "text that is only blanks leaves no node behind" {
  for
    source in [
      "`a`\t", "`a`  ", "*a*\t", "# `a`\t", "# `a` #", "# # \t", "a\n<b>\t", "a\n<b>  ",
      "a\n<b> \nc", "`a` \nb", "`a`  \nb", "- `a`\t",
    ] {
    let document = @markdown.parse(source)
    let html = document.html_checked(Passthrough)
    let formatted = document.canonical_format()
    assert_eq(
      @markdown.parse(formatted).html_checked(Passthrough),
      html,
      msg=source.escape(),
    )
    assert_false(
      document.to_mdast_json().stringify().contains("\"value\":\"\""),
      msg=source.escape(),
    )
  }
}

///|
/// Source of the content of the first code span or inline HTML, if it is one
/// piece of the source.
fn first_verbatim_content(source : String) -> String? {
  let document = @markdown.parse(source)
  letrec find = fn(node : @markdown.Node) -> @markdown.Node? {
    if node.view() is (InlineCode(..) | InlineHtml(..)) {
      return Some(node)
    }
    node.children().iter().filter_map(find).head()
  }
  guard find(document.root()) is Some(node) else {
    abort("no code span or inline HTML in \{source.escape()}")
  }
  node
  .content_origin()
  .map(origin => source[origin.start:origin.end].to_owned())
}

///|
test "content that lost line prefixes has no origin, whatever holds it" {
  for
    case in [
      ("`a\nb`", "a\nb"),
      ("x <b\nc> y", "<b\nc>"),
      ("x\n<b>  \ny", "<b>"),
    ] {
    let (source, content) = case
    assert_eq(
      first_verbatim_content(source),
      Some(content),
      msg=source.escape(),
    )
  }
  for
    source in [
      "`a\n  b`", "- `a\n  b`", "> `a\n> b`", "> `a\n  b`", "x <b\n  c>", "- x <b\n  c>",
      "> x <b\n> c>",
    ] {
    assert_eq(first_verbatim_content(source), None, msg=source.escape())
  }
}

///|
test "an escaped backtick or angle loses its backslash only in text" {
  assert_renders([
    ("a \\` \\> b", "<p>a ` &gt; b</p>\n"),
    ("*a\\`* [\\>](/u)", "<p><em>a`</em> <a href=\"/u\">&gt;</a></p>\n"),
    ("`a\\>b`", "<p><code>a\\&gt;b</code></p>\n"),
    ("`` a\\`b ``", "<p><code>a\\`b</code></p>\n"),
    ("x <a href=\"\\\">", "<p>x <a href=\"\\\"></p>\n"),
    ("<http://a\\>", "<p><a href=\"http://a%5C\">http://a\\</a></p>\n"),
  ])
}

///|
test "text beyond the nesting limit still has its escapes" {
  let document = @markdown.parse(">".repeat(255) + " [a\\`\\>](/u)\n")
  assert_true(document.html().contains("[a`&gt;](/u)"))
}

///|
test "a `>` indented like code is text of a definition" {
  assert_renders([
    ("[a]:\n    >", ""),
    ("- [a]:\n      >\n", "<ul>\n<li></li>\n</ul>\n"),
    (
      "> [a]:\n>     >\n\n[a]", "<blockquote>\n</blockquote>\n<p><a href=\"%3E\">a</a></p>\n",
    ),
    ("[\n    >]: /u\n\n[>]", "<p><a href=\"/u\">&gt;</a></p>\n"),
    (
      "[a]: /u '\n    > t'\n\n[a]", "<p><a href=\"/u\" title=\"\n&gt; t\">a</a></p>\n",
    ),
    ("[a\n    > b]: /u\n\n[a > b]", "<p><a href=\"/u\">a &gt; b</a></p>\n"),
  ])
}

///|
/// An edit in UTF-16 can leave half of an emoji behind.
test "half of a surrogate pair does not end a definition" {
  let half = "😀".unsafe_view(start=0, end=1).to_owned()
  let defines = (before : String, after : String) => {
    let source = before + half + after
    assert_eq(source.length(), before.length() + 1 + after.length())
    @markdown.parse(source).html().contains("<a href=")
  }
  for
    case in [
      ("[a]: /u", "x\n\n[a]"),
      ("[a]: /u", "\n\n[a]"),
      ("[a]: /u '", "'\n\n[a]"),
      ("[a]: <", ">\n\n[a]"),
    ] {
    assert_true(defines(case.0, case.1), msg=case.0.escape())
  }
  assert_false(defines("[a]: /u ", "\n\n[a]"))
  assert_true(defines("[a", "]: /u\n\n[a" + half + "]"))
}
