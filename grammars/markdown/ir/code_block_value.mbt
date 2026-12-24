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
fn block_quote_content_column_from_node(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32? {
  guard node.token(@syntax.BlockQuoteMarkerToken.to_raw()) is Some(marker) else {
    return None
  }
  let text = marker.text().to_owned()
  guard @line_metrics.block_quote_marker_gt_offset(text) is Some(gt_offset) else {
    return None
  }
  let body_end_col = @line_metrics.visual_column_at_offset(
    source,
    marker.start() + gt_offset + 1,
  )
  if gt_offset + 1 < text.length() {
    Some(body_end_col + 1)
  } else {
    Some(body_end_col)
  }
}

///|
fn nearest_container_content_column(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32 {
  for current = node.parent() {
    guard current is Some(parent) else { break 0 }
    let column = match @syntax.SyntaxKind::from_raw(parent.kind()) {
      ListItemNode => list_item_content_column_from_node(parent, source)
      BlockQuoteNode => block_quote_content_column_from_node(parent, source)
      _ => None
    }
    guard column is Some(column) else { continue parent.parent() }
    break column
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
  let code_column = nearest_container_content_column(node, source) + 4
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
        line.write_stringview(token.text())
      }
      BlankLineToken if in_code => {
        flush_line()
        let spaces = trim_trailing_line_ending(token.text().to_owned())
        if @line_metrics.count_leading_indent(spaces) >= 4 {
          buf.write_string(
            strip_container_columns(source, token, code_column, spaces),
          )
        }
        buf.write_string("\n")
      }
      NewlineToken if in_code => {
        flush_line()
        buf.write_string("\n")
      }
      _ if line_start is Some(_) => line.write_stringview(token.text())
      _ => ()
    }
  }
  flush_line()
  trim_code_boundary_newlines(buf.to_string(), fenced=false)
}
