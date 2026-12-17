///|
fn markdown_node_test_first_inline(
  source : String,
) -> @markdown.Node raise Failure {
  let root = @markdown.parse(source).root()
  guard root.children() is [block, ..] else { fail("expected one block") }
  guard block.children() is [inline, ..] else {
    fail("expected one inline node")
  }
  inline
}

///|
test "MarkdownNode preserves link reference forms" {
  let cases = [
    ("[foo](/url)\n", @ir.LinkReferenceForm::Inline),
    ("[foo][bar]\n\n[bar]: /url\n", @ir.LinkReferenceForm::FullReference),
    ("[foo][]\n\n[foo]: /url\n", @ir.LinkReferenceForm::CollapsedReference),
    ("[foo]\n\n[foo]: /url\n", @ir.LinkReferenceForm::ShortcutReference),
  ]
  cases.each(case => {
    let (source, expected) = case
    match markdown_node_test_first_inline(source).view() {
      Link(destination="/url", surface~, ..) =>
        assert_eq(surface.form, expected)
      other => fail("expected link, got " + @debug.to_string(other))
    }
  })
}

///|
test "MarkdownNode preserves image reference forms" {
  let cases = [
    ("![foo](/image)\n", @ir.LinkReferenceForm::Inline),
    ("![foo][bar]\n\n[bar]: /image\n", @ir.LinkReferenceForm::FullReference),
    ("![foo][]\n\n[foo]: /image\n", @ir.LinkReferenceForm::CollapsedReference),
    ("![foo]\n\n[foo]: /image\n", @ir.LinkReferenceForm::ShortcutReference),
  ]
  cases.each(case => {
    let (source, expected) = case
    match markdown_node_test_first_inline(source).view() {
      Image(destination="/image", surface~, ..) =>
        assert_eq(surface.form, expected)
      other => fail("expected image, got " + @debug.to_string(other))
    }
  })
}

///|
test "MarkdownNode preserves autolink hard-break and task metadata" {
  match markdown_node_test_first_inline("<https://example.test>\n").view() {
    Autolink(kind=Uri, display="https://example.test", ..) => ()
    other => fail("expected URI autolink, got " + @debug.to_string(other))
  }
  let paragraph = @markdown.parse("a  \nb\\\nc\n").root().children()[0]
  let forms = paragraph
    .children()
    .filter_map(node => {
      match node.view() {
        HardBreak(surface~) => Some(surface)
        _ => None
      }
    })
  assert_eq(forms, [TrailingSpaces(2), Backslash])
  let item = @markdown.parse(
      "- [x] task\n",
      extensions=@ir.Extensions::task_list(),
    )
    .root()
    .children()[0].children()[0]
  match item.view() {
    ListItem(task=Some({ checked: true, .. }), ..) => ()
    other => fail("expected checked task item, got " + @debug.to_string(other))
  }
}

///|
test "MarkdownNode remains valid after its document goes out of scope" {
  let root = {
    let document = @markdown.parse("detached\n")
    document.root()
  }
  assert_true(root.view() is Document)
  match root.children()[0].children()[0].view() {
    Text(value="detached") => ()
    other => fail("expected detached text, got " + @debug.to_string(other))
  }
}

///|
test "root package exposes html_checked, Node::origin, and list markers" {
  let doc = @markdown.parse("<span>hi</span>\n")
  assert_eq(doc.html(), "<p>&lt;span&gt;hi&lt;/span&gt;</p>\n")
  assert_eq(doc.html_checked(@markdown.RawHtmlPolicy::Omit), "<p>hi</p>\n")
  assert_eq(
    doc.html_checked(@markdown.RawHtmlPolicy::Passthrough),
    "<p><span>hi</span></p>\n",
  )
  let rejected : Result[String, @markdown.HtmlRenderError] = Ok(
    doc.html_checked(@markdown.RawHtmlPolicy::Reject),
  ) catch {
    err => Err(err)
  }
  assert_true(rejected is Err(@markdown.HtmlRenderError::RawHtmlRejected(_, _)))
  let list_doc = @markdown.parse("- a\n\n1. b\n")
  let blocks = list_doc.root().children()
  assert_eq(blocks[0].origin().start, 0)
  match blocks[0].view() {
    UnorderedList(marker=Some(@markdown.UnorderedListMarker::Dash), ..) => ()
    other => fail("expected dash list, got " + @debug.to_string(other))
  }
  match blocks[1].view() {
    OrderedList(marker=Some(marker), ..) => {
      assert_eq(marker.start(), 1)
      assert_eq(marker.delimiter(), @markdown.OrderedListDelimiter::Period)
    }
    other => fail("expected ordered list, got " + @debug.to_string(other))
  }
}
