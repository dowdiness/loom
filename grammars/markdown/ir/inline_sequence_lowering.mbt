///|
// Return raw, source-ordered inline children. Container whitespace and source
// facts must be settled before adding deferred reference-finalization markers.
//
// `elements` narrows the node to a part of it, such as a link's label.
// `skip_kind` drops the node's own delimiters. `direct_list_item` leaves block
// children to the item's flow lowering.
fn collect_inline_children(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  elements~ : Iter[@seam.SyntaxElement] = node.elements(),
  skip_kind? : @syntax.SyntaxKind,
  direct_list_item~ : Bool = false,
) -> Array[Node] {
  let children : Array[Node] = []
  let mut pending_newline : Origin? = None
  let mut adjacency = not_adjacent
  fn flush_newline() -> Bool {
    guard pending_newline is Some(origin) else { return false }
    flush_pending_inline_newline(children, origin, context.source)
    pending_newline = None
    true
  }
  fn push(child : Node) -> Unit {
    let starts_line = flush_newline()
    children.push(
      if starts_line {
        child.trim_text_start(" \t")
      } else {
        child
      },
    )
  }
  for element in elements {
    let previous = adjacency
    adjacency = not_adjacent
    match element {
      Token(token) =>
        match @syntax.SyntaxKind::from_raw(token.kind()) {
          kind if skip_kind == Some(kind) => ignore(flush_newline())
          TextToken if previous.ends_escaped && token.text() == ">" =>
            append_escaped_inline_delimiter_ir(
              children,
              ">",
              origin_from_token(token),
            )
          TextToken =>
            adjacency = push_inline_text_token(
              children,
              token,
              previous,
              can_join=pending_newline is None,
              push~,
            )
          BacktickToken =>
            adjacency = push_inline_backtick_token(
              children,
              token,
              previous,
              push~,
            )
          ErrorToken | ErrorNode => push(context.raw(token))
          NewlineToken => pending_newline = Some(origin_from_token(token))
          kind =>
            if delimiter_text(kind) is Some(text) {
              push(Node::text(text, origin_from_token(token)))
            }
        }
      Node(child) =>
        if !direct_list_item || child.kind() == @syntax.LinkNode.to_raw() {
          lower_inline_atoms(child, context).each(push)
        } else if lower_direct_inline_node(child, context) is Some(inline) {
          push(inline)
        }
    }
  }
  children
}
