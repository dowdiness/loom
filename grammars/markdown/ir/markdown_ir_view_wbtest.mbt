///|
test "MarkdownIR public view exposes private unsupported nodes explicitly" {
  let origin = Origin(start=0, end=0)
  assert_eq(
    Node::unsupported("extension", origin).view(),
    View::Unsupported(message="extension"),
  )
}
