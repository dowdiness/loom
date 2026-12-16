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
  match node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) {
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
/// Position-independent HTML block content extraction for the @ast.Block projection.
fn html_block_value_green(node : @seam.CstNode) -> String {
  let buf = StringBuilder()
  let mut in_html = false
  for element in node.elements() {
    match element {
      @seam.CstElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.IndentationToken if !in_html =>
            buf.write_stringview(token.text())
          @syntax.IndentationToken => ()
          @syntax.HtmlBlockOpenToken => {
            in_html = true
            buf.write_stringview(token.text())
          }
          @syntax.HtmlTextToken | @syntax.TextToken if in_html =>
            buf.write_stringview(token.text())
          @syntax.NewlineToken if in_html => buf.write_string("\n")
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
  recurse : (@seam.CstNode) -> @ast.Block,
) -> @ast.Block {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    @syntax.DocumentNode => {
      let blocks : Array[@ast.Block] = []
      for child in node.children() {
        let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          child.kind(),
        )
        // Skip BlankLine nodes at document level (they're structural separators)
        match child_kind {
          @syntax.HeadingNode
          | @syntax.ParagraphNode
          | @syntax.BlockQuoteNode
          | @syntax.UnorderedListNode
          | @syntax.OrderedListNode
          | @syntax.CodeBlockNode
          | @syntax.HtmlBlockNode
          | @syntax.ThematicBreakNode
          | @syntax.ErrorNode => blocks.push(recurse(child))
          _ => () // skip BlankLine/Newline tokens at top level
        }
      }
      @ast.Block::Document(ReadOnlyArray::from_array(blocks))
    }
    @syntax.HeadingNode => {
      // Heading form is preserved by its CST token kind. Re-parse only the
      // level payload from delimiter text because CST tokens store raw text.
      let level = heading_depth_from_marker(node).unwrap_or(1)
      let inlines = convert_inline_children(node)
      @ast.Block::Heading(level, ReadOnlyArray::from_array(inlines))
    }
    @syntax.ParagraphNode => {
      let inlines = convert_inline_children_with_newline(node, " ")
      @ast.Block::Paragraph(ReadOnlyArray::from_array(inlines))
    }
    @syntax.BlockQuoteNode =>
      @ast.Block::Paragraph([
        @ast.Inline::Text(trim_trailing_line_ending(node.text())),
      ])
    @syntax.UnorderedListNode =>
      @ast.Block::UnorderedList(
        ReadOnlyArray::from_iter(node.children().map(recurse)),
      )
    @syntax.OrderedListNode => {
      let items = node.children().map(recurse).to_array()
      let marker = match items {
        [OrderedListItem(_, marker), ..] => marker
        _ => None
      }
      @ast.Block::OrderedList(ReadOnlyArray::from_array(items), marker)
    }
    @syntax.ListItemNode => {
      let inlines = convert_direct_inline_children_with_newline(node, "\n")
      match node.token_of_kind(@syntax.OrderedListMarkerToken.to_raw()) {
        Some(token) =>
          @ast.Block::OrderedListItem(
            ReadOnlyArray::from_array(inlines),
            @token.OrderedListMarker::from_text(token.text().to_owned()),
          )
        None =>
          @ast.Block::UnorderedListItem(ReadOnlyArray::from_array(inlines))
      }
    }
    @syntax.CodeBlockNode =>
      @ast.Block::CodeBlock(
        code_block_info_string(node),
        code_block_value_without_source(node),
      )
    @syntax.HtmlBlockNode => @ast.Block::HtmlBlock(html_block_value_green(node))
    @syntax.ThematicBreakNode =>
      @ast.Block::Paragraph([
        @ast.Inline::Text(trim_trailing_line_ending(node.text())),
      ])
    @syntax.ErrorNode => @ast.Block::Error(RECOVERED_PARSE_ERROR)
    _ => @ast.Block::Error("unknown node: " + kind.to_string())
  }
}
