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
  let incremental = @loom.Parser(source, @cst.language, source_id~)
  apply_test_edit(incremental, edit, updated)
  let fresh = @loom.Parser(updated, @cst.language, source_id~)
  let incremental_syntax = incremental.snapshot().syntax
  let fresh_syntax = fresh.snapshot().syntax
  let (direct_cst, direct_diagnostics) = @cst.parse(source_id, updated)
  let direct_syntax = @seam.SyntaxNode(direct_cst)
  assert_eq(incremental_syntax.cst_node(), direct_cst)
  assert_eq(fresh_syntax.cst_node(), direct_cst)
  assert_eq(@roles.project(incremental_syntax), @roles.project(fresh_syntax))
  assert_eq(@roles.project(fresh_syntax), @roles.project(direct_syntax))
  assert_eq(incremental.snapshot().diagnostics, fresh.snapshot().diagnostics)
  assert_eq(fresh.snapshot().diagnostics, direct_diagnostics)
  assert_eq(parser_block_ast(incremental), parser_block_ast(fresh))
  let incremental_ir = @ir.from_syntax(
    source_id,
    incremental_syntax,
    diagnostics=incremental.snapshot().diagnostics,
  )
  let fresh_ir = @ir.from_syntax(
    source_id,
    fresh_syntax,
    diagnostics=fresh.snapshot().diagnostics,
  )
  let direct_ir = @ir.from_syntax(
    source_id,
    direct_syntax,
    diagnostics=direct_diagnostics,
  )
  assert_eq(incremental_ir, fresh_ir)
  assert_eq(fresh_ir, direct_ir)
  assert_eq(@ir.to_html(incremental_ir), @ir.to_html(fresh_ir))
  assert_eq(@ir.to_html(fresh_ir), @ir.to_html(direct_ir))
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
  let (cst, diagnostics) = @cst.parse(source_id, source)
  let ir = @ir.from_syntax(source_id, @seam.SyntaxNode(cst), diagnostics~)
  @ir.to_html(ir)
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
      edit: TestEdit("> ".length(), 1, 1),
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
    let parser = @loom.Parser(case.source, @cst.language, source_id~)
    apply_test_edit(parser, case.edit, case.updated)
    let syntax = parser.snapshot().syntax
    let ir = @ir.from_syntax(
      source_id,
      syntax,
      diagnostics=parser.snapshot().diagnostics,
    )
    assert_eq(@ir.to_html(ir), case.expected_html)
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
      TestEdit("- one\n".length(), "-".length(), "*".length()),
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

///|
test "block container core: container state transitions match full parse" {
  // Replacing `> ` with `>\t` shifts `  ``` ` from fenced code to indented code
  // without damaging the code-block tokens themselves.
  ignore(
    assert_block_container_incremental_parity(
      "quoted fenced code becomes indented code on tab",
      ">   ```\n> x\n> ```\n",
      TestEdit(">".length(), " ".length(), "\t".length()),
      ">\t  ```\n> x\n> ```\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "quoted indented code becomes fenced code on space",
      ">\t  ```\n> x\n> ```\n",
      TestEdit(">".length(), "\t".length(), " ".length()),
      ">   ```\n> x\n> ```\n",
    ),
  )
  // Moving an HTML block across root, blockquote, and list-item containers
  // changes its container state and reparses deferred continuation lines.
  ignore(
    assert_block_container_incremental_parity(
      "root HTML block enters blockquote",
      "<div>\n> foo\n",
      TestEdit::insert(0, "> ".length()),
      "> <div>\n> foo\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "blockquote HTML block returns to root",
      "> <div>\n> foo\n",
      TestEdit::delete(0, "> ".length()),
      "<div>\n> foo\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "list-item HTML block widens indent",
      "- <div>\n  foo\n",
      TestEdit::insert("-".length(), " ".length()),
      "-  <div>\n  foo\n",
    ),
  )
  // Widening an outer list item changes `ItemIndents::enclosing` inside a
  // nested list item's blockquote.
  ignore(
    assert_block_container_incremental_parity(
      "nested list-owned blockquote updates enclosing indent",
      "- - > foo\n  2. bar\n",
      TestEdit::insert("-".length(), " ".length()),
      "-  - > foo\n  2. bar\n",
    ),
  )
  // Shifting an outer blockquote's opening column keeps inner blocks reusable
  // because `BlockQuote(start_column~)` is node-local.
  let reused = assert_block_container_incremental_parity(
    "outer blockquote column shift reuses inner paragraph",
    "> foo\n>\n> bar\n",
    TestEdit::insert(0, " ".length()),
    " > foo\n>\n> bar\n",
  )
  inspect(reused > 0, content="true")
  // Editing an outer list marker changes which container owns the trailing
  // EOF-terminated paragraph, HTML block, indented code, or fenced code.
  ignore(
    assert_block_container_incremental_parity(
      "list-item task-marker paragraph becomes root paragraph",
      "- a\n\n  [ ] foo bar",
      TestEdit(0, 1, 1),
      "x a\n\n  [ ] foo bar",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "quoted list-item task-marker paragraph becomes blockquote paragraph",
      "> - a\n>\n>   [ ] foo bar",
      TestEdit("> ".length(), 1, 1),
      "> x a\n>\n>   [ ] foo bar",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "root invalid-angle paragraph enters list item",
      "x a\n\n  [*f*]: <b>(c)",
      TestEdit(0, 1, 1),
      "- a\n\n  [*f*]: <b>(c)",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "root HTML block enters list item",
      "x a\n\n  <b>\nd\n",
      TestEdit(0, 1, 1),
      "- a\n\n  <b>\nd\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "list-item indented code moves to root",
      "- a\n\n      code\n    x\n",
      TestEdit(0, 1, 1),
      "x a\n\n      code\n    x\n",
    ),
  )
  ignore(
    assert_block_container_incremental_parity(
      "quoted list-item fenced code moves to blockquote",
      "> - a\n>\n>   ```\n>   x\n> y\n",
      TestEdit("> ".length(), 1, 1),
      "> x a\n>\n>   ```\n>   x\n> y\n",
    ),
  )
}
