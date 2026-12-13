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
/// Algebra core for CstFold: convert SyntaxNode to Block with an explicit
/// code-value capability.
fn markdown_fold_node_with_code_value(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> Block,
  code_value : (@seam.SyntaxNode) -> String,
) -> Block {
  let kind : SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    DocumentNode => {
      let blocks : Array[Block] = []
      for child in node.children() {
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
        ReadOnlyArray::from_array(node.children().map(recurse)),
      )
    OrderedListNode => {
      let items = node.children().map(recurse)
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
            ordered_list_marker_from_text(token.text()),
          )
        None => Block::UnorderedListItem(ReadOnlyArray::from_array(inlines))
      }
    }
    CodeBlockNode => {
      // Re-parse info string from CST token text (same reason as heading level above).
      let info = match node.direct_token_of_kind(CodeFenceOpenToken.to_raw()) {
        Some(fence_tok) => {
          let text = fence_tok.text()
          let i = match text.get_char(0) {
            Some(fence_character) =>
              count_fence_characters(text, 0, fence_character)
            None => 0
          }
          if i < text.length() {
            text[i:].to_owned()
          } else {
            ""
          }
        }
        None => ""
      }
      Block::CodeBlock(info, code_value(node))
    }
    HtmlBlockNode => Block::HtmlBlock(html_block_value(node, None))
    ThematicBreakNode =>
      Block::Paragraph([Inline::Text(trim_trailing_line_ending(node.text()))])
    ErrorNode => Block::Error(RECOVERED_PARSE_ERROR)
    _ => Block::Error("unknown node: " + kind.to_string())
  }
}

///|
/// Algebra for the structurally memoized compatibility fold. Source-sensitive
/// lowering uses `fold_markdown_syntax_with_source` instead.
pub fn markdown_fold_node(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> Block,
) -> Block {
  markdown_fold_node_with_code_value(
    node, recurse, code_block_value_without_source,
  )
}
