///|
fn trim_trailing_line_ending(text : String) -> String {
  if text.has_suffix("\r\n") {
    text[:text.length() - 2].to_owned()
  } else if text.has_suffix("\r") || text.has_suffix("\n") {
    text[:text.length() - 1].to_owned()
  } else {
    text
  }
}

///|
fn code_block_info_string(node : @seam.CstNode) -> String {
  match node.direct_token_of_kind(CodeFenceOpenToken.to_raw()) {
    Some(fence_tok) => {
      let text = fence_tok.text()
      guard text.length() > 0 else { return "" }
      let fence_cu = text.code_unit_at(0)
      let mut i = 1
      while i < text.length() && text.code_unit_at(i) == fence_cu {
        i += 1
      }
      if i < text.length() {
        text[i:].to_owned()
      } else {
        ""
      }
    }
    None => ""
  }
}

///|
/// Position-independent HTML block content extraction for the Block projection.
fn html_block_value_green(node : @seam.CstNode) -> String {
  let buf = StringBuilder()
  let mut in_html = false
  for element in node.children() {
    match element {
      @seam.CstElement::Token(token) => {
        let token_kind : SyntaxKind = @seam.FromRawKind::from_raw(token.kind)
        match token_kind {
          IndentationToken if !in_html => buf.write_stringview(token.text())
          IndentationToken => ()
          HtmlBlockOpenToken => {
            in_html = true
            buf.write_stringview(token.text())
          }
          HtmlTextToken | TextToken if in_html =>
            buf.write_stringview(token.text())
          NewlineToken if in_html => buf.write_string("\n")
          _ => ()
        }
      }
      _ => ()
    }
  }
  buf.to_string()
}

///|
/// Algebra for the structurally memoized compatibility fold on green `CstNode`.
/// Source-sensitive lowering uses `fold_markdown_syntax_with_source` instead.
pub fn markdown_fold_node(
  node : @seam.CstNode,
  recurse : (@seam.CstNode) -> Block,
) -> Block {
  let kind : SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    DocumentNode => {
      let blocks : Array[Block] = []
      for child in node.child_nodes() {
        let child_kind : SyntaxKind = @seam.FromRawKind::from_raw(child.kind())
        // Skip BlankLine nodes at document level (they're structural separators)
        match child_kind {
          HeadingNode
          | ParagraphNode
          | BlockQuoteNode
          | UnorderedListNode
          | OrderedListNode
          | CodeBlockNode
          | HtmlBlockNode
          | ThematicBreakNode
          | ErrorNode => blocks.push(recurse(child))
          _ => () // skip BlankLine/Newline tokens at top level
        }
      }
      Block::Document(ReadOnlyArray::from_array(blocks))
    }
    HeadingNode => {
      // Heading form is preserved by its CST token kind. Re-parse only the
      // level payload from delimiter text because CST tokens store raw text.
      let level = heading_depth_from_marker(node).unwrap_or(1)
      let inlines = convert_inline_children(node)
      Block::Heading(level, ReadOnlyArray::from_array(inlines))
    }
    ParagraphNode => {
      let inlines = convert_inline_children_with_newline(node, " ")
      Block::Paragraph(ReadOnlyArray::from_array(inlines))
    }
    BlockQuoteNode =>
      Block::Paragraph([Inline::Text(trim_trailing_line_ending(node.text()))])
    UnorderedListNode =>
      Block::UnorderedList(
        ReadOnlyArray::from_iter(node.child_nodes().map(recurse)),
      )
    OrderedListNode => {
      let items = node.child_nodes().map(recurse).to_array()
      let marker = match items {
        [OrderedListItem(_, marker), ..] => marker
        _ => None
      }
      Block::OrderedList(ReadOnlyArray::from_array(items), marker)
    }
    ListItemNode => {
      let inlines = convert_direct_inline_children_with_newline(node, "\n")
      match node.direct_token_of_kind(OrderedListMarkerToken.to_raw()) {
        Some(token) =>
          Block::OrderedListItem(
            ReadOnlyArray::from_array(inlines),
            ordered_list_marker_from_text(token.text().to_owned()),
          )
        None => Block::UnorderedListItem(ReadOnlyArray::from_array(inlines))
      }
    }
    CodeBlockNode =>
      Block::CodeBlock(
        code_block_info_string(node),
        code_block_value_without_source(node),
      )
    HtmlBlockNode => Block::HtmlBlock(html_block_value_green(node))
    ThematicBreakNode =>
      Block::Paragraph([Inline::Text(trim_trailing_line_ending(node.text()))])
    ErrorNode => Block::Error(RECOVERED_PARSE_ERROR)
    _ => Block::Error("unknown node: " + kind.to_string())
  }
}
