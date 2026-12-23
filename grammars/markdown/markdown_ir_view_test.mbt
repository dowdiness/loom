///|
fn markdown_ir_view_test_document(source : String) -> @ir.Node {
  let source_id = @diagnostic.SourceId("markdown-ir-public-view")
  let (cst, diagnostics) = @cst.parse(source_id, source)
  @ir.from_syntax(source_id, @seam.SyntaxNode(cst), diagnostics~)
}

///|
fn markdown_ir_view_test_single_inline(source : String) -> @ir.Node {
  let document = markdown_ir_view_test_document(source)
  match document.children() {
    [paragraph] =>
      match paragraph.children() {
        [inline] => inline
        _ => abort("expected one inline node")
      }
    _ => abort("expected one paragraph")
  }
}

///|
fn markdown_ir_view_test_link_form_name(form : @ir.LinkReferenceForm) -> String {
  match form {
    Inline => "inline"
    FullReference => "full-reference"
    CollapsedReference => "collapsed-reference"
    ShortcutReference => "shortcut-reference"
  }
}

///|
fn[T] markdown_ir_view_test_is_some(value : T?) -> Bool {
  value is Some(_)
}

///|
fn markdown_ir_view_test_collect_external_tags(
  node : @ir.Node,
  tags : Array[String],
) -> Unit {
  ignore(node.origin())
  ignore(node.content_origin())
  ignore(node.diagnostics())
  let tag = match node.view() {
    Document => "Document"
    Heading(depth~) => "Heading:" + depth.to_string()
    Paragraph => "Paragraph"
    BlockQuote => "BlockQuote"
    UnorderedList(spread~, marker~) =>
      "UnorderedList:" +
      spread.to_string() +
      ":" +
      markdown_ir_view_test_is_some(marker).to_string()
    OrderedList(spread~, marker~) =>
      "OrderedList:" +
      spread.to_string() +
      ":" +
      markdown_ir_view_test_is_some(marker).to_string()
    ListItem(spread~, marker~, task~) =>
      "ListItem:" +
      spread.to_string() +
      ":" +
      markdown_ir_view_test_is_some(marker).to_string() +
      ":" +
      markdown_ir_view_test_is_some(task).to_string()
    OrderedListItem(spread~, marker~, task~) =>
      "OrderedListItem:" +
      spread.to_string() +
      ":" +
      markdown_ir_view_test_is_some(marker).to_string() +
      ":" +
      markdown_ir_view_test_is_some(task).to_string()
    CodeBlock(value~, kind~) =>
      match kind {
        Indented => "CodeBlock:Indented:" + value
        Fenced(info~, closed~) =>
          "CodeBlock:Fenced(" +
          closed.to_string() +
          "):" +
          info.unwrap_or("") +
          ":" +
          value
      }
    HtmlBlock(value~) => "HtmlBlock:" + value
    ThematicBreak => "ThematicBreak"
    Text(value~) => "Text:" + value
    Strong => "Strong"
    Emphasis => "Emphasis"
    InlineCode(value~) => "InlineCode:" + value
    Link(destination~, title~, surface~) =>
      "Link:" +
      destination +
      ":" +
      markdown_ir_view_test_is_some(title).to_string() +
      ":" +
      markdown_ir_view_test_link_form_name(surface.form)
    Image(destination~, title~, surface~) =>
      "Image:" +
      destination +
      ":" +
      markdown_ir_view_test_is_some(title).to_string() +
      ":" +
      markdown_ir_view_test_link_form_name(surface.form)
    Autolink(kind~, display~, destination~, label_origin~, destination_origin~) => {
      let kind_name = match kind {
        Uri => "uri"
        Email => "email"
      }
      "Autolink:" +
      kind_name +
      ":" +
      display +
      ":" +
      destination +
      ":" +
      markdown_ir_view_test_is_some(label_origin).to_string() +
      ":" +
      markdown_ir_view_test_is_some(destination_origin).to_string()
    }
    InlineHtml(value~) => "InlineHtml:" + value
    SoftBreak => "SoftBreak"
    HardBreak(surface~) =>
      match surface {
        TrailingSpaces(count) => "HardBreak:spaces:" + count.to_string()
        Backslash => "HardBreak:backslash"
      }
    Unsupported(message~) => "Unsupported:" + message
    Raw(value~) => "Raw:" + value
    Recovered(value~) => "Recovered:" + value
    @ir.View::.. => "Unknown"
  }
  tags.push(tag)
  for child in node.children() {
    markdown_ir_view_test_collect_external_tags(child, tags)
  }
}

///|
fn markdown_ir_view_test_has_tag(
  tags : Array[String],
  expected : String,
) -> Bool {
  tags.search_by(tag => tag == expected) is Some(_)
}

///|
fn markdown_ir_view_test_first_recovered(node : @ir.Node) -> @ir.Node? {
  if node.view() is Recovered(_) {
    return Some(node)
  }
  for child in node.children() {
    match markdown_ir_view_test_first_recovered(child) {
      Some(recovered) => return Some(recovered)
      None => ()
    }
  }
  None
}

///|
test "MarkdownIR public view supports an exhaustive external adapter" {
  let source_builder = StringBuilder::StringBuilder()
  source_builder.write_string(
    (
      #|# heading
      #|
      #|> quote
      #|
      #|+ item
      #|
      #|3) ordered
      #|
      #|```mbt
      #|code
      #|```
      #|
      #|<div>
      #|
      #|---
      #|
      #|text **bold** *italic* `code` [inline](/url "title") ![image](/img "caption")
      #|
      #|soft
      #|break
      #|
    ),
  )
  source_builder.write_string("spaces  \nbreak\n\n")
  source_builder.write_string(
    (
      #|slash\
      #|break
      #|
      #|<http://example.com> <foo@bar.example.com> <i>x</i>
      #|
    ),
  )
  let source = source_builder.to_string()
  let document = markdown_ir_view_test_document(source)
  let tags : Array[String] = []
  markdown_ir_view_test_collect_external_tags(document, tags)
  for
    expected in [
      "Document", "Heading:1", "BlockQuote", "UnorderedList:false:true", "ListItem:false:true:false",
      "OrderedList:false:true", "OrderedListItem:false:true:false", "CodeBlock:Fenced(true):mbt:code",
      "ThematicBreak", "Strong", "Emphasis", "InlineCode:code", "Link:/url:true:inline",
      "Image:/img:true:inline", "SoftBreak", "HardBreak:spaces:2", "HardBreak:backslash",
      "Autolink:uri:http://example.com:http://example.com:true:true", "Autolink:email:foo@bar.example.com:mailto:foo@bar.example.com:true:false",
      "InlineHtml:<i>",
    ] {
    assert_true(markdown_ir_view_test_has_tag(tags, expected))
  }
  assert_true(
    tags.search_by(tag => tag.has_prefix("HtmlBlock:<div>")) is Some(_),
  )

  let unordered = markdown_ir_view_test_document("+ item\n").children()[0]
  match unordered.view() {
    UnorderedList(marker=Some(Plus), ..) => ()
    _ => fail("expected a typed unordered-list marker")
  }
  let ordered = markdown_ir_view_test_document("3) item\n").children()[0]
  match ordered.view() {
    OrderedList(marker=Some(marker), ..) => {
      assert_eq(marker.start(), 3)
      assert_eq(marker.delimiter(), Paren)
    }
    _ => fail("expected a typed ordered-list marker")
  }
}

///|
test "MarkdownIR public view exposes link and image reference surfaces" {
  let fixtures : Array[(String, @ir.LinkReferenceForm)] = [
    ("[foo](/url \"title\")\n", Inline),
    ("[foo][ref]\n\n[ref]: /url \"title\"\n", FullReference),
    ("[foo][]\n\n[foo]: /url \"title\"\n", CollapsedReference),
    ("[foo]\n\n[foo]: /url \"title\"\n", ShortcutReference),
  ]
  for fixture in fixtures {
    let (source, expected_form) = fixture
    match markdown_ir_view_test_single_inline(source).view() {
      Link(destination~, title~, surface~) => {
        assert_eq(destination, "/url")
        assert_eq(title, Some("title"))
        assert_eq(surface.form, expected_form)
        assert_true(markdown_ir_view_test_is_some(surface.label_origin))
        assert_true(markdown_ir_view_test_is_some(surface.destination_origin))
        assert_true(markdown_ir_view_test_is_some(surface.title_origin))
        match expected_form {
          FullReference | CollapsedReference =>
            assert_true(
              markdown_ir_view_test_is_some(surface.reference_label_origin),
            )
          Inline | ShortcutReference =>
            assert_eq(surface.reference_label_origin, None)
        }
      }
      _ => fail("expected a typed link view")
    }
  }

  match
    markdown_ir_view_test_single_inline(
      "![foo][ref]\n\n[ref]: /image \"caption\"\n",
    ).view() {
    Image(destination~, title~, surface~) => {
      assert_eq(destination, "/image")
      assert_eq(title, Some("caption"))
      assert_eq(surface.form, FullReference)
      assert_true(markdown_ir_view_test_is_some(surface.label_origin))
      assert_true(markdown_ir_view_test_is_some(surface.reference_label_origin))
      assert_true(markdown_ir_view_test_is_some(surface.destination_origin))
      assert_true(markdown_ir_view_test_is_some(surface.title_origin))
    }
    _ => fail("expected a distinct typed image view")
  }
}

///|
test "MarkdownIR public view keeps genuine recovery and returned arrays detached" {
  let document = genuine_recovery_source_ir(
    @diagnostic.SourceId("markdown-ir-public-view-recovery"),
    "unexpected",
  )
  let recovered = markdown_ir_view_test_first_recovered(document).unwrap()
  match recovered.view() {
    Recovered(value~) => assert_true(value.length() > 0)
    _ => fail("expected recovered MarkdownIR")
  }
  let diagnostic_count = recovered.diagnostics().length()
  assert_true(diagnostic_count > 0)
  let diagnostics : ReadOnlyArray[@diagnostic.Diagnostic] = recovered.diagnostics()
  assert_eq(diagnostics.length(), diagnostic_count)

  let children : ReadOnlyArray[@ir.Node] = document.children()
  assert_true(children.length() > 0)

  let raw_document = markdown_ir_view_test_document("[text](url\n")
  let tags : Array[String] = []
  markdown_ir_view_test_collect_external_tags(raw_document, tags)
  assert_true(tags.search_by(tag => tag.has_prefix("Raw:")) is Some(_))
}

///|
fn assert_single_code_block_kind(
  source : String,
  predicate : (@markdown.CodeBlockKind) -> Bool,
) -> Unit raise {
  let doc = @markdown.parse(source)
  match doc.root().children() {
    [block] =>
      match block.view() {
        @markdown.View::CodeBlock(kind~, ..) => assert_true(predicate(kind))
        _ => fail("expected CodeBlock for: " + source)
      }
    _ => fail("expected single CodeBlock child for: " + source)
  }
}

///|
test "MarkdownIR CodeBlockKind distinguishes indented, closed fenced, and unclosed fenced blocks" {
  assert_single_code_block_kind("```mbt\nlet x = 1\n```\n", kind => {
    kind is Fenced(info=Some("mbt"), closed=true)
  })
  assert_single_code_block_kind("~~~txt\nhello\n~~~\n", kind => {
    kind is Fenced(info=Some("txt"), closed=true)
  })
  assert_single_code_block_kind("```\nlet x = 1\n```\n", kind => {
    kind is Fenced(info=None, closed=true)
  })
  assert_single_code_block_kind("```   \nlet x = 1\n```\n", kind => {
    kind is Fenced(info=None, closed=true)
  })
  assert_single_code_block_kind("```mbt\nlet x = 1\n", kind => {
    kind is Fenced(info=Some("mbt"), closed=false)
  })
  assert_single_code_block_kind("~~~txt\nhello\n", kind => {
    kind is Fenced(info=Some("txt"), closed=false)
  })
  assert_single_code_block_kind("```\nlet x = 1\n", kind => {
    kind is Fenced(info=None, closed=false)
  })
  assert_single_code_block_kind("    let x = 1\n", kind => kind is Indented)
  assert_single_code_block_kind("    ```mbt\n    let x = 1\n", kind => {
    kind is Indented
  })

  let quoted_closed = @markdown.parse("> ```mbt\n> let x = 1\n> ```\n")
  match quoted_closed.root().children() {
    [quote] =>
      match quote.children() {
        [block] =>
          assert_true(
            block.view()
            is @markdown.View::CodeBlock(
              kind=Fenced(info=Some("mbt"), closed=true),
              ..
            ),
          )
        _ => fail("expected single child inside closed quote")
      }
    _ => fail("expected single quote block")
  }

  let quoted_unclosed = @markdown.parse("> ```mbt\n> let x = 1\n")
  match quoted_unclosed.root().children() {
    [quote] =>
      match quote.children() {
        [block] =>
          assert_true(
            block.view()
            is @markdown.View::CodeBlock(
              kind=Fenced(info=Some("mbt"), closed=false),
              ..
            ),
          )
        _ => fail("expected single child inside unclosed quote")
      }
    _ => fail("expected single quote block")
  }
}

///|
test "MarkdownIR CodeBlockKind tracks fence closure across incremental edits" {
  let source_id = @diagnostic.SourceId(
    "markdown-code-block-closure-incremental",
  )
  let initial = "```mbt\nlet x = 1\n"
  let parser = @loom.Parser(initial, @cst.language, source_id~)
  let updates = @markdown.DocumentUpdates()

  let doc0 = updates.update(parser.snapshot()).document()
  match doc0.root().children() {
    [block] =>
      assert_true(
        block.view()
        is @markdown.View::CodeBlock(
          value="let x = 1",
          kind=Fenced(info=Some("mbt"), closed=false),
        ),
      )
    _ => fail("expected single unclosed fenced CodeBlock")
  }

  let close_changes = @text_change.ChangeSet::without_source(
    old_length=initial.length(),
    edits=[
      @text_change.Edit::{
        start: initial.length(),
        end: initial.length(),
        text: "```\n",
      },
    ],
  )
  ignore(parser.apply_changes(close_changes))
  let doc1 = updates.update(parser.snapshot()).document()
  match doc1.root().children() {
    [block] =>
      assert_true(
        block.view()
        is @markdown.View::CodeBlock(
          value="let x = 1",
          kind=Fenced(info=Some("mbt"), closed=true),
        ),
      )
    _ => fail("expected single closed fenced CodeBlock after insert")
  }

  let closed_source = doc1.source()
  let reopen_changes = @text_change.ChangeSet::without_source(
    old_length=closed_source.length(),
    edits=[
      @text_change.Edit::{
        start: initial.length(),
        end: closed_source.length(),
        text: "",
      },
    ],
  )
  ignore(parser.apply_changes(reopen_changes))
  let doc2 = updates.update(parser.snapshot()).document()
  match doc2.root().children() {
    [block] =>
      assert_true(
        block.view()
        is @markdown.View::CodeBlock(
          value="let x = 1",
          kind=Fenced(info=Some("mbt"), closed=false),
        ),
      )
    _ => fail("expected single unclosed fenced CodeBlock after delete")
  }
}
