///|
fn link_delimiter_boundary_ir(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @ir.Node raise {
  let (cst, diagnostics) = @cst.parse(source_id, source)
  assert_eq(diagnostics.length(), 0)
  @ir.from_syntax(source_id, @seam.SyntaxNode(cst), diagnostics~)
}

///|
fn link_delimiter_boundary_commonmark_html(ir : @ir.Node) -> String {
  @ir.to_html_checked(ir, Passthrough) catch {
    _ => abort("Passthrough raw HTML policy rejected link delimiter IR")
  }
}

///|
fn assert_link_delimiter_boundary_has_no_raw_or_recovered(
  node : @ir.Node,
) -> Unit raise {
  assert_false(ir_is_raw(node))
  assert_false(ir_is_recovered(node))
  for child in node.children() {
    assert_link_delimiter_boundary_has_no_raw_or_recovered(child)
  }
}

///|
fn assert_link_delimiter_boundary_official_case(
  example : Int32,
  source : String,
  expected_html : String,
) -> Unit raise {
  let source_id = @diagnostic.SourceId(
    "markdown-link-delimiter-boundary-official-" + example.to_string(),
  )
  let ir = link_delimiter_boundary_ir(source_id, source)
  assert_link_delimiter_boundary_has_no_raw_or_recovered(ir)
  assert_eq(link_delimiter_boundary_commonmark_html(ir), expected_html)
}

///|
test "link delimiter boundaries: Issue 827 official CommonMark cases" {
  // This is the bounded Issue #827 slice. The full-corpus audit remains the
  // exhaustive CommonMark fixture suite.
  let cases : Array[(Int32, String, String)] = [
    (490, "[link](foo\nbar)\n", "<p>[link](foo\nbar)</p>\n"),
    (491, "[link](<foo\nbar>)\n", "<p>[link](<foo\nbar>)</p>\n"),
    (492, "[a](<b)c>)\n", "<p><a href=\"b)c\">a</a></p>\n"),
    (
      494, "[a](<b)c\n[a](<b)c>\n[a](<b>c)\n", "<p>[a](&lt;b)c\n[a](&lt;b)c&gt;\n[a](<b>c)</p>\n",
    ),
    (497, "[link](foo(and(bar))\n", "<p>[link](foo(and(bar))</p>\n"),
    (
      499, "[link](<foo(and(bar)>)\n", "<p><a href=\"foo(and(bar)\">link</a></p>\n",
    ),
    (
      510, "[link](   /uri\n  \"title\"  )\n", "<p><a href=\"/uri\" title=\"title\">link</a></p>\n",
    ),
    (511, "[link] (/uri)\n", "<p>[link] (/uri)</p>\n"),
    (513, "[link] bar](/uri)\n", "<p>[link] bar](/uri)</p>\n"),
    (
      517, "[![moon](moon.jpg)](/uri)\n", "<p><a href=\"/uri\"><img src=\"moon.jpg\" alt=\"moon\" /></a></p>\n",
    ),
    (
      518, "[foo [bar](/uri)](/uri)\n", "<p>[foo <a href=\"/uri\">bar</a>](/uri)</p>\n",
    ),
    (
      519, "[foo *[bar [baz](/uri)](/uri)*](/uri)\n", "<p>[foo <em>[bar <a href=\"/uri\">baz</a>](/uri)</em>](/uri)</p>\n",
    ),
    (
      520, "![[[foo](uri1)](uri2)](uri3)\n", "<p><img src=\"uri3\" alt=\"[foo](uri2)\" /></p>\n",
    ),
    (523, "*foo [bar* baz]\n", "<p><em>foo [bar</em> baz]</p>\n"),
    (
      531, "[![moon](moon.jpg)][ref]\n\n[ref]: /uri\n", "<p><a href=\"/uri\"><img src=\"moon.jpg\" alt=\"moon\" /></a></p>\n",
    ),
    (
      532, "[foo [bar](/uri)][ref]\n\n[ref]: /uri\n", "<p>[foo <a href=\"/uri\">bar</a>]<a href=\"/uri\">ref</a></p>\n",
    ),
    (
      533, "[foo *bar [baz][ref]*][ref]\n\n[ref]: /uri\n", "<p>[foo <em>bar <a href=\"/uri\">baz</a></em>]<a href=\"/uri\">ref</a></p>\n",
    ),
    (
      547, "[foo][ref[bar]]\n\n[ref[bar]]: /uri\n", "<p>[foo][ref[bar]]</p>\n<p>[ref[bar]]: /uri</p>\n",
    ),
    (
      548, "[[[foo]]]\n\n[[[foo]]]: /url\n", "<p>[[[foo]]]</p>\n<p>[[[foo]]]: /url</p>\n",
    ),
    (
      559, "[[*foo* bar]]\n\n[*foo* bar]: /url \"title\"\n", "<p>[<a href=\"/url\" title=\"title\"><em>foo</em> bar</a>]</p>\n",
    ),
    (564, "[foo*]: /url\n\n*[foo*]\n", "<p>*<a href=\"/url\">foo*</a></p>\n"),
    (
      568, "[foo](not a link)\n\n[foo]: /url1\n", "<p><a href=\"/url1\">foo</a>(not a link)</p>\n",
    ),
    (
      569, "[foo][bar][baz]\n\n[baz]: /url\n", "<p>[foo]<a href=\"/url\">bar</a></p>\n",
    ),
    (
      571, "[foo][bar][baz]\n\n[baz]: /url1\n[foo]: /url2\n", "<p>[foo]<a href=\"/url1\">bar</a></p>\n",
    ),
  ]
  assert_eq(cases.length(), 24)
  for link_case in cases {
    let (example, source, expected_html) = link_case
    assert_link_delimiter_boundary_official_case(example, source, expected_html)
  }
}

///|
fn assert_link_delimiter_boundary_incremental_parity(
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
  expected_html : String,
) -> Unit raise {
  let source_id = @diagnostic.SourceId(
    "markdown-link-delimiter-boundary-" + label,
  )
  ignore(
    markdown_incremental_edit_reuse_count(
      source_id, label, source, edit, updated,
    ),
  )
  let incremental = @loom.Parser(source, @cst.language, source_id~)
  apply_test_edit(incremental, edit, updated)
  let fresh = @loom.Parser(updated, @cst.language, source_id~)
  let incremental_syntax = incremental.snapshot().syntax
  let fresh_syntax = fresh.snapshot().syntax
  let incremental_diagnostics = incremental.snapshot().diagnostics
  let fresh_diagnostics = fresh.snapshot().diagnostics
  assert_eq(incremental_diagnostics, fresh_diagnostics)
  assert_eq(incremental_diagnostics.length(), 0)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  let incremental_ir = @ir.from_syntax(
    source_id,
    incremental_syntax,
    diagnostics=incremental_diagnostics,
  )
  let fresh_ir = @ir.from_syntax(
    source_id,
    fresh_syntax,
    diagnostics=fresh_diagnostics,
  )
  // MarkdownIR equality includes every node origin, so this checks source
  // origin parity as well as tree shape and values.
  assert_eq(incremental_ir, fresh_ir)
  assert_link_delimiter_boundary_has_no_raw_or_recovered(incremental_ir)
  assert_eq(@roles.project(incremental_syntax), @roles.project(fresh_syntax))
  assert_eq(@ir.to_mdast_json(incremental_ir), @ir.to_mdast_json(fresh_ir))
  assert_eq(
    link_delimiter_boundary_commonmark_html(incremental_ir),
    expected_html,
  )
}

///|
test "link delimiter boundaries: requested incremental forms match fresh origins" {
  let angle_prefix = "[a](<b)c>"
  let title_prefix = "[link](   /uri\n  \"title\"  "
  let outer_prefix = "[foo [bar](/uri)](/uri"
  let full_prefix = "[foo][bar"
  let collapsed_label_start = "[foo][".length()
  let shortcut_prefix = "[foo]"
  let cases : Array[(String, String, TestEdit, String, String)] = [
    (
      "complete-angle-destination",
      angle_prefix + "\n",
      TestEdit::insert(angle_prefix.length(), 1),
      angle_prefix + ")\n",
      "<p><a href=\"b)c\">a</a></p>\n",
    ),
    (
      "complete-multiline-title",
      title_prefix + "\n",
      TestEdit::insert(title_prefix.length(), 1),
      title_prefix + ")\n",
      "<p><a href=\"/uri\" title=\"title\">link</a></p>\n",
    ),
    (
      "complete-disallowed-nested-link",
      outer_prefix + "\n",
      TestEdit::insert(outer_prefix.length(), 1),
      outer_prefix + ")\n",
      "<p>[foo <a href=\"/uri\">bar</a>](/uri)</p>\n",
    ),
    (
      "complete-full-reference",
      full_prefix + "\n\n[bar]: /url\n",
      TestEdit::insert(full_prefix.length(), 1),
      full_prefix + "]\n\n[bar]: /url\n",
      "<p><a href=\"/url\">foo</a></p>\n",
    ),
    (
      "full-to-collapsed-reference",
      "[foo][x]\n\n[foo]: /url\n",
      TestEdit::delete(collapsed_label_start, collapsed_label_start + 1),
      "[foo][]\n\n[foo]: /url\n",
      "<p><a href=\"/url\">foo</a></p>\n",
    ),
    (
      "complete-shortcut-reference",
      shortcut_prefix + "x\n\n[foo]: /url\n",
      TestEdit::delete(shortcut_prefix.length(), shortcut_prefix.length() + 1),
      shortcut_prefix + "\n\n[foo]: /url\n",
      "<p><a href=\"/url\">foo</a></p>\n",
    ),
    (
      "link-to-image",
      "[moon](moon.jpg)\n",
      TestEdit::insert(0, 1),
      "![moon](moon.jpg)\n",
      "<p><img src=\"moon.jpg\" alt=\"moon\" /></p>\n",
    ),
  ]
  for incremental_case in cases {
    let (label, source, edit, updated, expected_html) = incremental_case
    assert_link_delimiter_boundary_incremental_parity(
      label, source, edit, updated, expected_html,
    )
  }
}

///|
test "link delimiter boundaries: long mixed delimiter input completes structurally" {
  let repetitions = 128
  let source_fragment = "[x](<a(b)c>) \\[literal\\] (paren) `code [ ] ( )` "
  let html_fragment = "<a href=\"a(b)c\">x</a> [literal] (paren) <code>code [ ] ( )</code> "
  let final_html_fragment = "<a href=\"a(b)c\">x</a> [literal] (paren) <code>code [ ] ( )</code>"
  let source = source_fragment.repeat(repetitions) + "\n"
  let expected_html = "<p>" +
    html_fragment.repeat(repetitions - 1) +
    final_html_fragment +
    "</p>\n"
  let ir = link_delimiter_boundary_ir(
    @diagnostic.SourceId("markdown-link-delimiter-boundary-long-mixed"),
    source,
  )
  assert_link_delimiter_boundary_has_no_raw_or_recovered(ir)
  assert_eq(link_delimiter_boundary_commonmark_html(ir), expected_html)
}

///|
/// A line break in link text used to vanish, and joined the words around it.
test "link text keeps its line breaks" {
  for
    case in [
      (
        "See [the\n  guide](u) now", "<p>See <a href=\"u\">the\nguide</a> now</p>\n",
      ),
      ("[a\nb](c)", "<p><a href=\"c\">a\nb</a></p>\n"),
      ("![a\n b](c)", "<p><img src=\"c\" alt=\"a\nb\" /></p>\n"),
      (
        "> see [foo\n>  bar](u)", "<blockquote>\n<p>see <a href=\"u\">foo\nbar</a></p>\n</blockquote>\n",
      ),
      ("[a  \nb](c)", "<p><a href=\"c\">a<br />\nb</a></p>\n"),
      ("[*a*\n b][r]\n\n[r]: u", "<p><a href=\"u\"><em>a</em>\nb</a></p>\n"),
      ("[[a\nb](c)](d)", "<p>[<a href=\"c\">a\nb</a>](d)</p>\n"),
      ("[a\n](b)", "<p><a href=\"b\">a\n</a></p>\n"),
      ("[a\\>b](c)", "<p><a href=\"c\">a&gt;b</a></p>\n"),
    ] {
    let (source, html) = case
    assert_eq(block_quote_html(source), html)
  }
}
