///|
fn assert_commonmark_list_regression(
  example : Int32,
  source : String,
  expected_html : String,
) -> Unit raise {
  let source_id = @diagnostic.SourceId(
    "markdown-commonmark-list-regression-" + example.to_string(),
  )
  let (cst, diagnostics) = try! @markdown.parse_cst(source_id, source)
  assert_true(diagnostics.is_empty())
  let ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    @seam.SyntaxNode::from_cst(cst),
    diagnostics,
  )
  let actual = @markdown.experimental_markdown_ir_to_commonmark_html(ir)
  guard actual == expected_html else {
    fail(
      "CommonMark list regression " +
      example.to_string() +
      "\nexpected: " +
      @debug.to_string(expected_html) +
      "\nactual:   " +
      @debug.to_string(actual),
    )
  }
}

///|
test "CommonMark list regressions 254 280 286 287 288 290" {
  let cases : Array[(Int32, String, String)] = [
    (
      254,
      "1.  A paragraph\n" +
      "    with two lines.\n" +
      "\n" +
      "        indented code\n" +
      "\n" +
      "    > A block quote.\n",
      "<ol>\n<li>\n<p>A paragraph\nwith two lines.</p>\n" +
      "<pre><code>indented code\n</code></pre>\n" +
      "<blockquote>\n<p>A block quote.</p>\n</blockquote>\n" +
      "</li>\n</ol>\n",
    ),
    (280, "-\n\n  foo\n", "<ul>\n<li></li>\n</ul>\n<p>foo</p>\n"),
    (
      286,
      " 1.  A paragraph\n" +
      "     with two lines.\n" +
      "\n" +
      "         indented code\n" +
      "\n" +
      "     > A block quote.\n",
      "<ol>\n<li>\n<p>A paragraph\nwith two lines.</p>\n" +
      "<pre><code>indented code\n</code></pre>\n" +
      "<blockquote>\n<p>A block quote.</p>\n</blockquote>\n" +
      "</li>\n</ol>\n",
    ),
    (
      287,
      "  1.  A paragraph\n" +
      "      with two lines.\n" +
      "\n" +
      "          indented code\n" +
      "\n" +
      "      > A block quote.\n",
      "<ol>\n<li>\n<p>A paragraph\nwith two lines.</p>\n" +
      "<pre><code>indented code\n</code></pre>\n" +
      "<blockquote>\n<p>A block quote.</p>\n</blockquote>\n" +
      "</li>\n</ol>\n",
    ),
    (
      288,
      "   1.  A paragraph\n" +
      "       with two lines.\n" +
      "\n" +
      "           indented code\n" +
      "\n" +
      "       > A block quote.\n",
      "<ol>\n<li>\n<p>A paragraph\nwith two lines.</p>\n" +
      "<pre><code>indented code\n</code></pre>\n" +
      "<blockquote>\n<p>A block quote.</p>\n</blockquote>\n" +
      "</li>\n</ol>\n",
    ),
    (
      290,
      "  1.  A paragraph\n" +
      "with two lines.\n" +
      "\n" +
      "          indented code\n" +
      "\n" +
      "      > A block quote.\n",
      "<ol>\n<li>\n<p>A paragraph\nwith two lines.</p>\n" +
      "<pre><code>indented code\n</code></pre>\n" +
      "<blockquote>\n<p>A block quote.</p>\n</blockquote>\n" +
      "</li>\n</ol>\n",
    ),
  ]
  for case in cases {
    let (example, source, expected_html) = case
    assert_commonmark_list_regression(example, source, expected_html)
  }
}

///|
test "CommonMark list regressions: structural first children keep continuation" {
  let cases : Array[(Int32, String, String)] = [
    (
      39401, "- > a\n\n  b\n", "<ul>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n<p>b</p>\n</li>\n</ul>\n",
    ),
    (
      39402, "- - a\n\n  b\n", "<ul>\n<li>\n<ul>\n<li>a</li>\n</ul>\n<p>b</p>\n</li>\n</ul>\n",
    ),
    (
      39403, "- # a\n\n  b\n", "<ul>\n<li>\n<h1>a</h1>\n<p>b</p>\n</li>\n</ul>\n",
    ),
    (
      39404, "- 1. a\n\n  b\n", "<ul>\n<li>\n<ol>\n<li>a</li>\n</ol>\n<p>b</p>\n</li>\n</ul>\n",
    ),
    (
      39405, "  - - foo\n- bar\n", "<ul>\n<li>\n<ul>\n<li>foo</li>\n</ul>\n</li>\n<li>bar</li>\n</ul>\n",
    ),
    (
      39406, "- a\n\n  [ref]: /url\n\n  [x][ref]\n", "<ul>\n<li>\n<p>a</p>\n<p><a href=\"/url\">x</a></p>\n</li>\n</ul>\n",
    ),
    (
      39407, "- a\n\n  >\n\n  b\n", "<ul>\n<li>a</li>\n</ul>\n<blockquote>\n</blockquote>\n<p>b</p>\n",
    ),
  ]
  for case in cases {
    let (example, source, expected_html) = case
    assert_commonmark_list_regression(example, source, expected_html)
  }
}

///|
test "CommonMark list regressions: lone bullet after a marker is an empty nested item" {
  let nested_empty = "<ul>\n<li>\n<ul>\n<li></li>\n</ul>\n</li>\n</ul>\n"
  let cases : Array[(Int32, String, String)] = [
    (39501, "- *\n", nested_empty),
    (39502, "* -\n", nested_empty),
    (39503, "- +", nested_empty),
    (39504, "> - *\n", "<blockquote>\n" + nested_empty + "</blockquote>\n"),
    (39505, "1. *\n", "<ol>\n<li>\n<ul>\n<li></li>\n</ul>\n</li>\n</ol>\n"),
    (
      39506, "- - *\n", "<ul>\n<li>\n<ul>\n<li>\n<ul>\n<li></li>\n</ul>\n</li>\n</ul>\n</li>\n</ul>\n",
    ),
    (39507, "-  *\n", nested_empty),
    (39508, "-\t *\n", nested_empty),
    (39509, "-    *\n", nested_empty),
    (
      39510, "-     *\n", "<ul>\n<li>\n<pre><code>*\n</code></pre>\n</li>\n</ul>\n",
    ),
    (39511, "1.  *\n", "<ol>\n<li>\n<ul>\n<li></li>\n</ul>\n</li>\n</ol>\n"),
    (39512, "-  -\n", nested_empty),
    (39513, "-  +", nested_empty),
    (39514, "-  +1\n", "<ul>\n<li>+1</li>\n</ul>\n"),
    (
      39515, "-     -\n", "<ul>\n<li>\n<pre><code>-\n</code></pre>\n</li>\n</ul>\n",
    ),
  ]
  for case in cases {
    let (example, source, expected_html) = case
    assert_commonmark_list_regression(example, source, expected_html)
  }
  // Typing the second marker is the editor path that reached the loop.
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-lone-nested-bullet"),
    "lone bullet typed after list marker",
    "- \n",
    TestEdit::new(2, 0, 1),
    "- *\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-padded-nested-bullet"),
    "extra padding turns a nested list into indented code",
    "-    *\n",
    TestEdit::new(4, 0, 1),
    "-     *\n",
  )
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-padded-plus-bullet"),
    "deleting text turns a literal plus into a nested marker",
    "-  +1\n",
    TestEdit::new(4, 1, 0),
    "-  +\n",
  )
}

///|
test "CommonMark list regressions: padded first child blocks stay in the item" {
  let cases : Array[(Int32, String, String)] = [
    (
      39601, "-  > a\n", "<ul>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n</li>\n</ul>\n",
    ),
    (
      39602, "-\t> a\n", "<ul>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n</li>\n</ul>\n",
    ),
    (
      39603, "1.  > a\n", "<ol>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n</li>\n</ol>\n",
    ),
    (
      39604, "- *  > a\n", "<ul>\n<li>\n<ul>\n<li>\n<blockquote>\n<p>a</p>\n</blockquote>\n</li>\n</ul>\n</li>\n</ul>\n",
    ),
    (
      39605, "+ *  > \n", "<ul>\n<li>\n<ul>\n<li>\n<blockquote>\n</blockquote>\n</li>\n</ul>\n</li>\n</ul>\n",
    ),
    (
      39606, "-   > \n", "<ul>\n<li>\n<blockquote>\n</blockquote>\n</li>\n</ul>\n",
    ),
    (39607, "-  # a\n", "<ul>\n<li>\n<h1>a</h1>\n</li>\n</ul>\n"),
    (39608, "-  #a\n", "<ul>\n<li>#a</li>\n</ul>\n"),
    (39609, "-  ######## a\n", "<ul>\n<li>######## a</li>\n</ul>\n"),
    (39610, "-  1. a\n", "<ul>\n<li>\n<ol>\n<li>a</li>\n</ol>\n</li>\n</ul>\n"),
    (
      39611, "-  10) a\n", "<ul>\n<li>\n<ol start=\"10\">\n<li>a</li>\n</ol>\n</li>\n</ul>\n",
    ),
    (39612, "-  1.a\n", "<ul>\n<li>1.a</li>\n</ul>\n"),
    (
      39613, "-  ```\n   x\n   ```\n", "<ul>\n<li>\n<pre><code>x\n</code></pre>\n</li>\n</ul>\n",
    ),
    (
      39614, "-  ~~~\n   x\n", "<ul>\n<li>\n<pre><code>x\n</code></pre>\n</li>\n</ul>\n",
    ),
    (
      39615, "-  <div>\nx\n", "<ul>\n<li>\n&lt;div&gt;\n</li>\n</ul>\n<p>x</p>\n",
    ),
    (39616, "-  <span>x\n", "<ul>\n<li>&lt;span&gt;x</li>\n</ul>\n"),
    (
      39617, "-     > a\n", "<ul>\n<li>\n<pre><code>&gt; a\n</code></pre>\n</li>\n</ul>\n",
    ),
    (
      39618, "-  >\n  b\n", "<ul>\n<li>\n<blockquote>\n</blockquote>\n</li>\n</ul>\n<p>b</p>\n",
    ),
    (39619, "- a  > b\n", "<ul>\n<li>a  &gt; b</li>\n</ul>\n"),
    (
      39620, "-  > a\n   b\n", "<ul>\n<li>\n<blockquote>\n<p>a\nb</p>\n</blockquote>\n</li>\n</ul>\n",
    ),
  ]
  for case in cases {
    let (example, source, expected_html) = case
    assert_commonmark_list_regression(example, source, expected_html)
  }
  // Editing the nested bullet into text used to keep a root-level quote.
  assert_markdown_incremental_edit_matches_full_parse(
    @diagnostic.SourceId("markdown-padded-quote-after-nested-bullet"),
    "nested bullet before a padded quote becomes text",
    "+ *  > ",
    TestEdit::new(2, 1, 1),
    "+ i  > ",
  )
}

///|
test "CommonMark list regressions: indented markers continue a paragraph as text" {
  // Four or more columns cannot interrupt a paragraph, so every marker on
  // the continuation line, not only the first, stays paragraph text.
  let cases : Array[(Int32, String, String)] = [
    (39701, "=\n    + - \n", "<p>=\n+ -</p>\n"),
    (39702, "x  \n\t+  - x\n", "<p>x<br />\n+  - x</p>\n"),
    (39703, "ab\n    + > x\n", "<p>ab\n+ &gt; x</p>\n"),
    (39704, "ab\n    1. - x\n", "<p>ab\n1. - x</p>\n"),
    (39705, "ab\n    > q\n", "<p>ab\n&gt; q</p>\n"),
    (39706, "ab\n    > - q\n", "<p>ab\n&gt; - q</p>\n"),
    (39707, "ab\n\t<div>\n", "<p>ab\n&lt;div&gt;</p>\n"),
    (39708, "ab\n    <span>\n", "<p>ab\n&lt;span&gt;</p>\n"),
    (39709, "ab\n  > q\n", "<p>ab</p>\n<blockquote>\n<p>q</p>\n</blockquote>\n"),
  ]
  for case in cases {
    let (example, source, expected_html) = case
    assert_commonmark_list_regression(example, source, expected_html)
  }
}
