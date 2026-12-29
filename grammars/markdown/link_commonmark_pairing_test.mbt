///|
/// Expected output comes from commonmark.js 0.31.2 (#1080).
test "brackets pair the CommonMark way" {
  let docs = "\n\n[docs]: /docs\n[guide]: /guide\n"
  for
    case in [
      ("a[i][j](/u)", "a[i]<a href=\"/u\">j</a>"),
      ("[[docs]](/u)" + docs, "[<a href=\"/docs\">docs</a>](/u)"),
      ("(see [a](b [c](/u))", "(see [a](b <a href=\"/u\">c</a>)"),
      (
        "[docs]( [guide]" + docs,
        "<a href=\"/docs\">docs</a>( <a href=\"/guide\">guide</a>",
      ),
      ("[<img alt=\"a]b\">](/u)", "<a href=\"/u\"><img alt=\"a]b\"></a>"),
      ("[todo][<b title=\"a]\">x</b>]", "[todo][<b title=\"a]\">x</b>]"),
      ("[x][`a]`]", "[x][<code>a]</code>]"),
      // An escaped `!` does not make the link inside an image.
      ("[\\![a](b)](c)", "[!<a href=\"b\">a</a>](c)"),
    ] {
    let (source, html) = case
    assert_eq(
      @ir.to_html_checked(@markdown.parse(source).root(), Passthrough),
      "<p>\{html}</p>\n",
    )
  }
}

///|
test "a label can cross the lines of a quote" {
  assert_eq(
    @markdown.parse("> [a\n> b]\n\n[a b]: /u\n").html(),
    "<blockquote>\n<p><a href=\"/u\">a\nb</a></p>\n</blockquote>\n",
  )
  assert_eq(
    @markdown.parse("> [a](/u\n> 't')\n").html(),
    "<blockquote>\n<p><a href=\"/u\" title=\"t\">a</a></p>\n</blockquote>\n",
  )
}

///|
/// Only what the parser read as a quote marker is left out of a label or target.
test "a `>` at the start of a line stays part of a link" {
  for
    case in [
      ("[a\n     > b]\n\n[a b]: /u", "<p>[a\n&gt; b]</p>\n"),
      ("[a\n     > b]\n\n[a > b]: /u", "<p><a href=\"/u\">a\n&gt; b</a></p>\n"),
      ("[x](\n     >y)", "<p><a href=\"%3Ey\">x</a></p>\n"),
      (
        "> [a](/u\n>      > \"t\")", "<blockquote>\n<p>[a](/u\n&gt; &quot;t&quot;)</p>\n</blockquote>\n",
      ),
      // This is no definition, but an ordinary paragraph.
      (
        "[foo]: <bar>x [r]\n\n[r]: /u", "<p>[foo]: <bar>x <a href=\"/u\">r</a></p>\n",
      ),
    ] {
    let (source, html) = case
    assert_eq(@markdown.parse(source).html_checked(Passthrough), html)
  }
}

///|
test "a lone surrogate does not end a reference label" {
  let half = "😀".unsafe_view(start=1, end=2).to_owned()
  assert_false(
    @markdown.parse("[r][\{half}]\n\n[r]: /u\n").html().contains("<a"),
  )
}

///|
/// Doubled with every level (#1143); this depth would never finish.
test "undefined references cost no more when nested" {
  for closer in ["][nope]", "][]", "](<a b)", "]"] {
    let source = "![".repeat(2000) + "a" + closer.repeat(2000)
    assert_eq(@markdown.parse(source).source(), source)
  }
}

///|
fn reuse_after(
  source : String,
  start : Int32,
  end : Int32,
  text : String,
) -> Int32 raise {
  let parser = @loom.Parser(source, @cst.language)
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start~,
    end~,
    text~,
  )
  parser.apply_changes(changes).reuse_count
}

///|
test "a definition edit parses only the blocks that looked it up" {
  let blocks = "one [a]\n\ntwo [b]\n\nthree [a][]\n\nfour (no link)\n\n"
  let defined = blocks + "[a]: /a\n"
  // `one` and `three` asked for `a`; `two`, `four` and the definitions did not.
  let end = blocks.length()
  assert_eq(reuse_after(blocks + "x\n", end, end, "[a]: /a\n\n"), 3)
  assert_eq(reuse_after(defined, end, defined.length(), ""), 2)
  // Only the target changes: no block's reading depends on it.
  assert_eq(reuse_after(defined, end + 5, end + 7, "/other"), 4)
}

///|
/// Edits that add, drop and rename definitions behind and in front of their
/// references, compared with a full parse after each one.
test "random edits around definitions match a full parse" {
  let pool = [
    "[a]", "[b]", "[a][b]", "![a][]", "[a", "]", "\n[a]: /a\n", "\n\n[b]: /b\n\n",
    "[c]: /c 't'\n", "\n\n", "\n", "> ", "- ", "`", "*", "**", "<b>", "(", "](/u)",
    ":", "\\", "    ", "x ",
  ]
  let mut seed = 20U
  let next = (bound : Int32) => {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 12) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
  for _ in 0..<400 {
    let mut source = ""
    for _ in 0..<(3 + next(25)) {
      source += pool[next(pool.length())]
    }
    let parser = @loom.Parser(source, @cst.language)
    let documents = @markdown.IncrementalParser(source)
    for _ in 0..<8 {
      let start = next(source.length() + 1)
      let end = (start + next(6)).min(source.length())
      let text = if next(3) == 0 { "" } else { pool[next(pool.length())] }
      let changes = @text_change.ChangeSet::replace(
        old_length=source.length(),
        start~,
        end~,
        text~,
      )
      let snapshot = parser.apply_changes(changes)
      source = snapshot.source
      let full = @loom.Parser(source, @cst.language).snapshot()
      let once = @cst.language.parse_once(source)
      assert_true(snapshot.syntax == full.syntax, msg=@debug.to_string(source))
      assert_true(once.syntax == full.syntax, msg=@debug.to_string(source))
      assert_eq(snapshot.diagnostics, full.diagnostics)
      documents.apply_changes(changes)
      assert_true(
        documents.snapshot().root() == @markdown.parse(source).root(),
        msg=@debug.to_string(source),
      )
    }
  }
}

///|
fn ir_height(node : @ir.Node) -> Int32 {
  1 +
  node
  .children()
  .iter()
  .fold(init=0, (height, child) => height.max(ir_height(child)))
}

///|
/// Links do not nest, so only image and emphasis nesting reaches the limit.
test "deeply nested brackets survive a parse, an edit and lowering" {
  for case in deeply_nested()[4:] {
    let (label, source) = case
    let parser = @markdown.IncrementalParser(source)
    parser.apply_changes(
      @text_change.ChangeSet::insert(
        old_length=source.length(),
        at=0,
        text="> ",
      ),
    )
    let document = parser.snapshot()
    assert_true(ir_height(document.root()) <= 260, msg=label)
    assert_eq(document.html(), @markdown.parse("> " + source).html(), msg=label)
  }
}
