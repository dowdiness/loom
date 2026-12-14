///|
/// Collect the text of all leaf tokens in a CST (depth-first) via SyntaxNode.
fn collect_leaf_texts(node : @seam.SyntaxNode) -> String {
  let parts : Array[String] = []
  fn walk(n : @seam.SyntaxNode) -> Unit {
    for elem in n.elements() {
      match elem {
        @seam.SyntaxElement::Token(t) => parts.push(t.text().to_owned())
        @seam.SyntaxElement::Node(child) => walk(child)
      }
    }
  }

  walk(node)
  parts.join("")
}

///|
fn assert_source_fidelity(
  source_id : @diagnostic.SourceId,
  source : String,
) -> Unit raise {
  let (cst, _) = @markdown.parse_cst(source_id, source)
  let syntax = @seam.SyntaxNode::from_cst(cst)
  inspect(collect_leaf_texts(syntax) == source, content="true")
}

///|
test "source fidelity: heading" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-heading"),
    "# Hello\n",
  )
}

///|
test "source fidelity: paragraph with bold" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-bold-paragraph"),
    "Hello **bold** world\n",
  )
}

///|
test "source fidelity: code block" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-code-block"),
    "```python\nx = 1\n```\n",
  )
}

///|
test "source fidelity: mixed document" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-mixed-document"),
    "# Title\n\nText here\n\n- item one\n- item two\n\n```\ncode\n```\n",
  )
}

///|
test "source fidelity: list" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-list"),
    "- one\n- two\n",
  )
}

///|
test "source fidelity: link with balanced parentheses" {
  assert_source_fidelity(
    @diagnostic.SourceId("markdown-source-fidelity-balanced-link"),
    "[wiki](page_(C).html)\n",
  )
}
