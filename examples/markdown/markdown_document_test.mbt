///|
fn markdown_document_test_parser(
  source_id : @diagnostic.SourceId,
  source : String,
) -> @reactive.ReactiveParser {
  try! @reactive.ReactiveParser(source_id, source, @markdown.markdown_language)
}

///|
fn markdown_document_test_find_heading(
  node : @markdown.MarkdownNode,
) -> @markdown.MarkdownNode? {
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
fn markdown_document_test_find_link(
  node : @markdown.MarkdownNode,
) -> @markdown.MarkdownNode? {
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
fn markdown_document_test_find_image(
  node : @markdown.MarkdownNode,
) -> @markdown.MarkdownNode? {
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
  node : @markdown.MarkdownNode,
) -> @markdown.MarkdownNode? {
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
  node : @markdown.MarkdownNode,
  states : Array[Bool?],
) -> Unit {
  match node.view() {
    ListItem(task_checked~, ..) | OrderedListItem(task_checked~, ..) =>
      states.push(task_checked)
    _ => ()
  }
  for child in node.children() {
    markdown_document_test_collect_task_states(child, states)
  }
}

///|
fn markdown_document_test_expect_node(
  node : @markdown.MarkdownNode?,
  message : String,
) -> @markdown.MarkdownNode {
  match node {
    Some(node) => node
    None => abort(message)
  }
}

///|
fn markdown_document_test_expect_selection(
  selection : @markdown.MarkdownSemanticSelection?,
  message : String,
) -> @markdown.MarkdownSemanticSelection {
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
  let read = document.semantic_read()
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
  let read = document.semantic_read()
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task_checked=None, ..) => ()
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
  let html = @markdown.experimental_markdown_ir_to_commonmark_html(read.ir())
  assert_false(html.contains("type=\"checkbox\""))
  assert_true(html.contains("[ ] todo"))
}

///|
test "direct MarkdownIR lowering opts in to task-list semantics" {
  let source_id = @diagnostic.SourceId("markdown-direct-task-list-extension")
  let (cst, diagnostics) = try! @markdown.parse_cst(source_id, "- [x] done\n")
  let syntax = @seam.SyntaxNode::from_cst(cst)
  let commonmark = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, syntax, diagnostics,
  )
  let task_list_without_diagnostics = @markdown.experimental_markdown_ir_from_syntax(
    source_id,
    syntax,
    extensions=@markdown.MarkdownExtensions::task_list(),
  )
  let task_list = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    syntax,
    diagnostics,
    extensions=@markdown.MarkdownExtensions::task_list(),
  )
  assert_false(
    @markdown.experimental_markdown_ir_to_mdast_json(commonmark)
    .stringify()
    .contains("\"checked\":"),
  )
  assert_true(
    @markdown.experimental_markdown_ir_to_mdast_json(
      task_list_without_diagnostics,
    )
    .stringify()
    .contains("\"checked\":true"),
  )
  assert_true(
    @markdown.experimental_markdown_ir_to_mdast_json(task_list)
    .stringify()
    .contains("\"checked\":true"),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_canonical_format_checked(
      source_id, task_list,
    ),
    Ok("- [x] done"),
  )
}

///|
test "MarkdownSemanticRead exposes an unchecked GFM task list item" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-task-list")
  let document = @markdown.parse(
    "- [ ] todo\n",
    source_id~,
    extensions=@markdown.MarkdownExtensions::task_list(),
  )
  let read = document.semantic_read()
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task_checked=Some(false), ..) => ()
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
    @markdown.experimental_markdown_ir_to_commonmark_html(read.ir()),
    "<ul>\n<li><input type=\"checkbox\" disabled=\"\" /> todo</li>\n</ul>\n",
  )
  assert_eq(
    @markdown.experimental_markdown_ir_canonical_format(source_id, read.ir()),
    "- [ ] todo",
  )
  assert_eq(
    @markdown.experimental_markdown_ir_canonical_format_checked(
      source_id,
      read.ir(),
    ),
    Ok("- [ ] todo"),
  )
}

///|
test "MarkdownSemanticRead recognizes a task marker before continued content" {
  let read = @markdown.parse(
    "- [x]\n  continued\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-continued-task"),
    extensions=@markdown.MarkdownExtensions::task_list(),
  ).semantic_read()
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task_checked=Some(true), ..) => ()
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
    extensions=@markdown.MarkdownExtensions::task_list(),
  ).semantic_read()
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
  let mdast = @markdown.experimental_markdown_ir_to_mdast_json(read.ir()).stringify()
  assert_true(mdast.contains("\"checked\":false"))
  assert_true(mdast.contains("\"checked\":true"))
  assert_true(
    @markdown.experimental_markdown_ir_to_commonmark_html(read.ir()).contains(
      "disabled=\"\" checked=\"\"",
    ),
  )
}

///|
test "MarkdownSemanticRead permits definitions before the first task paragraph" {
  let read = @markdown.parse(
    "- [ref]: /url\n  [x] task\n",
    source_id=@diagnostic.SourceId(
      "markdown-semantic-read-task-after-definition",
    ),
    extensions=@markdown.MarkdownExtensions::task_list(),
  ).semantic_read()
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
    extensions=@markdown.MarkdownExtensions::task_list(),
  ).semantic_read()
  match read.root().children() {
    [list] =>
      match list.children() {
        [item] => {
          match item.view() {
            ListItem(task_checked=None, ..) => ()
            _ => fail("expected an ordinary list item")
          }
          match item.children() {
            [_, later] =>
              match later.children() {
                [marker, ..] =>
                  match marker.view() {
                    Text(value="[x]") => ()
                    _ => fail("expected the later marker to remain literal")
                  }
                _ => fail("expected later paragraph content")
              }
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
    extensions=@markdown.MarkdownExtensions::task_list(),
  ).semantic_read()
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
  let read = document.semantic_read()
  let mdast = @markdown.markdown_semantic_read_to_mdast_json_with_positions(
    read,
  ).stringify()
  assert_false(mdast.contains("mdastRecovered"))
  match read.ir().children() {
    [paragraph] =>
      match paragraph.children() {
        [opener, text] => {
          match opener.view() {
            Text(value~) => assert_eq(value, "[")
            _ => fail("expected literal opener text")
          }
          match text.view() {
            Text(value~) => assert_eq(value, "unclosed")
            _ => fail("expected literal trailing text")
          }
          assert_eq(opener.diagnostics().length(), 0)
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
  let read = @markdown.parse(source, source_id~).semantic_read()
  assert_eq(@markdown.markdown_semantic_read_preserve_rewrite(read), source)
  assert_eq(
    @markdown.markdown_semantic_read_to_mdast_json_with_positions(read).stringify(),
    @markdown.experimental_markdown_ir_to_mdast_json_with_positions(
      read.ir(),
      source,
    ).stringify(),
  )
  let direct = @markdown.parse_block_ast(source_id, source)
  assert_eq(@markdown.markdown_semantic_read_to_block(read), direct)
}

///|
test "MarkdownSemanticRead selections rewrite only their read snapshot" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-selections")
  let source = "# old\n\n[link](https://example.test \"title\")\n\n<https://example.org>\n"
  let read = @markdown.parse(source, source_id~).semantic_read()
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
    read.selection(
      heading,
      kind=@markdown.MarkdownSemanticSelectionKind::Content,
    ),
    "expected heading content selection",
  )
  let destination_selection = markdown_document_test_expect_selection(
    read.selection(
      link,
      kind=@markdown.MarkdownSemanticSelectionKind::Destination,
    ),
    "expected link destination selection",
  )
  let title_selection = markdown_document_test_expect_selection(
    read.selection(link, kind=@markdown.MarkdownSemanticSelectionKind::Title),
    "expected link title selection",
  )
  let display_selection = markdown_document_test_expect_selection(
    read.selection(
      autolink,
      kind=@markdown.MarkdownSemanticSelectionKind::AutolinkDisplay,
    ),
    "expected autolink display selection",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      heading_selection,
      replacement_text="new",
    ),
    "# new\n\n[link](https://example.test \"title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      destination_selection,
      replacement_text="https://changed.test",
    ),
    "# old\n\n[link](https://changed.test \"title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      title_selection,
      replacement_text="new title",
    ),
    "# old\n\n[link](https://example.test \"new title\")\n\n<https://example.org>\n",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      display_selection,
      replacement_text="changed.example",
    ),
    "# old\n\n[link](https://example.test \"title\")\n\n<changed.example>\n",
  )
}

///|
test "MarkdownSemanticRead selections cover whole nodes and missing targets" {
  let read = @markdown.parse(
    "# heading\n\n[link](https://example.test)\n",
    source_id=@diagnostic.SourceId("markdown-semantic-read-selection-kinds"),
  ).semantic_read()
  let root = read.root()
  assert_true(
    read.selection(
      root,
      kind=@markdown.MarkdownSemanticSelectionKind::WholeNode,
    )
    is Some(_),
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
    read.selection(
      link,
      kind=@markdown.MarkdownSemanticSelectionKind::WholeNode,
    )
    is Some(_),
  )
  assert_true(
    read.selection(
      heading,
      kind=@markdown.MarkdownSemanticSelectionKind::Destination,
    )
    is None,
  )
  assert_true(
    read.selection(heading, kind=@markdown.MarkdownSemanticSelectionKind::Title)
    is None,
  )
  assert_true(
    read.selection(
      heading,
      kind=@markdown.MarkdownSemanticSelectionKind::AutolinkDisplay,
    )
    is None,
  )
  assert_true(
    read.selection(link, kind=@markdown.MarkdownSemanticSelectionKind::Content)
    is Some(_),
  )
  assert_true(
    read.selection(
      link,
      kind=@markdown.MarkdownSemanticSelectionKind::AutolinkDisplay,
    )
    is None,
  )
}

///|
test "MarkdownSemanticRead content selections rewrite link and image labels" {
  let source = "[link label](https://example.test)\n\n![image alt](https://image.test)\n"
  let read = @markdown.parse(
    source,
    source_id=@diagnostic.SourceId("markdown-semantic-read-content-selections"),
  ).semantic_read()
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
    read.selection(link, kind=@markdown.MarkdownSemanticSelectionKind::Content),
    "expected link content selection",
  )
  let image_content = markdown_document_test_expect_selection(
    read.selection(image, kind=@markdown.MarkdownSemanticSelectionKind::Content),
    "expected image content selection",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      link_content,
      replacement_text="new link",
    ),
    "[new link](https://example.test)\n\n![image alt](https://image.test)\n",
  )
  assert_eq(
    @markdown.markdown_semantic_read_local_transform_rewrite(
      image_content,
      replacement_text="new alt",
    ),
    "[link label](https://example.test)\n\n![new alt](https://image.test)\n",
  )
}

///|
test "MarkdownSemanticRead survives its source document" {
  let source_id = @diagnostic.SourceId("markdown-semantic-read-detached")
  let read = {
    let document = @markdown.parse("detached\n", source_id~)
    document.semantic_read()
  }
  assert_eq(
    @markdown.markdown_semantic_read_preserve_rewrite(read),
    "detached\n",
  )
}

///|
test "MarkdownSemanticAttachment source_document tracks parser snapshots" {
  let source_id = @diagnostic.SourceId(
    "markdown-semantic-attachment-source-document",
  )
  let parser = markdown_document_test_parser(source_id, "first\n")
  let attachment = @markdown.MarkdownSemanticAttachment::MarkdownSemanticAttachment(
    parser,
  )
  let first = attachment.source_document()
  assert_eq(first.source(), "first\n")
  parser.replace_source("second\n")
  let second = attachment.source_document()
  assert_eq(second.source(), "second\n")
  assert_eq(first.source(), "first\n")
  let first_read = first.semantic_read()
  attachment.dispose()
  assert_eq(
    @markdown.markdown_semantic_read_preserve_rewrite(first_read),
    "first\n",
  )
}

///|
test "parse creates a detached document with a default source identity" {
  let document = @markdown.parse("# Hello\n")
  assert_eq(document.source(), "# Hello\n")
  assert_eq(document.source_id(), @diagnostic.SourceId("markdown"))
  assert_eq(document.root().view(), @markdown.MarkdownNodeView::Document)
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
  assert_eq(snapshot.name(), "notes/readme.md")
  assert_eq(snapshot.text(), "first\nsecond\n")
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
  assert_eq(root.view(), @markdown.MarkdownNodeView::Document)
  assert_true(root.children().length() > 0)
}

///|
test "html escapes raw HTML by default" {
  assert_eq(
    @markdown.html(@markdown.parse("<script>alert(1)</script>\n")),
    "&lt;script&gt;alert(1)&lt;/script&gt;\n",
  )
}

///|
test "MarkdownSemanticRead recognizes task markers before reference links and inline delimiters" {
  let extensions = @markdown.MarkdownExtensions::task_list()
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
    let read = document.semantic_read()
    let states : Array[Bool?] = []
    markdown_document_test_collect_task_states(read.root(), states)
    assert_eq(states, [expected_checked])
    assert_eq(@markdown.html(document), expected_html)
  }

  // Disabled extension mode preserves literal `[x]` while still resolving `[label]`.
  let disabled = @markdown.parse(
    "- [x] [label]\n\n[label]: /url\n",
    extensions=@markdown.MarkdownExtensions::none(),
  )
  let disabled_states : Array[Bool?] = []
  markdown_document_test_collect_task_states(
    disabled.semantic_read().root(),
    disabled_states,
  )
  assert_eq(disabled_states, [None])
  assert_eq(
    @markdown.html(disabled),
    "<ul>\n<li>[x] <a href=\"/url\">label</a></li>\n</ul>\n",
  )
}

///|
test "MarkdownDocumentUpdates agrees with fresh parse across task-marker toggles before reference links" {
  let source_id = @diagnostic.SourceId("markdown-task-marker-toggle-ref")
  let extensions = @markdown.MarkdownExtensions::task_list()
  let checked_source = "- [x] [label]\n\n[label]: /url\n"
  let unchecked_source = "- [ ] [label]\n\n[label]: /url\n"
  let uppercase_source = "- [X] [label]\n\n[label]: /url\n"
  let literal_source = "- [y] [label]\n\n[label]: /url\n"
  let parser = @reactive.ReactiveParser(
    source_id, checked_source, @markdown.markdown_language,
  )
  let updates = @markdown.MarkdownDocumentUpdates(parser, extensions~)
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
    let update = updates.document_update()
    let fresh = @markdown.parse(source, source_id~, extensions~)
    assert_eq(
      update.document().semantic_read().ir(),
      fresh.semantic_read().ir(),
    )
    let states : Array[Bool?] = []
    markdown_document_test_collect_task_states(
      fresh.semantic_read().root(),
      states,
    )
    assert_eq(states, [expected_checked])
  }
}
