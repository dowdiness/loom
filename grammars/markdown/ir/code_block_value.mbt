///|
fn trim_trailing_line_ending(text : String) -> String {
  match text[:] {
    [.. line, '\r', '\n'] | [.. line, '\r' | '\n'] => line.to_owned()
    _ => text
  }
}

///|
fn syntax_root(node : @seam.SyntaxNode) -> @seam.SyntaxNode {
  for current = node {
    guard current.parent() is Some(parent) else { break current }
    continue parent
  }
}

///|
fn list_item_marker_token(node : @seam.SyntaxNode) -> @seam.SyntaxToken? {
  match node.token(@syntax.ListMarkerToken.to_raw()) {
    Some(marker) => Some(marker)
    None => node.token(@syntax.OrderedListMarkerToken.to_raw())
  }
}

///|
fn list_item_content_column_from_node(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32? {
  guard list_item_marker_token(node) is Some(marker) &&
    @line_metrics.list_marker_body_end_offset(
      marker.text().to_owned(),
      ordered=marker.kind() == @syntax.OrderedListMarkerToken.to_raw(),
    )
    is Some(body_end) else {
    return None
  }
  let body_end_offset = marker.start() + body_end
  let body_end_col = @line_metrics.visual_column_at_offset(
    source, body_end_offset,
  )
  let line_end = @line_metrics.line_end_offset(source, body_end_offset)
  if source[body_end_offset:line_end].is_blank() {
    return Some(body_end_col + 1)
  }
  let (_, content_col) = @line_metrics.leading_indent_end_offset_and_column(
    source, body_end_offset, body_end_col,
  )
  let padding = content_col - body_end_col
  // Five or more columns leave one for the marker; the rest is indented code.
  Some(body_end_col + (if padding is (1..<=4) { padding } else { 1 }))
}

///|
/// Content column of the innermost quote whose marker stands before `offset` on
/// its line, or 0. Only markers may stand there, not text.
fn quote_content_column_before(source : String, offset : Int32) -> Int32 {
  let line_start = @line_metrics.line_start_offset_before(source, offset)
  guard source[line_start:offset].rev_find(">") is Some(relative) else {
    return 0
  }
  let after_marker = line_start + relative + 1
  let column = @line_metrics.visual_column_at_offset(source, after_marker)
  match source.get_char(after_marker) {
    Some(' ' | '\t') => column + 1
    _ => column
  }
}

///|
/// Content column of the quote around `node`, or 0. Every line of a quote may
/// put its marker at another column, so this measures the line on which the
/// block that holds the node starts.
fn quote_content_column(node : @seam.SyntaxNode, source : String) -> Int32 {
  for block = node {
    guard block.parent() is Some(parent) else { break 0 }
    match @syntax.SyntaxKind::from_raw(parent.kind()) {
      BlockQuoteNode | ListItemNode | UnorderedListNode | OrderedListNode =>
        break quote_content_column_before(source, block.start())
      _ => continue parent
    }
  }
}

///|
/// Content column of the nearest container relative to the quote around it.
fn container_indent_in_quote(node : @seam.SyntaxNode, source : String) -> Int32 {
  for current = node.parent() {
    guard current is Some(parent) else { break 0 }
    let column = match @syntax.SyntaxKind::from_raw(parent.kind()) {
      BlockQuoteNode => break 0
      ListItemNode => list_item_content_column_from_node(parent, source)
      _ => None
    }
    guard column is Some(column) else { continue parent.parent() }
    break column - quote_content_column(parent, source)
  }
}

///|
fn nearest_container_content_column(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32 {
  quote_content_column(node, source) + container_indent_in_quote(node, source)
}

///|
fn enclosing_quote_depth(node : @seam.SyntaxNode) -> Int32 {
  for current = node.parent(), depth = 0 {
    guard current is Some(parent) else { break depth }
    let is_quote = parent.kind() == @syntax.BlockQuoteNode.to_raw()
    continue parent.parent(), if is_quote { depth + 1 } else { depth }
  }
}

///|
/// A fence-looking opener is still indented code when it starts at least four
/// columns past the nearest list or block-quote content column. Container-owned
/// fences at 0–3 relative columns stay fenced.
fn code_block_is_indented_fence(
  node : @seam.SyntaxNode,
  source : String,
) -> Bool {
  fenced_code_block_structural_indent(node, source) >=
  nearest_container_content_column(node, source) + 4
}

///|
fn trim_code_boundary_newlines(value : String, fenced~ : Bool) -> String {
  let content = match value[:] {
    ['\n', .. rest] => rest
    all => all
  }
  let trimmed = match content {
    [.. rest, '\n'] if fenced => rest
    _ if fenced => content
    // Blank lines after an indented-code line terminate the block but are not
    // part of its value; fenced blocks preserve their final content newline.
    _ => content.trim_end(chars="\n")
  }
  trimmed.to_owned()
}

///|
fn fenced_code_block_structural_indent(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32 {
  node
  .token(@syntax.CodeFenceOpenToken.to_raw())
  .map_or(0, opening => {
    @line_metrics.visual_column_at_offset(source, opening.start())
  })
}

///|
fn fenced_code_block_value(node : @seam.SyntaxNode, source : String) -> String {
  let structural_indent = if source.length() > 0 {
    fenced_code_block_structural_indent(node, source)
  } else {
    0
  }
  let buf = StringBuilder()
  let mut in_code = false
  for token in node.direct_tokens() {
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      CodeFenceOpenToken => in_code = true
      CodeFenceCloseToken => in_code = false
      CodeTextToken if in_code && structural_indent == 0 =>
        buf.write_stringview(token.text())
      CodeTextToken if in_code =>
        buf.write_string(
          strip_container_columns(
            source,
            token,
            structural_indent,
            token.text().to_owned(),
          ),
        )
      NewlineToken | BlankLineToken if in_code => buf.write_string("\n")
      _ => ()
    }
  }
  trim_code_boundary_newlines(buf.to_string(), fenced=true)
}

///|
fn indented_code_block_value(
  node : @seam.SyntaxNode,
  source : String,
) -> String {
  let quote_depth = enclosing_quote_depth(node)
  let code_indent = container_indent_in_quote(node, source) + 4
  let mut code_column = quote_content_column(node, source) + code_indent
  // Markers of the enclosing quotes still to come on the current line. The
  // first line's stand in front of the node.
  let mut prefix_markers = 0
  let buf = StringBuilder()
  let line = StringBuilder()
  let mut line_start : @seam.SyntaxToken? = None
  let mut in_code = false
  fn flush_line() -> Unit {
    guard line_start is Some(token) else { return }
    buf.write_string(
      strip_container_columns(source, token, code_column, line.to_string()),
    )
    line.reset()
    line_start = None
  }
  for token in node.direct_tokens() {
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      IndentationToken if prefix_markers > 0 => ()
      BlockQuoteMarkerToken if prefix_markers > 0 => {
        prefix_markers -= 1
        code_column = quote_content_column_before(source, token.end()) +
          code_indent
      }
      IndentationToken
      | HtmlBlockOpenToken
      | HtmlTextToken
      | CodeFenceOpenToken
      | CodeTextToken
      | CodeFenceCloseToken
      | ListMarkerToken
      | OrderedListMarkerToken
      | StarToken
      | BacktickToken
      | TextToken => {
        in_code = true
        if line_start is None {
          line_start = Some(token)
        }
        let text = token.text().to_owned()
        let content = trim_trailing_line_ending(text)
        line.write_string(content)
        // The closing fence token holds its own line break.
        if content.length() < text.length() {
          flush_line()
          buf.write_string("\n")
          prefix_markers = quote_depth
        }
      }
      // The break of a line such as `>  `, whose last marker is code.
      BlankLineToken if line_start is Some(_) => {
        line.write_string(trim_trailing_line_ending(token.text().to_owned()))
        flush_line()
        buf.write_string("\n")
        prefix_markers = quote_depth
      }
      BlankLineToken if in_code => {
        let spaces = trim_trailing_line_ending(token.text().to_owned())
        if @line_metrics.count_leading_indent(spaces) >= 4 {
          buf.write_string(
            strip_container_columns(source, token, code_column, spaces),
          )
        }
        buf.write_string("\n")
        prefix_markers = quote_depth
      }
      NewlineToken if in_code => {
        flush_line()
        buf.write_string("\n")
        prefix_markers = quote_depth
      }
      _ if line_start is Some(_) => line.write_stringview(token.text())
      _ => ()
    }
  }
  flush_line()
  trim_code_boundary_newlines(buf.to_string(), fenced=false)
}
