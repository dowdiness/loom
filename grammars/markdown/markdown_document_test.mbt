///|
fn markdown_document_test_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @loom.Parser {
  @loom.Parser(source, @cst.language, source_id~)
}

///|
fn markdown_document_test_find_heading(
  node : @markdown.Node,
) -> @markdown.Node? {
  match node.view() {
    Heading(..) => Some(node)
    _ => {
      for child in node.children() {
        match markdown_document_test_find_heading(child) {
          Some(found) => return Some(found)
          None => continue
        }
      }
      None
    }
  }
}

///|
fn markdown_document_test_find_link(node : @markdown.Node) -> @markdown.Node? {
  match node.view() {
    Link(..) => Some(node)
    _ => {
      for child in node.children() {
        match markdown_document_test_find_link(child) {
          Some(found) => return Some(found)
          None => continue
        }
      }
      None
    }
  }
}

///|
fn markdown_document_test_find_image(node : @markdown.Node) -> @markdown.Node? {
  match node.view() {
    Image(..) => Some(node)
    _ => {
      for child in node.children() {
        match markdown_document_test_find_image(child) {
          Some(found) => return Some(found)
          None => continue
        }
      }
      None
    }
  }
}

///|
fn markdown_document_test_find_autolink(
  node : @markdown.Node,
) -> @markdown.Node? {
  match node.view() {
    Autolink(..) => Some(node)
    _ => {
      for child in node.children() {
        match markdown_document_test_find_autolink(child) {
          Some(found) => return Some(found)
          None => continue
        }
      }
      None
    }
  }
}

///|
fn markdown_document_test_collect_task_states(
  node : @markdown.Node,
  states : Array[Bool?],
) -> Unit {
  match node.view() {
    ListItem(task~, ..) | OrderedListItem(task~, ..) =>
      states.push(task.map(t => t.checked))
    _ => ()
  }
  for child in node.children() {
    markdown_document_test_collect_task_states(child, states)
  }
}

///|
fn markdown_document_test_expect_node(
  node : @markdown.Node?,
  message : String,
) -> @markdown.Node {
  match node {
    Some(node) => node
    None => abort(message)
  }
}

///|
fn markdown_document_test_expect_selection(
  selection : @markdown.Selection?,
  message : String,
) -> @markdown.Selection {
  match selection {
    Some(selection) => selection
    None => abort(message)
  }
}

///|
test "MarkdownDocument owns one parser snapshot" {
  let source_id = @diagnostic.SourceId("markdown-document-snapshot")
  let source = "# heading\n\nparagraph\n"
  let document = @markdown.parse(source, source_id~)
  assert_eq(document.source_id(), source_id)
  assert_eq(document.source(), source)
  assert_eq(document.diagnostics().length(), 0)
  let read = document
  match read.root().view() {
    Document => ()
    _ => fail("expected a document read root")
  }
}

///|
test "MarkdownDocument keeps GFM task syntax literal by default" {
  let source_id = @diagnostic.SourceId("markdown-commonmark-task-list-literal")
  let document = @markdown.parse("- [ ] todo\n", source_id~)
  assert_eq(document.diagnostics().length(), 0)
  let read = document
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task=None, ..) => ()
            _ => fail("expected CommonMark list item without task semantics")
          }
          match item.children() {
            [paragraph] => {
              let literal = paragraph
                .children()
                .map(child => {
                  match child.view() {
                    Text(value~) => value
                    _ => fail("expected literal CommonMark task-like text")
                  }
                })
                .join("")
              assert_eq(literal, "[ ] todo")
            }
            _ => fail("expected one literal paragraph")
          }
        }
        _ => fail("expected one CommonMark list item")
      }
    _ => fail("expected one CommonMark list")
  }
  let html = @ir.to_html(read.root())
  assert_false(html.contains("type=\"checkbox\""))
  assert_true(html.contains("[ ] todo"))
}

///|
test "direct MarkdownIR lowering opts in to task-list semantics" {
  let source_id = @diagnostic.SourceId("markdown-direct-task-list-extension")
  let (cst, diagnostics) = @cst.parse(source_id, "- [x] done\n")
  let syntax = @seam.SyntaxNode(cst)
  let commonmark = @ir.from_syntax(source_id, syntax, diagnostics~)
  let task_list_without_diagnostics = @ir.from_syntax(
    source_id,
    syntax,
    extensions=@ir.Extensions::task_list(),
  )
  let task_list = @ir.from_syntax(
    source_id,
    syntax,
    diagnostics~,
    extensions=@ir.Extensions::task_list(),
  )
  assert_false(
    @ir.to_mdast_json(commonmark).stringify().contains("\"checked\":"),
  )
  assert_true(
    @ir.to_mdast_json(task_list_without_diagnostics)
    .stringify()
    .contains("\"checked\":true"),
  )
  assert_true(
    @ir.to_mdast_json(task_list).stringify().contains("\"checked\":true"),
  )
  assert_eq(@ir.canonical_format(task_list), "- [x] done")
}

///|
test "MarkdownSemanticRead exposes an unchecked GFM task list item" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-task-list")
  let document = @markdown.parse(
    "- [ ] todo\n",
    source_id~,
    extensions=@ir.Extensions::task_list(),
  )
  let read = document
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task=Some({ checked: false, .. }), ..) => ()
            _ => fail("expected an unchecked task list item")
          }
          match item.children() {
            [paragraph] =>
              match paragraph.children() {
                [text] =>
                  match text.view() {
                    Text(value="todo") => ()
                    _ => fail("expected the task marker to be removed")
                  }
                _ => fail("expected one task paragraph text child")
              }
            _ => fail("expected one task paragraph")
          }
        }
        _ => fail("expected one task list item")
      }
    _ => fail("expected one task list")
  }
  assert_eq(
    @ir.to_html(read.root()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" /> todo</li>\n</ul>\n",
  )
  assert_eq(@ir.canonical_format(read.root()), "- [ ] todo")
}

///|
test "MarkdownSemanticRead recognizes a task marker before continued content" {
  let read = @markdown.parse(
    "- [x]\n  continued\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-continued-task"),
    extensions=@ir.Extensions::task_list(),
  )
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task=Some({ checked: true, .. }), ..) => ()
            _ => fail("expected a checked task list item")
          }
          match item.children() {
            [paragraph] =>
              match paragraph.children() {
                [text] =>
                  match text.view() {
                    Text(value="continued") => ()
                    _ => fail("expected continued task content")
                  }
                _ => fail("expected one continued task text child")
              }
            _ => fail("expected one continued task paragraph")
          }
        }
        _ => fail("expected one continued task item")
      }
    _ => fail("expected one continued task list")
  }
}

///|
test "MarkdownSemanticRead follows the GFM task marker boundary" {
  let source =
    #|- [ ] todo
    #|- [x] done
    #|- [X] uppercase
    #|* [ ] star
    #|+ [x] plus
    #|-   [ ] spaced
    #|1. [	] ordered
    #|- [y] ordinary
    #|- [x]no-separator
    #|
  let read = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-semantic-read-task-boundary"),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  markdown_document_test_collect_task_states(read.root(), states)
  assert_eq(states, [
    Some(false),
    Some(true),
    Some(true),
    Some(false),
    Some(true),
    Some(false),
    Some(false),
    None,
    None,
  ])
  let mdast = @ir.to_mdast_json(read.root()).stringify()
  assert_true(mdast.contains("\"checked\":false"))
  assert_true(mdast.contains("\"checked\":true"))
  assert_true(@ir.to_html(read.root()).contains("disabled=\"\" checked=\"\""))
}

///|
test "MarkdownSemanticRead permits definitions before the first task paragraph" {
  let read = @markdown.parse(
    "- [ref]: /url\n  [x] task\n",
    source_id=@diagnostic.SourceId(
      "markdown-semantic-read-task-after-definition",
    ),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  let root = read.root()
  markdown_document_test_collect_task_states(root, states)
  assert_eq(states, [Some(true)])
  match root.children() {
    [list] =>
      match list.children() {
        [item] =>
          match item.children() {
            [paragraph] =>
              match paragraph.children() {
                [text] =>
                  match text.view() {
                    Text(value="task") => ()
                    _ => fail("expected task content without its marker")
                  }
                _ => fail("expected one task text child")
              }
            _ => fail("expected definitions to precede one task paragraph")
          }
        _ => fail("expected one task item after definitions")
      }
    _ => fail("expected one task list after definitions")
  }
}

///|
test "MarkdownSemanticRead does not promote a later paragraph task marker" {
  let source_id = @diagnostic.SourceId(
    "markdown-semantic-read-later-task-marker",
  )
  let read = @markdown.parse(
    "- first\n\n  [x] second\n",
    source_id~,
    extensions=@ir.Extensions::task_list(),
  )
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task=None, ..) => ()
            _ => fail("expected an ordinary list item")
          }
          match item.children() {
            [_, later] =>
              assert_true(@ir.to_html(later) == "<p>[x] second</p>\n")
            _ => fail("expected two ordinary paragraphs")
          }
        }
        _ => fail("expected one ordinary list item")
      }
    _ => fail("expected one ordinary list")
  }
}

///|
test "MarkdownSemanticRead requires the first content block to be a paragraph" {
  let read = @markdown.parse(
    "- # heading\n\n  [x] later\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-task-after-heading"),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  markdown_document_test_collect_task_states(read.root(), states)
  assert_eq(states, [None])
}

///|
test "MarkdownSemanticRead keeps an unresolved bracket as ordinary text" {
  let document = @markdown.parse(
    "[unclosed\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-unresolved-bracket"),
  )
  assert_eq(document.diagnostics().length(), 0)
  let read = document
  let mdast = read.to_mdast_json().stringify()
  assert_false(mdast.contains("mdastRecovered"))
  match read.root().children() {
    [paragraph] =>
      match paragraph.children() {
        [text] => {
          match text.view() {
            Text(value~) => assert_eq(value, "[unclosed")
            _ => fail("expected literal text")
          }
          assert_eq(text.diagnostics().length(), 0)
        }
        _ => fail("expected literal paragraph content")
      }
    _ => fail("expected one paragraph")
  }
}

///|
test "MarkdownSemanticRead adapters reuse captured source" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-adapters")
  let source = "[old](https://example.test \"title\")\n"
  let read = @markdown.parse(source, source_id~)
  assert_eq(read.preserve_rewrite(), source)
  assert_eq(
    read.to_mdast_json().stringify(),
    @ir.to_mdast_json(read.root(), source~).stringify(),
  )
  let direct = @markdown.parse(source, source_id~).html()
  assert_eq(read.html(), direct)
}

///|
test "MarkdownSemanticRead selections rewrite only their read snapshot" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-selections")
  let source = "# old\n\n[link](https://example.test \"title\")\n\n<https://example.org>\n"
  let read = @markdown.parse(source, source_id~)
  let root = read.root()
  let heading = markdown_document_test_expect_node(
    markdown_document_test_find_heading(root),
    "expected heading",
  )
  let link = markdown_document_test_expect_node(
    markdown_document_test_find_link(root),
    "expected link",
  )
  let autolink = markdown_document_test_expect_node(
    markdown_document_test_find_autolink(root),
    "expected autolink",
  )
  let heading_selection = markdown_document_test_expect_selection(
    read.selection(heading, @markdown.SelectionKind::Content),
    "expected heading content selection",
  )
  let destination_selection = markdown_document_test_expect_selection(
    read.selection(link, @markdown.SelectionKind::Destination),
    "expected link destination selection",
  )
  let title_selection = markdown_document_test_expect_selection(
    read.selection(link, @markdown.SelectionKind::Title),
    "expected link title selection",
  )
  let display_selection = markdown_document_test_expect_selection(
    read.selection(autolink, @markdown.SelectionKind::AutolinkDisplay),
    "expected autolink display selection",
  )
  assert_eq(
    heading_selection.rewrite("new"),
    "# new\n\n[link](https://example.test \"title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    destination_selection.rewrite("https://changed.test"),
    "# old\n\n[link](https://changed.test \"title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    title_selection.rewrite("new title"),
    "# old\n\n[link](https://example.test \"new title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    display_selection.rewrite("changed.example"),
    "# old\n\n[link](https://example.test \"title\")\n\n<changed.example>\n",
  )
}

///|
test "MarkdownSemanticRead selections cover whole nodes and missing targets" {
  let read = @markdown.parse(
    "# heading\n\n[link](https://example.test)\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-selection-kinds"),
  )
  let root = read.root()
  assert_true(
    read.selection(root, @markdown.SelectionKind::WholeNode) is Some(_),
  )
  let heading = markdown_document_test_expect_node(
    markdown_document_test_find_heading(root),
    "expected heading",
  )
  let link = markdown_document_test_expect_node(
    markdown_document_test_find_link(root),
    "expected link",
  )
  assert_true(
    read.selection(link, @markdown.SelectionKind::WholeNode) is Some(_),
  )
  assert_true(
    read.selection(heading, @markdown.SelectionKind::Destination) is None,
  )
  assert_true(read.selection(heading, @markdown.SelectionKind::Title) is None)
  assert_true(
    read.selection(heading, @markdown.SelectionKind::AutolinkDisplay) is None,
  )
  assert_true(read.selection(link, @markdown.SelectionKind::Content) is Some(_))
  assert_true(
    read.selection(link, @markdown.SelectionKind::AutolinkDisplay) is None,
  )
}

///|
test "MarkdownSemanticRead content selections rewrite link and image labels" {
  let source = "[link label](https://example.test)\n\n![image alt](https://image.test)\n"
  let read = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-semantic-read-content-selections"),
  )
  let root = read.root()
  let link = markdown_document_test_expect_node(
    markdown_document_test_find_link(root),
    "expected link",
  )
  let image = markdown_document_test_expect_node(
    markdown_document_test_find_image(root),
    "expected image",
  )
  let link_content = markdown_document_test_expect_selection(
    read.selection(link, @markdown.SelectionKind::Content),
    "expected link content selection",
  )
  let image_content = markdown_document_test_expect_selection(
    read.selection(image, @markdown.SelectionKind::Content),
    "expected image content selection",
  )
  assert_eq(
    link_content.rewrite("new link"),
    "[new link](https://example.test)\n\n![image alt](https://image.test)\n",
  )
  assert_eq(
    image_content.rewrite("new alt"),
    "[link label](https://example.test)\n\n![new alt](https://image.test)\n",
  )
}

///|
test "MarkdownSemanticRead survives its source document" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-detached")
  let read = {
    let document = @markdown.parse("detached\n", source_id~)
    document
  }
  assert_eq(read.preserve_rewrite(), "detached\n")
}

///|
test "MarkdownSemanticAttachment source_document tracks parser snapshots" {
  let source_id = @diagnostic.SourceId(
    "markdown-semantic-attachment-source-document",
  )
  let parser = markdown_document_test_parser(source_id, "first\n")
  let attachment = @markdown.DocumentUpdates()
  let first = attachment.update(parser.snapshot()).document()
  assert_eq(first.source(), "first\n")
  ignore(parser.replace_source("second\n"))
  let second = attachment.update(parser.snapshot()).document()
  assert_eq(second.source(), "second\n")
  assert_eq(first.source(), "first\n")
  let first_read = first
  assert_eq(first_read.preserve_rewrite(), "first\n")
}

///|
test "parse creates a detached document with a default source identity" {
  let document = @markdown.parse("# Hello\n")
  assert_eq(document.source(), "# Hello\n")
  assert_eq(document.source_id(), @diagnostic.SourceId("markdown"))
  assert_true(document.root().view() is Document)
}

///|
test "parse preserves an explicit source identity" {
  let source_id = @diagnostic.SourceId("notes/readme.md")
  let document = @markdown.parse("body\n", source_id~)
  assert_eq(document.source_id(), source_id)
}

///|
test "MarkdownDocument resolves only its own source snapshot" {
  let source_id = @diagnostic.SourceId("notes/readme.md")
  let document = @markdown.parse("first\nsecond\n", source_id~)
  let snapshot = @diagnostic.SourceResolver::resolve_source(document, source_id)
  guard snapshot is Some(snapshot) else {
    fail("expected document source snapshot")
  }
  assert_eq(snapshot.name, "notes/readme.md")
  assert_eq(snapshot.text, "first\nsecond\n")
  assert_true(
    @diagnostic.SourceResolver::resolve_source(
      document,
      @diagnostic.SourceId("other.md"),
    )
    is None,
  )
}

///|
test "parse recovers malformed Markdown into a semantic document" {
  let document = @markdown.parse("[unclosed\n")
  let root = document.root()
  assert_true(root.view() is Document)
  assert_true(root.children().length() > 0)
}

///|
test "html escapes raw HTML by default" {
  assert_eq(
    @markdown.parse("<script>alert(1)</script>\n").html(),
    "&lt;script&gt;alert(1)&lt;/script&gt;\n",
  )
}

///|
test "MarkdownSemanticRead recognizes task markers before reference links and inline delimiters" {
  let extensions = @ir.Extensions::task_list()
  let cases = [
    (
      "- [x] [label]\n\n[label]: /url\n",
      Some(true),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <a href=\"/url\">label</a></li>\n</ul>\n",
    ),
    (
      "- [ ] [label]\n\n[label]: /url\n",
      Some(false),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" /> <a href=\"/url\">label</a></li>\n</ul>\n",
    ),
    (
      "- [X] [label]\n\n[label]: /url\n",
      Some(true),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <a href=\"/url\">label</a></li>\n</ul>\n",
    ),
    (
      "- [x] *emph*\n",
      Some(true),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <em>emph</em></li>\n</ul>\n",
    ),
    (
      "- [x] `code`\n",
      Some(true),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <code>code</code></li>\n</ul>\n",
    ),
    (
      "- [x]\n  [label]\n\n[label]: /url\n",
      Some(true),
      "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <a href=\"/url\">label</a></li>\n</ul>\n",
    ),
    ("- [x]\n", None, "<ul>\n<li>[x]</li>\n</ul>\n"),
  ]
  for case in cases {
    let (source, expected_checked, expected_html) = case
    let document = @markdown.parse(source, extensions~)
    let read = document
    let states : Array[Bool?] = []
    markdown_document_test_collect_task_states(read.root(), states)
    assert_eq(states, [expected_checked])
    assert_eq(document.html(), expected_html)
  }

  // Disabled extension mode preserves literal `[x]` while still resolving `[label]`.
  let disabled = @markdown.parse(
    "- [x] [label]\n\n[label]: /url\n",
    extensions=@ir.Extensions::none(),
  )
  let disabled_states : Array[Bool?] = []
  markdown_document_test_collect_task_states(disabled.root(), disabled_states)
  assert_eq(disabled_states, [None])
  assert_eq(
    disabled.html(),
    "<ul>\n<li>[x] <a href=\"/url\">label</a></li>\n</ul>\n",
  )
}

///|
test "MarkdownDocumentUpdates agrees with fresh parse across task-marker toggles before reference links" {
  let source_id = @diagnostic.SourceId("markdown-task-marker-toggle-ref")
  let extensions = @ir.Extensions::task_list()
  let checked_source = "- [x] [label]\n\n[label]: /url\n"
  let unchecked_source = "- [ ] [label]\n\n[label]: /url\n"
  let uppercase_source = "- [X] [label]\n\n[label]: /url\n"
  let literal_source = "- [y] [label]\n\n[label]: /url\n"
  let parser = @loom.Parser(checked_source, @cst.language, source_id~)
  let updates = @markdown.DocumentUpdates(extensions~)
  let steps = [
    (checked_source, Some(true)),
    (unchecked_source, Some(false)),
    (uppercase_source, Some(true)),
    (literal_source, None),
    (checked_source, Some(true)),
  ]
  for index, step in steps {
    let (source, expected_checked) = step
    if index > 0 {
      apply_test_edit(parser, TestEdit::replace(3, 4, 4), source)
    }
    let update = updates.update(parser.snapshot())
    let fresh = @markdown.parse(source, source_id~, extensions~)
    assert_eq(update.document().root(), fresh.root())
    let states : Array[Bool?] = []
    markdown_document_test_collect_task_states(fresh.root(), states)
    assert_eq(states, [expected_checked])
  }
}

///|
test "Document::canonical_format formats clean documents and re-exports failure types" {
  let doc = @markdown.parse("#  Hello   *world*\n")
  assert_eq(doc.canonical_format(), "# Hello   *world*")

  let task_doc = @markdown.parse(
    "- [x] done\n",
    extensions=@markdown.Extensions::task_list(),
  )
  assert_eq(task_doc.canonical_format(), "- [x] done")

  let outcome : Result[String, @markdown.CanonicalFormatFailure] = Ok(
    @ir.canonical_format(doc.root().children()[0]),
  ) catch {
    err => Err(err)
  }
  match outcome {
    Err(ExpectedDocument) => ()
    _ => fail("expected ExpectedDocument for non-document root")
  }
}

///|
test "Selection::text and Selection::span read exact slices and spans" {
  let source_id = @diagnostic.SourceId("selection-read-test")
  let source = "See [docs](https://example.com \"Guide\").\n"
  let doc = @markdown.parse(source, source_id~)
  let paragraph = doc.root().children()[0]
  let link = paragraph.children()[1]

  let whole = doc.selection(link, WholeNode).unwrap()
  assert_eq(whole.text(), "[docs](https://example.com \"Guide\")")
  assert_eq(Some(whole.span()), doc.source_span(link))

  let content = doc.selection(link, Content).unwrap()
  assert_eq(content.text(), "docs")
  assert_eq(content.span().source_id, source_id)
  assert_eq(content.span().range.start.value, 5)
  assert_eq(content.span().range.end.value, 9)

  let dest = doc.selection(link, Destination).unwrap()
  assert_eq(dest.text(), "https://example.com")
  assert_eq(dest.span().range.start.value, 11)
  assert_eq(dest.span().range.end.value, 30)

  let title = doc.selection(link, Title).unwrap()
  assert_eq(title.text(), "Guide")
  assert_eq(title.span().range.start.value, 32)
  assert_eq(title.span().range.end.value, 37)

  let autolink_doc = @markdown.parse(
    "Visit <https://example.com/a>.\n",
    source_id~,
  )
  let autolink = autolink_doc.root().children()[0].children()[1]
  let display = autolink_doc.selection(autolink, AutolinkDisplay).unwrap()
  assert_eq(display.text(), "https://example.com/a")
  assert_eq(display.span().source_id, source_id)
  assert_eq(display.span().range.start.value, 7)
  assert_eq(display.span().range.end.value, 28)
}

///|
test "Setext heading in list continuation keeps reference link looking like task marker" {
  let source = "- first\n\n  [x] title\n  ===\n\n[x]: /doc\n"
  let source_id = @diagnostic.SourceId(
    "markdown-list-continuation-setext-task-marker-ref-link",
  )
  for extensions in [@ir.Extensions::none(), @ir.Extensions::task_list()] {
    let read = @markdown.parse(source, source_id~, extensions~)
    match read.root().children() {
      [list] =>
        match list.children() {
          [item] =>
            match item.children() {
              [_, heading] => {
                match heading.view() {
                  Heading(depth=1) => ()
                  _ => fail("expected level-1 Setext heading")
                }
                match heading.children() {
                  [link, ..] =>
                    match link.view() {
                      Link(destination="/doc", ..) => ()
                      _ =>
                        fail(
                          "expected [x] inside Setext heading to resolve as reference link",
                        )
                    }
                  _ => fail("expected heading inline children")
                }
              }
              _ => fail("expected paragraph followed by Setext heading")
            }
          _ => fail("expected one list item")
        }
      _ => fail("expected one list")
    }
  }
}

///|
test "blanks between a list marker and a link do not make a task" {
  for
    case in [
      ("-   [x](/u)", "<a href=\"/u\">x</a>"),
      ("-  [ ](/u)", "<a href=\"/u\"> </a>"),
      (
        "-   [x] done\n\n[x]: /u", "<input type=\"checkbox\" disabled=\"\" checked=\"\" /> done",
      ),
    ] {
    let (source, item) = case
    let document = @markdown.parse(
      source,
      extensions=@ir.Extensions::task_list(),
    )
    assert_eq(document.html(), "<ul>\n<li>\{item}</li>\n</ul>\n")
  }
}

///|
test "MarkdownSemanticRead resolves shortcut reference [x] when task_list is disabled" {
  let source = "- [x] foo\n\n[x]: /doc\n"
  let commonmark = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-ref-link-task-off"),
  )
  assert_eq(
    @ir.to_html(commonmark.root()),
    "<ul>\n<li><a href=\"/doc\">x</a> foo</li>\n</ul>\n",
  )
  let task_list = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-ref-link-task-on"),
    extensions=@ir.Extensions::task_list(),
  )
  assert_eq(
    @ir.to_html(task_list.root()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> foo</li>\n</ul>\n",
  )
}

///|
test "MarkdownSemanticRead resolves shortcut reference [x] in later list item paragraph" {
  let source = "- first\n\n  [x] second\n\n[x]: /doc\n"
  for extensions in [@ir.Extensions::none(), @ir.Extensions::task_list()] {
    let document = @markdown.parse(
      source,
      source_id=@diagnostic.SourceId("markdown-later-para-ref-link"),
      extensions~,
    )
    assert_eq(
      @ir.to_html(document.root()),
      "<ul>\n<li>\n<p>first</p>\n<p><a href=\"/doc\">x</a> second</p>\n</li>\n</ul>\n",
    )
  }
}

///|
test "MarkdownSemanticRead handles empty-first-line task item and escaped/entity brackets" {
  let empty_lead = @markdown.parse(
    "- \n  [x] foo\n",
    source_id=@diagnostic.SourceId("markdown-empty-lead-task"),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  markdown_document_test_collect_task_states(empty_lead.root(), states)
  assert_eq(states, [Some(true)])
  assert_eq(
    @ir.to_html(empty_lead.root()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> foo</li>\n</ul>\n",
  )
  let non_tasks = @markdown.parse(
    "- \\[x] escaped\n- [&#120;] entity\n",
    source_id=@diagnostic.SourceId("markdown-non-task-brackets"),
    extensions=@ir.Extensions::task_list(),
  )
  let non_task_states : Array[Bool?] = []
  markdown_document_test_collect_task_states(non_tasks.root(), non_task_states)
  assert_eq(non_task_states, [None, None])
}

///|
test "MarkdownSemanticRead recognizes parenthesized and linked task items" {
  let tasks = @markdown.parse(
    "- [x] (abc)\n- [ ] (optional) test\n- [x] [foo](bar)\n- [x] [ref]\n- [x]  \n  next\n\n[ref]: /ok\n",
    source_id=@diagnostic.SourceId("markdown-paren-and-linked-tasks"),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  markdown_document_test_collect_task_states(tasks.root(), states)
  assert_eq(states, [
    Some(true),
    Some(false),
    Some(true),
    Some(true),
    Some(true),
  ])
  assert_eq(
    @ir.to_html(tasks.root()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> (abc)</li>\n<li><input type=\"checkbox\" disabled=\"\" /> (optional) test</li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <a href=\"bar\">foo</a></li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> <a href=\"/ok\">ref</a></li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> next</li>\n</ul>\n",
  )
  let non_tasks = @markdown.parse(
    "- [x](abc)\n- [x\\] escaped-close\n- [x]\\\n  after-backslash\n",
    source_id=@diagnostic.SourceId("markdown-non-task-links-and-escapes"),
    extensions=@ir.Extensions::task_list(),
  )
  let non_task_states : Array[Bool?] = []
  markdown_document_test_collect_task_states(non_tasks.root(), non_task_states)
  assert_eq(non_task_states, [None, None, None])
}

///|
test "Document::canonical_format formats list items opening with non-paragraph blocks" {
  for
    source in [
      "-\n  - nested\n", "-\n  > quote\n", "-\n  ---\n", "1.\n   - nested\n",
    ] {
    let doc = @markdown.parse(
      source,
      source_id=@diagnostic.SourceId("markdown-canonical-non-para-list-item"),
    )
    let formatted = doc.canonical_format()
    let reparsed = @markdown.parse(
      formatted,
      source_id=@diagnostic.SourceId("markdown-canonical-non-para-reparsed"),
    )
    assert_eq(@ir.to_html(reparsed.root()), @ir.to_html(doc.root()))
  }
}

///|
test "MarkdownSemanticRead preserves inline formatting and origins inside parenthesized task items" {
  let source = "- [x] (a *b*)\n- [x] (a `b`)\n- [x] (a [b](c))\n- [x] (a [r])\n\n[r]: /ref\n"
  let doc = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-paren-inline-tasks"),
    extensions=@ir.Extensions::task_list(),
  )
  let states : Array[Bool?] = []
  markdown_document_test_collect_task_states(doc.root(), states)
  assert_eq(states, [Some(true), Some(true), Some(true), Some(true)])
  assert_eq(
    @ir.to_html(doc.root()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> (a <em>b</em>)</li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> (a <code>b</code>)</li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> (a <a href=\"c\">b</a>)</li>\n<li><input type=\"checkbox\" disabled=\"\" checked=\"\" /> (a <a href=\"/ref\">r</a>)</li>\n</ul>\n",
  )
  // Verify UTF-16 origins of restored inline nodes match original source offsets.
  let em_start = source.find("*b*").unwrap()
  let code_start = source.find("`b`").unwrap()
  let link_start = source.find("[b](c)").unwrap()
  let ref_start = source.find("[r]").unwrap()
  guard doc.root().children() is [list, ..] else { fail("expected list") }
  let items = list.children()
  guard items.length() == 4 else { fail("expected 4 items") }
  fn check_child_origin(
    item : @ir.Node,
    expected_start : Int32,
    expected_len : Int32,
  ) -> Unit raise {
    guard item.children() is [para] else {
      fail("expected single paragraph in task list item")
    }
    guard para.children().iter().find_first(child => !(child.view() is Text(_)))
      is Some(target) else {
      fail("expected formatted inline child in task paragraph")
    }
    assert_eq(target.origin().start, expected_start)
    assert_eq(target.origin().end, expected_start + expected_len)
  }
  check_child_origin(items[0], em_start, 3)
  check_child_origin(items[1], code_start, 3)
  check_child_origin(items[2], link_start, 6)
  check_child_origin(items[3], ref_start, 3)
}
