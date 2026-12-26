///|
fn collect_code_block_nodes(
  node : @seam.SyntaxNode,
  code_blocks : Array[@seam.SyntaxNode],
) -> Unit {
  if node.kind() == @syntax.FencedCodeBlockNode.to_raw() ||
    node.kind() == @syntax.IndentedCodeBlockNode.to_raw() {
    code_blocks.push(node)
  }
  for child in node.children() {
    collect_code_block_nodes(child, code_blocks)
  }
}

///|
fn code_block_value_test_syntax(source : String) -> @seam.SyntaxNode {
  let (cst, diagnostics) = @cst.parse(
    @diagnostic.SourceId("markdown-code-block-value-performance"),
    source,
  )
  guard diagnostics.is_empty() else {
    abort("code-block performance fixture must parse without diagnostics")
  }
  @seam.SyntaxNode(cst)
}

///|
test "code block value: fenced corpus extracts values directly with source" {
  let source = StringBuilder::StringBuilder()
  for i = 0; i < 128; i = i + 1 {
    source.write_string("```moonbit\n")
    source.write_string("fn item_\{i}() -> Int { \{i} }\n")
    source.write_string("```\n")
  }
  let text = source.to_string()
  let syntax = code_block_value_test_syntax(text)
  let code_blocks : Array[@seam.SyntaxNode] = []
  collect_code_block_nodes(syntax, code_blocks)
  for code_block in code_blocks {
    let value = fenced_code_block_value(code_block, text)
    assert_true(value.has_prefix("fn item_"))
  }
  assert_eq(code_blocks.length(), 128)
}

///|
test "code block value: source-aware top-level fold preserves indented blocks" {
  let source = "    first\n\nparagraph\n\n    second\n"
  let syntax = code_block_value_test_syntax(source)
  let ir = from_syntax(
    @diagnostic.SourceId("markdown-code-block-value-performance"),
    syntax,
  )
  assert_eq(
    to_html(ir),
    "<pre><code>first\n</code></pre>\n<p>paragraph</p>\n<pre><code>second\n</code></pre>\n",
  )
}

///|
test "code block value: indented corpus extracts values directly with source" {
  let source = "    first\n\nparagraph\n\n    second\n"
  let syntax = code_block_value_test_syntax(source)
  let code_blocks : Array[@seam.SyntaxNode] = []
  collect_code_block_nodes(syntax, code_blocks)
  let values = code_blocks.map(fn(code_block) {
    indented_code_block_value(code_block, source)
  })
  assert_eq(values, ["first", "second"])
}
