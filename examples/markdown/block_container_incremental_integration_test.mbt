///|

///|
/// Incremental vs full-parse parity for block-container edits.
fn assert_block_container_incremental_parity(
  label : String,
  source : String,
  edit : TestEdit,
  updated : String,
) -> Int32 raise {
  let source_id = @diagnostic.SourceId("markdown-block-container-decision-core")
  let incremental = @reactive.ReactiveParser(
    source_id, source, @markdown.markdown_language,
  )
  apply_test_edit(incremental, edit, updated)
  let fresh = @reactive.ReactiveParser(
    source_id, updated, @markdown.markdown_language,
  )
  let incremental_syntax = incremental.syntax_tree().read_or_abort()
  let fresh_syntax = fresh.syntax_tree().read_or_abort()
  let (direct_cst, direct_diagnostics) = try! @markdown.parse_cst(
    source_id, updated,
  )
  let direct_syntax = @seam.SyntaxNode::from_cst(direct_cst)
  assert_eq(incremental_syntax.cst_node(), direct_cst)
  assert_eq(fresh_syntax.cst_node(), direct_cst)
  assert_eq(
    @markdown.project_markdown_roles(incremental_syntax),
    @markdown.project_markdown_roles(fresh_syntax),
  )
  assert_eq(
    @markdown.project_markdown_roles(fresh_syntax),
    @markdown.project_markdown_roles(direct_syntax),
  )
  assert_eq(
    incremental.diagnostics().read_or_abort(),
    fresh.diagnostics().read_or_abort(),
  )
  assert_eq(fresh.diagnostics().read_or_abort(), direct_diagnostics)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  let incremental_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    incremental_syntax,
    incremental.diagnostics().read_or_abort(),
  )
  let fresh_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    fresh_syntax,
    fresh.diagnostics().read_or_abort(),
  )
  let direct_ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id, direct_syntax, direct_diagnostics,
  )
  assert_eq(incremental_ir, fresh_ir)
  assert_eq(fresh_ir, direct_ir)
  assert_eq(
    @markdown.experimental_markdown_ir_to_commonmark_html(incremental_ir),
    @markdown.experimental_markdown_ir_to_commonmark_html(fresh_ir),
  )
  assert_eq(
    @markdown.experimental_markdown_ir_to_commonmark_html(fresh_ir),
    @markdown.experimental_markdown_ir_to_commonmark_html(direct_ir),
  )
  markdown_incremental_edit_reuse_count(source_id, label, source, edit, updated)
}

///|
priv struct ContainerIndentationEditCase {
  label : String
  source : String
  edit : TestEdit
  updated : String
  expected_before_html : String
  expected_html : String
  assert_nonlocal_reparse : Bool
}

///|
fn direct_commonmark_html(
  source_id : @diagnostic.SourceId,
  source : String,
) -> String {
  let (cst, diagnostics) = try! @markdown.parse_cst(source_id, source)
  let ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
    source_id,
    @seam.SyntaxNode::from_cst(cst),
    diagnostics,
  )
  @markdown.experimental_markdown_ir_to_commonmark_html(ir)
}

///|
test "block container core: indentation boundary edits preserve fresh parser and lowering semantics" {
  let cases : Array[ContainerIndentationEditCase] = [
    {
      label: "empty item code threshold",
      source: "-\n     code\n",
      edit: TestEdit::insert("-\n".length(), 1),
      updated: "-\n      code\n",
      expected_before_html: "<ul>\n<li>code</li>\n</ul>\n",
      expected_html: "<ul>\n<li>\n<pre><code>code\n</code></pre>\n</li>\n</ul>\n",
      assert_nonlocal_reparse: true,
    },
    {
      label: "tab-expanded list continuation",
      source: "- foo\n\n\tbar\n",
      edit: TestEdit::insert("- foo\n\n\t".length(), 1),
      updated: "- foo\n\n\t\tbar\n",
      expected_before_html: "<ul>\n<li>\n<p>foo</p>\n<p>bar</p>\n</li>\n</ul>\n",
      expected_html: "<ul>\n<li>\n<p>foo</p>\n<pre><code>  bar\n</code></pre>\n</li>\n</ul>\n",
      assert_nonlocal_reparse: true,
    },
    {
      label: "tab-expanded block quote code",
      source: ">\tfoo\n",
      edit: TestEdit::insert(">\t".length(), 1),
      updated: ">\t\tfoo\n",
      expected_before_html: "<blockquote>\n<p>foo</p>\n</blockquote>\n",
      expected_html: "<blockquote>\n<pre><code>  foo\n</code></pre>\n</blockquote>\n",
      assert_nonlocal_reparse: true,
    },
    {
      label: "tab-expanded initial code",
      source: "-\tfoo\n",
      edit: TestEdit::insert("-\t".length(), 1),
      updated: "-\t\tfoo\n",
      expected_before_html: "<ul>\n<li>foo</li>\n</ul>\n",
      expected_html: "<ul>\n<li>\n<pre><code>  foo\n</code></pre>\n</li>\n</ul>\n",
      assert_nonlocal_reparse: false,
    },
    {
      label: "blank marker tail code threshold",
      source: "-   \n     code\n",
      edit: TestEdit::insert("-   \n".length(), 1),
      updated: "-   \n      code\n",
      expected_before_html: "<ul>\n<li>code</li>\n</ul>\n",
      expected_html: "<ul>\n<li>\n<pre><code>code\n</code></pre>\n</li>\n</ul>\n",
      assert_nonlocal_reparse: true,
    },
    {
      label: "quoted tab marker",
      source: ">  - foo\n",
      edit: TestEdit::new("> ".length(), 1, 1),
      updated: "> \t- foo\n",
      expected_before_html: "<blockquote>\n<ul>\n<li>foo</li>\n</ul>\n</blockquote>\n",
      expected_html: "<blockquote>\n<ul>\n<li>foo</li>\n</ul>\n</blockquote>\n",
      assert_nonlocal_reparse: false,
    },
    {
      label: "nonempty item code threshold",
      source: "- foo\n\n     code\n",
      edit: TestEdit::insert("- foo\n\n".length(), 1),
      updated: "- foo\n\n      code\n",
      expected_before_html: "<ul>\n<li>\n<p>foo</p>\n<p>code</p>\n</li>\n</ul>\n",
      expected_html: "<ul>\n<li>\n<p>foo</p>\n<pre><code>code\n</code></pre>\n</li>\n</ul>\n",
      assert_nonlocal_reparse: true,
    },
  ]
  for case in cases {
    let source_id = @diagnostic.SourceId(
      "markdown-container-indentation-edit-" + case.label,
    )
    assert_eq(
      direct_commonmark_html(source_id, case.source),
      case.expected_before_html,
    )
    assert_eq(
      direct_commonmark_html(source_id, case.updated),
      case.expected_html,
    )
    let reuse_count = assert_block_container_incremental_parity(
      case.label,
      case.source,
      case.edit,
      case.updated,
    )
    if case.assert_nonlocal_reparse {
      inspect(reuse_count != 1, content="true")
    }
    let parser = @reactive.ReactiveParser(
      source_id,
      case.source,
      @markdown.markdown_language,
    )
    apply_test_edit(parser, case.edit, case.updated)
    let syntax = parser.syntax_tree().read_or_abort()
    let ir = @markdown.experimental_markdown_ir_from_syntax_with_diagnostics(
      source_id,
      syntax,
      parser.diagnostics().read_or_abort(),
    )
    assert_eq(
      @markdown.experimental_markdown_ir_to_commonmark_html(ir),
      case.expected_html,
    )
  }
}

///|
test "block container core: migrated edit families match fresh semantic projections" {
  ignore(
    assert_block_container_incremental_parity(
      "block container indentation boundary",
      "paragraph\n   # heading\n",
      TestEdit::insert("paragraph\n".length(), " ".length()),
      "paragraph\n    # heading\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "block container blank-line boundary",
      "- one\n- two\n",
      TestEdit::insert("- one\n".length(), "\n".length()),
      "- one\n\n- two\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "block container blockquote lazy continuation",
      "> bar\n> baz\n",
      TestEdit::delete("> bar\n".length(), "> bar\n> ".length()),
      "> bar\nbaz\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "block container marker boundary",
      "- one\n- two\n- three\n",
      TestEdit::new("- one\n".length(), "-".length(), "*".length()),
      "- one\n* two\n- three\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "block container fence boundary",
      "`` text\nTail\n",
      TestEdit::insert("``".length(), "`".length()),
      "``` text\nTail\n",
    ),
  )
}
