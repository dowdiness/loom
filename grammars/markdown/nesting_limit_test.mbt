///|
/// Each construct that can hold itself, nested deeper than the call stack is.
/// The inline sources are shorter because their analysis is quadratic in depth.
fn deeply_nested() -> Array[(String, String)] {
  let blocks = 20000
  let inlines = 1500
  let indented = StringBuilder()
  for level in 0..<600 {
    indented.write_string("  ".repeat(level) + "- a\n")
  }
  [
    ("quotes", ">".repeat(blocks) + " a\n"),
    ("lists", "- ".repeat(blocks) + "a\n"),
    ("quoted lists", "> - ".repeat(blocks) + "a\n"),
    ("lists by indentation", indented.to_string()),
    (
      "emphasis",
      "*a **b ".repeat(inlines) + "c" + " b** a*".repeat(inlines) + "\n",
    ),
    ("links", "[".repeat(inlines) + "a" + "](u)".repeat(inlines) + "\n"),
    (
      "reference links",
      "[".repeat(blocks) + "a" + "][x]".repeat(blocks) + "\n\n[x]: /u\n",
    ),
    (
      "reference images",
      "![".repeat(inlines) + "a" + "][x]".repeat(inlines) + "\n\n[x]: /u\n",
    ),
  ]
}

///|
/// Parsing, rendering and conversion each recurse into the tree, so each of them
/// has to survive (#1093).
test "deeply nested documents do not overflow the call stack" {
  for case in deeply_nested() {
    let (label, source) = case
    let document = @markdown.parse(source)
    assert_eq(document.source(), source)
    assert_true(
      document
      .diagnostics()
      .items()
      .any(d => d.message == "Maximum Markdown nesting depth exceeded"),
      msg=label,
    )
    assert_true(document.html().length() > 0)
    ignore(document.to_mdast_json().stringify())
    ignore(document.preserve_rewrite())
    let parser = @markdown.IncrementalParser(source)
    parser.apply_changes(
      @text_change.ChangeSet::replace(
        old_length=source.length(),
        start=0,
        end=0,
        text="> ",
      ),
    )
    assert_eq(
      parser.snapshot().html(),
      @markdown.parse("> " + source).html(),
      msg=label,
    )
  }
}

///|
test "256 quotes and 128 lists nest, and the next one is text" {
  let source_id = @diagnostic.SourceId("markdown-nesting-boundary")
  for
    case in [
      (">", 256, "<blockquote>", "<p>&gt;a</p>"),
      ("- ", 128, "<li>", "<li>- a</li>"),
    ] {
    let (marker, limit, tag, text) = case
    let source = marker.repeat(limit) + "a"
    let (cst, diagnostics) = @cst.parse(source_id, source)
    assert_true(diagnostics.is_empty())
    let html = @ir.to_html(@ir.from_cst(source_id, cst, source))
    assert_eq(html.split(tag).count(), limit + 1)
    let source = marker.repeat(limit + 1) + "a"
    let (cst, diagnostics) = @cst.parse(source_id, source)
    inspect(diagnostics.items().length(), content="1")
    let html = @ir.to_html(@ir.from_cst(source_id, cst, source))
    assert_eq(html.split(tag).count(), limit + 1)
    assert_true(html.contains(text), msg=html)
  }
}

///|
/// The brackets of a declined span must not turn into reference links.
test "a span past the limit is text throughout" {
  let source_id = @diagnostic.SourceId("markdown-nesting-literal")
  for
    case in [
      (256, "[x](u)", "[x](u)"),
      (256, "*[x] `[x]` <a href='[x]'>*", "*[x] `[x]` &lt;a href='[x]'&gt;*"),
      (256, "*a\n[\nx\n]*", "*a\n[\nx\n]*"),
      (254, "*b [x](u)*", "<em>b [x](u)</em>"),
    ] {
    let (quotes, inline, expected) = case
    let source = ">".repeat(quotes) + inline + "\n\n[x]: /ref\n"
    let (cst, _) = @cst.parse(source_id, source)
    let html = @ir.to_html(@ir.from_cst(source_id, cst, source))
    assert_true(
      html.contains("<p>\{expected}</p>"),
      msg=html[quotes * 13:].to_owned(),
    )
  }
}
