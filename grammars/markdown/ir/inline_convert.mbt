///|
fn inline_text_from_token_kind(
  kind : @syntax.SyntaxKind,
  text : String,
) -> String? {
  match kind {
    @syntax.TextToken => Some(@unicode.strip_backslash_escapes(text))
    @syntax.ErrorToken | @syntax.ErrorNode | @syntax.ReferenceLinkOpenerNode =>
      Some(text)
    @syntax.StarToken => Some("*")
    @syntax.StarStarToken => Some("**")
    @syntax.BacktickToken => Some(text)
    @syntax.LeftBracketToken => Some("[")
    @syntax.RightBracketToken => Some("]")
    @syntax.LeftParenToken => Some("(")
    @syntax.RightParenToken => Some(")")
    _ => None
  }
}

///|
fn append_literal_backtick_text(
  inlines : Array[@ast.Inline],
  text : String,
  preceded_by_escaped_text : Bool,
) -> Unit {
  if preceded_by_escaped_text {
    match inlines.last() {
      Some(@ast.Inline::Text(previous)) if previous.length() > 0 => {
        let prefix = previous[:previous.length() - 1].to_owned()
        inlines[inlines.length() - 1] = @ast.Inline::Text(prefix + text)
      }
      _ => inlines.push(@ast.Inline::Text(text))
    }
  } else {
    inlines.push(@ast.Inline::Text(text))
  }
}

///|
fn append_inline_text(inlines : Array[@ast.Inline], text : String) -> Unit {
  match inlines.last() {
    Some(@ast.Inline::Text(previous)) =>
      inlines[inlines.length() - 1] = @ast.Inline::Text(previous + text)
    _ => inlines.push(@ast.Inline::Text(text))
  }
}

///|
fn is_literal_emphasis_marker_text(text : String) -> Bool {
  text == "*" || text == "_"
}

///|
/// Convert the inline children of a node to an Array[@ast.Inline].
/// `skip_kind` optionally specifies a delimiter token kind to skip.
fn convert_inline_children_skip(
  node : @seam.CstNode,
  skip_kind : @syntax.SyntaxKind?,
  newline_text : String?,
) -> Array[@ast.Inline] {
  let inlines : Array[@ast.Inline] = []
  let mut pending_newline = false
  let mut preceding_text_ends_escaped = false
  let mut previous_was_escaped_backtick = false
  let mut previous_was_literal_emphasis_marker = false
  let mut previous_was_text_token = false
  fn push_inline(item : @ast.Inline) -> Unit {
    let was_pending = pending_newline
    if pending_newline {
      // Trim trailing spaces from line before soft break
      match inlines.last() {
        Some(@ast.Inline::Text(value)) => {
          let trimmed = value.trim_end(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            inlines[inlines.length() - 1] = @ast.Inline::Text(trimmed)
          }
        }
        _ => ()
      }
      match newline_text {
        Some(text) => inlines.push(@ast.Inline::Text(text))
        None => ()
      }
      pending_newline = false
    }
    // Trim leading spaces from line after soft break
    let item = if was_pending {
      match item {
        @ast.Inline::Text(value) => {
          let trimmed = value.trim_start(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            @ast.Inline::Text(trimmed)
          } else {
            item
          }
        }
        _ => item
      }
    } else {
      item
    }
    inlines.push(item)
  }
  for elem in node.elements() {
    match elem {
      @seam.CstElement::Token(tok) => {
        let tok_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          tok.kind(),
        )
        let tok_text = tok.text().to_owned()
        if skip_kind is Some(k) && tok_kind == k {
          preceding_text_ends_escaped = false
          previous_was_escaped_backtick = false
          previous_was_literal_emphasis_marker = false
          previous_was_text_token = false
          continue
        }
        match tok_kind {
          @syntax.TextToken => {
            let text = @unicode.strip_backslash_escapes(tok_text)
            let literal_marker = is_literal_emphasis_marker_text(tok_text)
            if !pending_newline &&
              (
                previous_was_escaped_backtick ||
                previous_was_literal_emphasis_marker ||
                (literal_marker && previous_was_text_token)
              ) {
              append_inline_text(inlines, text)
            } else {
              push_inline(@ast.Inline::Text(text))
            }
            preceding_text_ends_escaped = @line_metrics.text_ends_with_odd_backslashes(
              tok_text,
            )
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = literal_marker
            previous_was_text_token = true
          }
          @syntax.BacktickToken => {
            let escaped = preceding_text_ends_escaped
            if escaped {
              append_literal_backtick_text(inlines, tok_text, true)
            } else {
              push_inline(@ast.Inline::Text(tok_text))
            }
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = escaped
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = !escaped
          }
          @syntax.AtxHeadingMarkerToken
          | @syntax.SetextHeadingUnderlineToken
          | @syntax.ListMarkerToken
          | @syntax.OrderedListMarkerToken
          | @syntax.BlankLineToken
          | @syntax.EofToken
          | @syntax.CodeFenceOpenToken
          | @syntax.CodeFenceCloseToken
          | @syntax.CodeTextToken => {
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          @syntax.NewlineToken => {
            pending_newline = newline_text is Some(_)
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          _ => {
            match inline_text_from_token_kind(tok_kind, tok_text) {
              Some(text) => push_inline(@ast.Inline::Text(text))
              None => ()
            }
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
        }
      }
      @seam.CstElement::Node(child) => {
        preceding_text_ends_escaped = false
        previous_was_escaped_backtick = false
        previous_was_literal_emphasis_marker = false
        previous_was_text_token = false
        let was_pending = pending_newline
        if pending_newline {
          // Trim trailing spaces from line before soft break
          match inlines.last() {
            Some(@ast.Inline::Text(value)) => {
              let trimmed = value.trim_end(chars=" "[:]).to_owned()
              if trimmed.length() != value.length() {
                inlines[inlines.length() - 1] = @ast.Inline::Text(trimmed)
              }
            }
            _ => ()
          }
          match newline_text {
            Some(text) => inlines.push(@ast.Inline::Text(text))
            None => ()
          }
          pending_newline = false
        }
        let before = inlines.length()
        convert_inline_node(child, inlines)
        // Trim leading spaces from first child after soft break
        if was_pending && inlines.length() > before {
          match inlines[before] {
            @ast.Inline::Text(value) => {
              let trimmed = value.trim_start(chars=" "[:]).to_owned()
              if trimmed.length() != value.length() {
                inlines[before] = @ast.Inline::Text(trimmed)
              }
            }
            _ => ()
          }
        }
      }
    }
  }
  inlines
}

///|
/// Convert the inline children of a node to an Array[@ast.Inline].
/// No delimiter tokens are skipped.
fn convert_inline_children(node : @seam.CstNode) -> Array[@ast.Inline] {
  convert_inline_children_skip(node, None, None)
}

///|
/// Convert inline children and render line-internal newlines as soft-break text.
fn convert_inline_children_with_newline(
  node : @seam.CstNode,
  newline_text : String,
) -> Array[@ast.Inline] {
  convert_inline_children_skip(node, None, Some(newline_text))
}

///|
fn inline_has_non_blank_content(inline : @ast.Inline) -> Bool {
  match inline {
    Text(text) => @line_metrics.has_non_blank_inline_content(text)
    Bold(_) | Italic(_) | InlineCode(_) | Link(_, _) | Error(_) => true
  }
}

///|
fn convert_direct_inline_children_with_newline(
  node : @seam.CstNode,
  newline_text : String,
) -> Array[@ast.Inline] {
  let inlines : Array[@ast.Inline] = []
  let mut pending_newline = false
  let mut preceding_text_ends_escaped = false
  let mut previous_was_escaped_backtick = false
  let mut previous_was_literal_emphasis_marker = false
  let mut previous_was_text_token = false
  fn flush_newline() -> Unit {
    if pending_newline {
      // Trim trailing spaces from line before soft break
      match inlines.last() {
        Some(@ast.Inline::Text(value)) => {
          let trimmed = value.trim_end(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            inlines[inlines.length() - 1] = @ast.Inline::Text(trimmed)
          }
        }
        _ => ()
      }
      inlines.push(@ast.Inline::Text(newline_text))
      pending_newline = false
    }
  }
  for elem in node.elements() {
    match elem {
      @seam.CstElement::Token(tok) => {
        let tok_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          tok.kind(),
        )
        let tok_text = tok.text().to_owned()
        match tok_kind {
          @syntax.NewlineToken => {
            pending_newline = true
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          @syntax.TextToken => {
            let was_pending = pending_newline
            flush_newline()
            let text = @unicode.strip_backslash_escapes(tok_text)
            let text = if was_pending {
              text.trim_start(chars=" "[:]).to_owned()
            } else {
              text
            }
            let literal_marker = is_literal_emphasis_marker_text(tok_text)
            if !was_pending &&
              (
                previous_was_escaped_backtick ||
                previous_was_literal_emphasis_marker ||
                (literal_marker && previous_was_text_token)
              ) {
              append_inline_text(inlines, text)
            } else {
              inlines.push(@ast.Inline::Text(text))
            }
            preceding_text_ends_escaped = @line_metrics.text_ends_with_odd_backslashes(
              tok_text,
            )
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = literal_marker
            previous_was_text_token = true
          }
          @syntax.BacktickToken => {
            flush_newline()
            let escaped = preceding_text_ends_escaped
            append_literal_backtick_text(inlines, tok_text, escaped)
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = escaped
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = !escaped
          }
          _ => {
            match inline_text_from_token_kind(tok_kind, tok_text) {
              Some(text) => {
                let was_pending = pending_newline
                flush_newline()
                let text = if was_pending {
                  text.trim_start(chars=" "[:]).to_owned()
                } else {
                  text
                }
                inlines.push(@ast.Inline::Text(text))
              }
              None => ()
            }
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
        }
      }
      @seam.CstElement::Node(child) => {
        preceding_text_ends_escaped = false
        previous_was_escaped_backtick = false
        previous_was_literal_emphasis_marker = false
        previous_was_text_token = false
        let converted : Array[@ast.Inline] = []
        convert_inline_node(child, converted)
        if converted.length() > 0 {
          let was_pending = pending_newline
          flush_newline()
          // Trim leading spaces from first child after soft break
          if was_pending {
            match converted[0] {
              @ast.Inline::Text(value) => {
                let trimmed = value.trim_start(chars=" "[:]).to_owned()
                if trimmed.length() != value.length() {
                  converted[0] = @ast.Inline::Text(trimmed)
                }
              }
              _ => ()
            }
          }
          inlines.append(converted)
        }
      }
    }
  }
  retain_direct_list_item_inline_children(inlines, inline_has_non_blank_content)
}

///|
/// Convert an inline CST node to @ast.Inline values and push into the inlines array.
fn convert_typed_inline_angle_node(node : @seam.CstNode) -> @ast.Inline {
  let text = node.text()
  guard text.length() >= 2 else { return @ast.Inline::Text(text) }
  let value = text[1:text.length() - 1].to_owned()
  match @seam.FromRawKind::from_raw(node.kind()) {
    @syntax.UriAutolinkNode =>
      @ast.Inline::Link(
        [@ast.Inline::Text(value)],
        @inline_angle.normalize_autolink_uri_destination(value),
      )
    @syntax.EmailAutolinkNode =>
      @ast.Inline::Link([@ast.Inline::Text(value)], "mailto:" + value)
    @syntax.InlineHtmlNode => @ast.Inline::Text(text)
    _ => @ast.Inline::Text(text)
  }
}

///|
fn convert_inline_node(
  child : @seam.CstNode,
  inlines : Array[@ast.Inline],
) -> Unit {
  let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
    child.kind(),
  )
  match child_kind {
    @syntax.BoldNode => {
      let inner = convert_inline_children_skip(
        child,
        Some(@syntax.EmphasisDelimiterToken),
        None,
      )
      inlines.push(@ast.Inline::Bold(ReadOnlyArray::from_array(inner)))
    }
    @syntax.ItalicNode => {
      let inner = convert_inline_children_skip(
        child,
        Some(@syntax.EmphasisDelimiterToken),
        None,
      )
      inlines.push(@ast.Inline::Italic(ReadOnlyArray::from_array(inner)))
    }
    @syntax.InlineCodeNode => {
      let value = lower_code_span_green(child)
      inlines.push(@ast.Inline::InlineCode(value))
    }
    @syntax.UriAutolinkNode
    | @syntax.EmailAutolinkNode
    | @syntax.InlineHtmlNode =>
      inlines.push(convert_typed_inline_angle_node(child))
    @syntax.LinkNode => {
      // Extract display text (inside []) and URL (inside ())
      let display : Array[@ast.Inline] = []
      let url_buf = StringBuilder()
      let mut url_depth = 0
      let mut past_bracket = false
      let mut preceding_text_ends_escaped = false
      let mut previous_was_escaped_backtick = false
      let mut previous_was_literal_emphasis_marker = false
      let mut previous_was_text_token = false
      for inner_elem in child.elements() {
        match inner_elem {
          @seam.CstElement::Token(t) => {
            let k : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(t.kind())
            let text = t.text().to_owned()
            match k {
              @syntax.LeftBracketToken if !past_bracket && url_depth == 0 => {
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
              @syntax.RightBracketToken if url_depth == 0 => {
                past_bracket = true
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
              @syntax.LeftParenToken if past_bracket && url_depth == 0 =>
                url_depth = 1
              @syntax.LeftParenToken if past_bracket => {
                url_depth = url_depth + 1
                url_buf.write_string(text)
              }
              @syntax.RightParenToken if url_depth > 1 => {
                url_depth = url_depth - 1
                url_buf.write_string(text)
              }
              @syntax.RightParenToken if url_depth == 1 => url_depth = 0
              _ if url_depth > 0 => url_buf.write_string(text)
              @syntax.TextToken if !past_bracket => {
                let unescaped = @unicode.strip_backslash_escapes(text)
                let literal_marker = is_literal_emphasis_marker_text(text)
                if previous_was_escaped_backtick ||
                  previous_was_literal_emphasis_marker ||
                  (literal_marker && previous_was_text_token) {
                  append_inline_text(display, unescaped)
                } else {
                  display.push(@ast.Inline::Text(unescaped))
                }
                preceding_text_ends_escaped = @line_metrics.text_ends_with_odd_backslashes(
                  text,
                )
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = literal_marker
                previous_was_text_token = true
              }
              @syntax.BacktickToken if !past_bracket => {
                let escaped = preceding_text_ends_escaped
                append_literal_backtick_text(display, text, escaped)
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = escaped
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = !escaped
              }
              @syntax.ErrorToken | @syntax.ErrorNode if !past_bracket => {
                display.push(@ast.Inline::Text(text))
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
              _ => {
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
            }
          }
          @seam.CstElement::Node(inner_node) => {
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
            if !past_bracket && url_depth == 0 {
              // @ast.Inline markup inside link display text
              convert_inline_node(inner_node, display)
            }
          }
        }
      }
      inlines.push(
        @ast.Inline::Link(
          ReadOnlyArray::from_array(display),
          url_buf.to_string(),
        ),
      )
    }
    @syntax.ReferenceLinkOpenerNode =>
      inlines.push(@ast.Inline::Text(child.text()))
    @syntax.ErrorNode =>
      // Error recovery node — preserve recovery as an explicit semantic error.
      inlines.push(@ast.Inline::Error(child.text()))
    @syntax.TaskListMarkerNode => inlines.push(@ast.Inline::Text(child.text()))
    @syntax.ThematicBreakNode => inlines.push(@ast.Inline::Text(child.text()))
    _ => ()
  }
}

///|
fn lower_code_span_green(node : @seam.CstNode) -> String {
  let buf = StringBuilder()
  let node_len = node.text_len()
  let mut offset = 0
  for element in node.elements() {
    match element {
      @seam.CstElement::Token(token) => {
        let tok_len = token.text_len()
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.BlockQuoteMarkerToken
          | @syntax.ListMarkerToken
          | @syntax.OrderedListMarkerToken => ()
          @syntax.BacktickToken =>
            if offset != 0 && offset + tok_len != node_len {
              buf.write_stringview(token.text())
            }
          _ => buf.write_stringview(token.text())
        }
        offset += tok_len
      }
      @seam.CstElement::Node(child) => offset += child.text_len()
    }
  }
  normalize_inline_code_value(buf.to_string())
}
