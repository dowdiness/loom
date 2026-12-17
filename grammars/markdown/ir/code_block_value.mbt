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
fn syntax_root(node : @seam.SyntaxNode) -> @seam.SyntaxNode {
  for current = node {
    match current.parent() {
      Some(parent) => continue parent
      None => break current
    }
  }
}

///|
fn list_item_marker_token(node : @seam.SyntaxNode) -> @seam.SyntaxToken? {
  match node.token_of_kind(@syntax.ListMarkerToken.to_raw()) {
    Some(marker) => Some(marker)
    None => node.token_of_kind(@syntax.OrderedListMarkerToken.to_raw())
  }
}

///|
fn list_item_content_column_from_node(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32? {
  guard list_item_marker_token(node) is Some(marker) else { return None }
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(marker.kind())
  let ordered = match kind {
    @syntax.OrderedListMarkerToken => true
    _ => false
  }
  guard @line_metrics.list_marker_body_end_offset(
      marker.text().to_owned(),
      ordered~,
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
  if padding == 0 {
    Some(body_end_col + 1)
  } else if padding <= 4 {
    Some(body_end_col + padding)
  } else {
    Some(body_end_col + 1)
  }
}

///|
fn block_quote_content_column_from_node(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32? {
  guard node.token_of_kind(@syntax.BlockQuoteMarkerToken.to_raw())
    is Some(marker) else {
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
    match current {
      Some(parent) => {
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          parent.kind(),
        )
        match kind {
          @syntax.ListItemNode =>
            match list_item_content_column_from_node(parent, source) {
              Some(col) => break col
              None => continue parent.parent()
            }
          @syntax.BlockQuoteNode =>
            match block_quote_content_column_from_node(parent, source) {
              Some(col) => break col
              None => continue parent.parent()
            }
          _ => continue parent.parent()
        }
      }
      None => break 0
    }
  }
}

///|
fn strip_indented_code_line(
  node : @seam.SyntaxNode,
  source : String,
  first_token : @seam.SyntaxToken,
  text : String,
) -> String {
  let token_col = @line_metrics.visual_column_at_offset(
    source,
    first_token.start(),
  )
  let required_col = nearest_container_content_column(node, source) + 4
  @line_metrics.strip_visual_columns(
    text,
    token_col,
    (required_col - token_col).max(0),
  )
}

///|
fn blank_line_spaces(text : String) -> String {
  trim_trailing_line_ending(text)
}

///|
/// A fence-looking opener is still indented code when it starts at least four
/// columns past the nearest list or block-quote content column. Container-owned
/// fences at 0–3 relative columns stay fenced.
fn code_block_is_indented_form(
  node : @seam.SyntaxNode,
  source : String,
) -> Bool {
  match node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) {
    Some(_) =>
      fenced_code_block_structural_indent(node, source) >=
      nearest_container_content_column(node, source) + 4
    None => true
  }
}

///|
fn trim_code_boundary_newlines(value : String, fenced~ : Bool) -> String {
  let without_leading = if value.has_prefix("\n") {
    value[1:].to_owned()
  } else {
    value
  }
  if fenced {
    if without_leading.has_suffix("\n") {
      without_leading[:without_leading.length() - 1].to_owned()
    } else {
      without_leading
    }
  } else {
    // Blank lines after an indented-code line terminate the block but are not
    // part of its value; fenced blocks preserve their final content newline.
    without_leading.trim_end(chars="\n"[:]).to_owned()
  }
}

///|
fn fenced_code_block_structural_indent(
  node : @seam.SyntaxNode,
  source : String,
) -> Int32 {
  match node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) {
    Some(opening) =>
      @line_metrics.visual_column_at_offset(source, opening.start())
    None => 0
  }
}

///|
fn fenced_code_block_value(node : @seam.SyntaxNode, source : String) -> String {
  let buf = StringBuilder::StringBuilder()
  let structural_indent = if source.length() > 0 {
    fenced_code_block_structural_indent(node, source)
  } else {
    0
  }
  let mut in_code = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.CodeFenceOpenToken => in_code = true
          @syntax.CodeFenceCloseToken => in_code = false
          @syntax.CodeTextToken if in_code => {
            let raw_text = token.text().to_owned()
            if structural_indent == 0 {
              buf.write_string(raw_text)
            } else {
              let token_column = @line_metrics.visual_column_at_offset(
                source,
                token.start(),
              )
              buf.write_string(
                @line_metrics.strip_visual_columns(
                  raw_text,
                  token_column,
                  (structural_indent - token_column).max(0),
                ),
              )
            }
          }
          @syntax.NewlineToken | @syntax.BlankLineToken if in_code =>
            buf.write_string("\n")
          _ => ()
        }
      }
      _ => ()
    }
  }
  trim_code_boundary_newlines(buf.to_string(), fenced=true)
}

///|
fn indented_code_block_value_with_line_stripper(
  node : @seam.SyntaxNode,
  strip_line : (@seam.SyntaxToken, String) -> String,
) -> String {
  let buf = StringBuilder::StringBuilder()
  let line_parts : Array[String] = []
  let mut first_indented_token : @seam.SyntaxToken? = None
  let mut in_code = false
  fn flush_indented_line() -> Unit {
    match first_indented_token {
      Some(token) => {
        buf.write_string(strip_line(token, line_parts.join("")))
        line_parts.clear()
        first_indented_token = None
      }
      None => ()
    }
  }
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.IndentationToken
          | @syntax.HtmlBlockOpenToken
          | @syntax.HtmlTextToken
          | @syntax.CodeFenceOpenToken
          | @syntax.CodeTextToken
          | @syntax.CodeFenceCloseToken
          | @syntax.ListMarkerToken
          | @syntax.OrderedListMarkerToken
          | @syntax.StarToken
          | @syntax.BacktickToken
          | @syntax.TextToken => {
            in_code = true
            if first_indented_token is None {
              first_indented_token = Some(token)
            }
            line_parts.push(token.text().to_owned())
          }
          @syntax.BlankLineToken if in_code => {
            flush_indented_line()
            let spaces = blank_line_spaces(token.text().to_owned())
            if @line_metrics.count_leading_indent(spaces) >= 4 {
              buf.write_string(strip_line(token, spaces))
            }
            buf.write_string("\n")
          }
          @syntax.NewlineToken if in_code => {
            flush_indented_line()
            buf.write_string("\n")
          }
          _ if first_indented_token is Some(_) =>
            line_parts.push(token.text().to_owned())
          _ => ()
        }
      }
      _ => ()
    }
  }
  flush_indented_line()
  trim_code_boundary_newlines(buf.to_string(), fenced=false)
}

///|
fn indented_code_block_value(
  node : @seam.SyntaxNode,
  source : String,
) -> String {
  indented_code_block_value_with_line_stripper(node, fn(token, text) {
    strip_indented_code_line(node, source, token, text)
  })
}

///|
fn code_block_value(node : @seam.SyntaxNode, source : String) -> String {
  if code_block_is_indented_form(node, source) {
    indented_code_block_value(node, source)
  } else {
    fenced_code_block_value(node, source)
  }
}
