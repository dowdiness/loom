///|
priv struct TestEdit {
  start : Int32
  old_len : Int32
  new_len : Int32
}

///|
fn TestEdit::TestEdit(
  start : Int32,
  old_len : Int32,
  new_len : Int32,
) -> TestEdit {
  { start, old_len, new_len, }
}

///|
fn apply_test_edit(
  parser : @loom.Parser,
  edit : TestEdit,
  new_source : String,
) -> Unit {
  let old_source = parser.snapshot().source
  let inserted = new_source
    .unsafe_view(start=edit.start, end=edit.start + edit.new_len)
    .to_owned()
  let changes = @text_change.ChangeSet::without_source(
    old_length=old_source.length(),
    edits=[
      @text_change.Edit::{
        start: edit.start,
        end: edit.start + edit.old_len,
        text: inserted,
      },
    ],
  ) catch {
    e => abort("invalid TestEdit: " + @debug.to_string(e))
  }
  ignore(
    parser.apply_changes(changes) catch {
      e => abort("apply_changes failed: " + @debug.to_string(e))
    },
  )
}

///|
fn markdown_test_roles(
  source_id : @diagnostic.SourceId,
  source : String,
) -> ReadOnlyArray[@roles.RoleSpan] {
  let parser = @loom.Parser(source, @cst.language, source_id~)
  @roles.project(parser.snapshot().syntax)
}

///|
fn markdown_test_observations(
  spans : ArrayView[@roles.RoleSpan],
) -> Array[(@roles.Role, Int32, Int32)] {
  spans.map(span => (span.role(), span.start(), span.end()))
}

///|
fn markdown_test_find_link_node(node : @seam.SyntaxNode) -> @seam.SyntaxNode? {
  if @syntax.SyntaxKind::from_raw(node.kind()) == LinkNode {
    return Some(node)
  }
  for element in node.elements() {
    match element {
      Node(child) =>
        match markdown_test_find_link_node(child) {
          Some(link_node) => return Some(link_node)
          None => ()
        }
      Token(_) => ()
    }
  }
  None
}

///|
test "markdown roles heading marker and UTF-16 text" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-heading-utf16"),
    "## café 😀\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (HeadingMarker, 0, 3),
    (HeadingText, 3, 10),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected heading marker and UTF-16 text spans")
  }
}

///|
test "markdown roles preserve the shared role for setext underlines" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-setext-underline"),
    "Title\n---\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (HeadingText, 0, 5),
    (HeadingMarker, 6, 9),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected setext underline to retain the heading marker role")
  }
}

///|
test "markdown roles unordered and ordered list marker and content" {
  let source_id = @diagnostic.SourceId("markdown-roles-list-markers")
  let unordered = markdown_test_roles(source_id, "- item\n")
  let ordered = markdown_test_roles(source_id, "1. item\n")
  guard markdown_test_observations(unordered) ==
    [(ListMarker, 0, 2), (ListContent, 2, 6)] else {
    fail("expected unordered list marker and content spans")
  }
  guard markdown_test_observations(ordered) ==
    [(ListMarker, 0, 3), (ListContent, 3, 7)] else {
    fail("expected ordered list marker and content spans")
  }
}

///|
test "markdown roles fenced code delimiters and content" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-fenced-code"),
    "```js\ncode\n```\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (CodeFenceDelimiter, 0, 5),
    (CodeFenceContent, 6, 10),
    (CodeFenceDelimiter, 11, 15),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected fenced code delimiter and content spans")
  }
}

///|
test "markdown roles inline code delimiter and content" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-inline-code"),
    "`code`\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (InlineCodeDelimiter, 0, 1),
    (InlineCodeContent, 1, 5),
    (InlineCodeDelimiter, 5, 6),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected inline code delimiter and content spans")
  }
}

///|
test "markdown roles inline code closed behind a backslash" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-inline-code-backslash"),
    "``a\\``\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (InlineCodeDelimiter, 0, 2),
    (InlineCodeContent, 2, 4),
    (InlineCodeDelimiter, 4, 6),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected one delimiter span for the whole closing run")
  }
}

///|
test "markdown roles escaped delimiters are text like any other" {
  for
    case in [
      ("# \\>\\`\n", @roles.Role::HeadingText, 2),
      ("- \\>\\`\n", ListContent, 2),
    ] {
    let (source, role, start) = case
    let roles = markdown_test_roles(
      @diagnostic.SourceId("markdown-roles-escaped-delimiters"),
      source,
    )
    debug_inspect(
      markdown_test_observations(roles)[1:].to_owned() ==
      [
        for i in 0..<4 => (role, start + i, start + i + 1)
      ],
      content="true",
    )
  }
}

///|
test "markdown roles backticks inside inline code are content" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-inline-code-backticks"),
    "``a`b``\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (InlineCodeDelimiter, 0, 2),
    (InlineCodeContent, 2, 3),
    (InlineCodeContent, 3, 4),
    (InlineCodeContent, 4, 5),
    (InlineCodeDelimiter, 5, 7),
  ]
  debug_inspect(markdown_test_observations(roles) == expected, content="true")
}

///|
test "markdown roles bold and italic delimiters and content" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-emphasis"),
    "**bold** and *italic*\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (EmphasisDelimiter, 0, 2),
    (EmphasisContent, 2, 6),
    (EmphasisDelimiter, 6, 8),
    (EmphasisDelimiter, 13, 14),
    (EmphasisContent, 14, 20),
    (EmphasisDelimiter, 20, 21),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected emphasis delimiter and content spans")
  }
}

///|
test "markdown roles classify underscore delimiters with exact spans" {
  let source_id = @diagnostic.SourceId("markdown-roles-underscore-delimiters")
  let cases : Array[(String, Array[(@roles.Role, Int32, Int32)])] = [
    (
      "_foo_\n",
      [
        (EmphasisDelimiter, 0, 1),
        (EmphasisContent, 1, 4),
        (EmphasisDelimiter, 4, 5),
      ],
    ),
    (
      "__foo__\n",
      [
        (EmphasisDelimiter, 0, 2),
        (EmphasisContent, 2, 5),
        (EmphasisDelimiter, 5, 7),
      ],
    ),
  ]
  for case in cases {
    let (source, expected) = case
    guard markdown_test_observations(markdown_test_roles(source_id, source)) ==
      expected else {
      fail("expected exact underscore emphasis role spans")
    }
  }
}

///|
test "markdown roles distinguish literal and consumed run portions" {
  let source_id = @diagnostic.SourceId("markdown-roles-run-portions")
  let commonmark_412 : Array[(@roles.Role, Int32, Int32)] = [
    (EmphasisDelimiter, 0, 1),
    (EmphasisContent, 1, 4),
    (EmphasisContent, 4, 5),
    (EmphasisContent, 5, 6),
    (EmphasisContent, 6, 9),
    (EmphasisDelimiter, 9, 10),
  ]
  guard markdown_test_observations(
      markdown_test_roles(source_id, "*foo**bar*\n"),
    ) ==
    commonmark_412 else {
    fail("expected CommonMark 412 interior stars to have content roles")
  }

  let partial_opener : Array[(@roles.Role, Int32, Int32)] = [
    (EmphasisDelimiter, 1, 3),
    (EmphasisContent, 3, 6),
    (EmphasisDelimiter, 6, 8),
  ]
  guard markdown_test_observations(markdown_test_roles(source_id, "***foo**\n")) ==
    partial_opener else {
    fail("expected CommonMark 444 residual opener star to stay unclassified")
  }

  let partial_closer : Array[(@roles.Role, Int32, Int32)] = [
    (EmphasisDelimiter, 0, 2),
    (EmphasisContent, 2, 5),
    (EmphasisDelimiter, 5, 7),
  ]
  guard markdown_test_observations(markdown_test_roles(source_id, "**foo***\n")) ==
    partial_closer else {
    fail("expected CommonMark 446 residual closer star to stay unclassified")
  }
}

///|
test "markdown roles link punctuation label and balanced destination" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-balanced-link"),
    "[text](page_(C).html)\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (Punctuation, 0, 1),
    (LinkText, 1, 5),
    (Punctuation, 5, 6),
    (Punctuation, 6, 7),
    (LinkDestination, 7, 12),
    (LinkDestination, 12, 13),
    (LinkDestination, 13, 14),
    (LinkDestination, 14, 15),
    (LinkDestination, 15, 20),
    (Punctuation, 20, 21),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected link label, punctuation, and balanced destination spans")
  }
}

///|
test "markdown roles project a LinkNode directly like its document root" {
  let source_id = @diagnostic.SourceId("markdown-roles-direct-link-node")
  let parser = @loom.Parser(
    "[text](page_(C).html)\n",
    @cst.language,
    source_id~,
  )
  let root = parser.snapshot().syntax
  let root_roles = @roles.project(root)
  guard markdown_test_find_link_node(root) is Some(link_node) else {
    fail("expected parsed link subtree")
  }
  let direct_roles = @roles.project(link_node)
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (Punctuation, 0, 1),
    (LinkText, 1, 5),
    (Punctuation, 5, 6),
    (Punctuation, 6, 7),
    (LinkDestination, 7, 12),
    (LinkDestination, 12, 13),
    (LinkDestination, 13, 14),
    (LinkDestination, 14, 15),
    (LinkDestination, 15, 20),
    (Punctuation, 20, 21),
  ]
  guard direct_roles == root_roles &&
    markdown_test_observations(direct_roles) == expected else {
    fail("expected direct LinkNode projection to match the complete root spans")
  }
}

///|
test "markdown roles leave unmatched emphasis as ordinary text" {
  let source_id = @diagnostic.SourceId("markdown-roles-unmatched-emphasis")
  let parser = @loom.Parser("**unclosed\n", @cst.language, source_id~)
  let roles = @roles.project(parser.snapshot().syntax)
  let expected : Array[(@roles.Role, Int32, Int32)] = []
  guard markdown_test_observations(roles) == expected else {
    fail("expected no recovery role for literal unmatched emphasis")
  }
}

///|
test "markdown roles omit block quote wrapper but project supported descendants" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-blockquote-descendants"),
    "> # heading\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (HeadingMarker, 2, 4),
    (HeadingText, 4, 11),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected block quote marker omission with nested heading roles")
  }
}

///|
test "markdown roles omit unsupported thematic break and HTML wrappers" {
  let source_id = @diagnostic.SourceId("markdown-roles-unsupported-wrappers")
  let thematic_break = markdown_test_roles(source_id, "---\n")
  let html = markdown_test_roles(source_id, "<div>\ntext\n</div>\n")
  guard thematic_break.is_empty() && html.is_empty() else {
    fail("expected unsupported wrapper constructs to produce no roles")
  }
}

///|
test "markdown role exports use stable lower-kebab names" {
  let source_id = @diagnostic.SourceId("markdown-role-export-names")
  let sources = [
    "## text\n", "- item\n", "```js\ncode\n```\n", "`code`\n", "**bold**\n", "[text](page)\n",
    "**unclosed\n",
  ]
  let actual = sources.map(source => {
    @roles.export_json(markdown_test_roles(source_id, source)).stringify()
  })
  let expected = [
    "[{\"start\":0,\"end\":3,\"role\":\"heading-marker\"},{\"start\":3,\"end\":7,\"role\":\"heading-text\"}]",
    "[{\"start\":0,\"end\":2,\"role\":\"list-marker\"},{\"start\":2,\"end\":6,\"role\":\"list-content\"}]",
    "[{\"start\":0,\"end\":5,\"role\":\"code-fence-delimiter\"},{\"start\":6,\"end\":10,\"role\":\"code-fence-content\"},{\"start\":11,\"end\":15,\"role\":\"code-fence-delimiter\"}]",
    "[{\"start\":0,\"end\":1,\"role\":\"inline-code-delimiter\"},{\"start\":1,\"end\":5,\"role\":\"inline-code-content\"},{\"start\":5,\"end\":6,\"role\":\"inline-code-delimiter\"}]",
    "[{\"start\":0,\"end\":2,\"role\":\"emphasis-delimiter\"},{\"start\":2,\"end\":6,\"role\":\"emphasis-content\"},{\"start\":6,\"end\":8,\"role\":\"emphasis-delimiter\"}]",
    "[{\"start\":0,\"end\":1,\"role\":\"punctuation\"},{\"start\":1,\"end\":5,\"role\":\"link-text\"},{\"start\":5,\"end\":6,\"role\":\"punctuation\"},{\"start\":6,\"end\":7,\"role\":\"punctuation\"},{\"start\":7,\"end\":11,\"role\":\"link-destination\"},{\"start\":11,\"end\":12,\"role\":\"punctuation\"}]",
    "[]",
  ]
  guard actual == expected else {
    fail("expected stable lower-kebab names from projected JSON fixtures")
  }
}

///|
test "markdown role exports preserve exact source order" {
  let exported = @roles.export_json(
    markdown_test_roles(
      @diagnostic.SourceId("markdown-role-export-source-order"),
      "[text](page_(C).html)\n",
    ),
  )
  inspect(
    exported.stringify(),
    content=(
      #|[{"start":0,"end":1,"role":"punctuation"},{"start":1,"end":5,"role":"link-text"},{"start":5,"end":6,"role":"punctuation"},{"start":6,"end":7,"role":"punctuation"},{"start":7,"end":12,"role":"link-destination"},{"start":12,"end":13,"role":"link-destination"},{"start":13,"end":14,"role":"link-destination"},{"start":14,"end":15,"role":"link-destination"},{"start":15,"end":20,"role":"link-destination"},{"start":20,"end":21,"role":"punctuation"}]
    ),
  )
}

///|
test "markdown role spans after edit match fresh parser" {
  let source_id = @diagnostic.SourceId("markdown-role-spans-after-edit")
  let source = "# Hello\n"
  let updated = "## World\n"
  let parser = @loom.Parser(source, @cst.language, source_id~)
  apply_test_edit(parser, TestEdit(0, 8, 9), updated)
  let incremental_roles = @roles.project(parser.snapshot().syntax)
  let fresh_parser = @loom.Parser(updated, @cst.language, source_id~)
  let fresh_roles = @roles.project(fresh_parser.snapshot().syntax)
  guard incremental_roles == fresh_roles else {
    fail("expected edited Markdown role spans to match a fresh parser")
  }
}

///|
test "markdown roles use node-local precedence in heading text" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-heading-precedence"),
    "## café **bold** 😀\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (HeadingMarker, 0, 3),
    (HeadingText, 3, 8),
    (EmphasisDelimiter, 8, 10),
    (EmphasisContent, 10, 14),
    (EmphasisDelimiter, 14, 16),
    (HeadingText, 16, 19),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected nested emphasis roles to override heading text locally")
  }
}

///|
test "markdown roles use node-local precedence in list content" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-list-precedence"),
    "- café **bold** 😀\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (ListMarker, 0, 2),
    (ListContent, 2, 7),
    (EmphasisDelimiter, 7, 9),
    (EmphasisContent, 9, 13),
    (EmphasisDelimiter, 13, 15),
    (ListContent, 15, 18),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected nested emphasis roles to override list content locally")
  }
}

///|
test "markdown roles use node-local precedence in link label text" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-link-precedence"),
    "[café **bold** 😀](dest)\n",
  )
  let expected : Array[(@roles.Role, Int32, Int32)] = [
    (Punctuation, 0, 1),
    (LinkText, 1, 6),
    (EmphasisDelimiter, 6, 8),
    (EmphasisContent, 8, 12),
    (EmphasisDelimiter, 12, 14),
    (LinkText, 14, 17),
    (Punctuation, 17, 18),
    (Punctuation, 18, 19),
    (LinkDestination, 19, 23),
    (Punctuation, 23, 24),
  ]
  guard markdown_test_observations(roles) == expected else {
    fail("expected nested emphasis roles to override link text locally")
  }
}

///|
test "markdown roles list item task syntax remains pure CST ListContent" {
  let roles = markdown_test_roles(
    @diagnostic.SourceId("markdown-roles-list-task-cst"),
    "- [x] foo\n",
  )
  guard markdown_test_observations(roles) ==
    [
      (ListMarker, 0, 2),
      (ListContent, 2, 3),
      (ListContent, 3, 4),
      (ListContent, 4, 5),
      (ListContent, 5, 9),
    ] else {
    fail("expected pure CommonMark CST ListContent spans for task syntax")
  }
}
