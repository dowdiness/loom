///|
// Return the inline children in source order. Text next to text is one node.
//
// `elements` narrows the node to a part of it, such as a link's label.
// `skip_kind` drops the node's own delimiters.
fn collect_inline_children(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  elements~ : Iter[@seam.SyntaxElement] = node.elements(),
  skip_kind? : @syntax.SyntaxKind,
) -> Array[Node] {
  let children : Array[Node] = []
  let mut pending_newline : Origin? = None
  // The text before the current token ends in a backslash that escapes it.
  let mut escapes_next = false
  fn flush_newline() -> Bool {
    guard pending_newline is Some(origin) else { return false }
    flush_pending_inline_newline(children, origin, context.source)
    pending_newline = None
    true
  }
  fn push(child : Node) -> Unit {
    let child = if flush_newline() {
      child.trim_text_start(" \t")
    } else {
      child
    }
    if child.node != Text("") {
      children.push(child)
    }
  }
  fn push_text(text : String, origin : Origin) -> Unit {
    if pending_newline is None {
      append_inline_text_ir(children, text, origin)
    } else {
      push(Node::text(text, origin))
    }
  }
  for element in elements {
    let escaped = escapes_next
    escapes_next = false
    match element {
      Token(token) =>
        match @syntax.SyntaxKind::from_raw(token.kind()) {
          kind if skip_kind == Some(kind) => ignore(flush_newline())
          kind if escaped &&
            (
              kind is BacktickToken ||
              (kind is TextToken && token.text() == ">")
            ) =>
            append_escaped_inline_delimiter_ir(
              children,
              token.text().to_owned(),
              origin_from_token(token),
            )
          TextToken => {
            let text = token.text().to_owned()
            push_text(
              @unicode.strip_backslash_escapes(text),
              origin_from_token(token),
            )
            escapes_next = @line_metrics.text_ends_with_odd_backslashes(text)
          }
          BacktickToken =>
            push_text(token.text().to_owned(), origin_from_token(token))
          ErrorToken | ErrorNode => push(context.raw(token))
          NewlineToken => pending_newline = Some(origin_from_token(token))
          kind =>
            if delimiter_text(kind) is Some(text) {
              push_text(text, origin_from_token(token))
            }
        }
      Node(child) if child.kind() == @syntax.InlineHtmlNode.to_raw() => {
        // The lexer takes a line that looks like an HTML block whole, and the
        // blanks at its end can still make a hard break.
        let text = child.text()
        let html_width = text.trim_end(chars=" \t").length()
        let html_end = child.start() + html_width
        push(lower_inline_html(child, context.source, html_end))
        if html_width < text.length() {
          push_text(
            text[html_width:].to_owned(),
            Origin(start=html_end, end=child.end()),
          )
        }
      }
      Node(child) => push(lower_inline_node(child, context))
    }
  }
  children
}
