///|
fn inline_text_from_token_kind(kind : SyntaxKind, text : String) -> String? {
  match kind {
    TextToken => Some(strip_backslash_escapes(text))
    ErrorToken | ErrorNode | ReferenceLinkOpenerNode => Some(text)
    StarToken => Some("*")
    StarStarToken => Some("**")
    BacktickToken => Some(text)
    LeftBracketToken => Some("[")
    RightBracketToken => Some("]")
    LeftParenToken => Some("(")
    RightParenToken => Some(")")
    _ => None
  }
}

///|
fn append_literal_backtick_text(
  inlines : Array[Inline],
  text : String,
  preceded_by_escaped_text : Bool,
) -> Unit {
  if preceded_by_escaped_text {
    match inlines.last() {
      Some(Inline::Text(previous)) if previous.length() > 0 => {
        let prefix = previous[:previous.length() - 1].to_owned()
        inlines[inlines.length() - 1] = Inline::Text(prefix + text)
      }
      _ => inlines.push(Inline::Text(text))
    }
  } else {
    inlines.push(Inline::Text(text))
  }
}

///|
fn append_inline_text(inlines : Array[Inline], text : String) -> Unit {
  match inlines.last() {
    Some(Inline::Text(previous)) =>
      inlines[inlines.length() - 1] = Inline::Text(previous + text)
    _ => inlines.push(Inline::Text(text))
  }
}

///|
fn is_literal_emphasis_marker_text(text : String) -> Bool {
  text == "*" || text == "_"
}

///|
/// Convert the inline children of a node to an Array[Inline].
/// `skip_kind` optionally specifies a delimiter token kind to skip.
fn convert_inline_children_skip(
  node : @seam.CstNode,
  skip_kind : SyntaxKind?,
  newline_text : String?,
) -> Array[Inline] {
  let inlines : Array[Inline] = []
  let mut pending_newline = false
  let mut preceding_text_ends_escaped = false
  let mut previous_was_escaped_backtick = false
  let mut previous_was_literal_emphasis_marker = false
  let mut previous_was_text_token = false
  fn push_inline(item : Inline) -> Unit {
    let was_pending = pending_newline
    if pending_newline {
      // Trim trailing spaces from line before soft break
      match inlines.last() {
        Some(Inline::Text(value)) => {
          let trimmed = value.trim_end(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            inlines[inlines.length() - 1] = Inline::Text(trimmed)
          }
        }
        _ => ()
      }
      match newline_text {
        Some(text) => inlines.push(Inline::Text(text))
        None => ()
      }
      pending_newline = false
    }
    // Trim leading spaces from line after soft break
    let item = if was_pending {
      match item {
        Inline::Text(value) => {
          let trimmed = value.trim_start(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            Inline::Text(trimmed)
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
        let tok_kind : SyntaxKind = @seam.FromRawKind::from_raw(tok.kind())
        let tok_text = tok.text().to_owned()
        if skip_kind is Some(k) && tok_kind == k {
          preceding_text_ends_escaped = false
          previous_was_escaped_backtick = false
          previous_was_literal_emphasis_marker = false
          previous_was_text_token = false
          continue
        }
        match tok_kind {
          TextToken => {
            let text = strip_backslash_escapes(tok_text)
            let literal_marker = is_literal_emphasis_marker_text(tok_text)
            if !pending_newline &&
              (
                previous_was_escaped_backtick ||
                previous_was_literal_emphasis_marker ||
                (literal_marker && previous_was_text_token)
              ) {
              append_inline_text(inlines, text)
            } else {
              push_inline(Inline::Text(text))
            }
            preceding_text_ends_escaped = text_ends_with_odd_backslashes(
              tok_text,
            )
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = literal_marker
            previous_was_text_token = true
          }
          BacktickToken => {
            let escaped = preceding_text_ends_escaped
            if escaped {
              append_literal_backtick_text(inlines, tok_text, true)
            } else {
              push_inline(Inline::Text(tok_text))
            }
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = escaped
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = !escaped
          }
          AtxHeadingMarkerToken
          | SetextHeadingUnderlineToken
          | ListMarkerToken
          | OrderedListMarkerToken
          | BlankLineToken
          | EofToken
          | CodeFenceOpenToken
          | CodeFenceCloseToken
          | CodeTextToken => {
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          NewlineToken => {
            pending_newline = newline_text is Some(_)
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          _ => {
            match inline_text_from_token_kind(tok_kind, tok_text) {
              Some(text) => push_inline(Inline::Text(text))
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
            Some(Inline::Text(value)) => {
              let trimmed = value.trim_end(chars=" "[:]).to_owned()
              if trimmed.length() != value.length() {
                inlines[inlines.length() - 1] = Inline::Text(trimmed)
              }
            }
            _ => ()
          }
          match newline_text {
            Some(text) => inlines.push(Inline::Text(text))
            None => ()
          }
          pending_newline = false
        }
        let before = inlines.length()
        convert_inline_node(child, inlines)
        // Trim leading spaces from first child after soft break
        if was_pending && inlines.length() > before {
          match inlines[before] {
            Inline::Text(value) => {
              let trimmed = value.trim_start(chars=" "[:]).to_owned()
              if trimmed.length() != value.length() {
                inlines[before] = Inline::Text(trimmed)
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
/// Convert the inline children of a node to an Array[Inline].
/// No delimiter tokens are skipped.
fn convert_inline_children(node : @seam.CstNode) -> Array[Inline] {
  convert_inline_children_skip(node, None, None)
}

///|
/// Convert inline children and render line-internal newlines as soft-break text.
fn convert_inline_children_with_newline(
  node : @seam.CstNode,
  newline_text : String,
) -> Array[Inline] {
  convert_inline_children_skip(node, None, Some(newline_text))
}

///|
fn inline_has_non_blank_content(inline : Inline) -> Bool {
  match inline {
    Text(text) => direct_list_item_text_has_non_blank_content(text)
    Bold(_) | Italic(_) | InlineCode(_) | Link(_, _) | Error(_) => true
  }
}

///|
fn convert_direct_inline_children_with_newline(
  node : @seam.CstNode,
  newline_text : String,
) -> Array[Inline] {
  let inlines : Array[Inline] = []
  let mut pending_newline = false
  let mut preceding_text_ends_escaped = false
  let mut previous_was_escaped_backtick = false
  let mut previous_was_literal_emphasis_marker = false
  let mut previous_was_text_token = false
  fn flush_newline() -> Unit {
    if pending_newline {
      // Trim trailing spaces from line before soft break
      match inlines.last() {
        Some(Inline::Text(value)) => {
          let trimmed = value.trim_end(chars=" "[:]).to_owned()
          if trimmed.length() != value.length() {
            inlines[inlines.length() - 1] = Inline::Text(trimmed)
          }
        }
        _ => ()
      }
      inlines.push(Inline::Text(newline_text))
      pending_newline = false
    }
  }
  for elem in node.elements() {
    match elem {
      @seam.CstElement::Token(tok) => {
        let tok_kind : SyntaxKind = @seam.FromRawKind::from_raw(tok.kind())
        let tok_text = tok.text().to_owned()
        match tok_kind {
          NewlineToken => {
            pending_newline = true
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
            previous_was_text_token = false
          }
          TextToken => {
            let was_pending = pending_newline
            flush_newline()
            let text = strip_backslash_escapes(tok_text)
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
              inlines.push(Inline::Text(text))
            }
            preceding_text_ends_escaped = text_ends_with_odd_backslashes(
              tok_text,
            )
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = literal_marker
            previous_was_text_token = true
          }
          BacktickToken => {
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
                inlines.push(Inline::Text(text))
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
        let converted : Array[Inline] = []
        convert_inline_node(child, converted)
        if converted.length() > 0 {
          let was_pending = pending_newline
          flush_newline()
          // Trim leading spaces from first child after soft break
          if was_pending {
            match converted[0] {
              Inline::Text(value) => {
                let trimmed = value.trim_start(chars=" "[:]).to_owned()
                if trimmed.length() != value.length() {
                  converted[0] = Inline::Text(trimmed)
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
/// Convert an inline CST node to Inline values and push into the inlines array.
fn convert_typed_inline_angle_node(node : @seam.CstNode) -> Inline {
  let text = node.text()
  guard text.length() >= 2 else { return Inline::Text(text) }
  let value = text[1:text.length() - 1].to_owned()
  match @seam.FromRawKind::from_raw(node.kind()) {
    UriAutolinkNode =>
      Inline::Link(
        [Inline::Text(value)],
        @inline_angle.normalize_autolink_uri_destination(value),
      )
    EmailAutolinkNode => Inline::Link([Inline::Text(value)], "mailto:" + value)
    InlineHtmlNode => Inline::Text(text)
    _ => Inline::Text(text)
  }
}

///|
fn convert_inline_node(child : @seam.CstNode, inlines : Array[Inline]) -> Unit {
  let child_kind : SyntaxKind = @seam.FromRawKind::from_raw(child.kind())
  match child_kind {
    BoldNode => {
      let inner = convert_inline_children_skip(
        child,
        Some(EmphasisDelimiterToken),
        None,
      )
      inlines.push(Inline::Bold(ReadOnlyArray::from_array(inner)))
    }
    ItalicNode => {
      let inner = convert_inline_children_skip(
        child,
        Some(EmphasisDelimiterToken),
        None,
      )
      inlines.push(Inline::Italic(ReadOnlyArray::from_array(inner)))
    }
    InlineCodeNode => {
      let value = lower_code_span_green(child)
      inlines.push(Inline::InlineCode(value))
    }
    UriAutolinkNode | EmailAutolinkNode | InlineHtmlNode =>
      inlines.push(convert_typed_inline_angle_node(child))
    LinkNode => {
      // Extract display text (inside []) and URL (inside ())
      let display : Array[Inline] = []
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
            let k : SyntaxKind = @seam.FromRawKind::from_raw(t.kind())
            let text = t.text().to_owned()
            match k {
              LeftBracketToken if !past_bracket && url_depth == 0 => {
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
              RightBracketToken if url_depth == 0 => {
                past_bracket = true
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = false
              }
              LeftParenToken if past_bracket && url_depth == 0 => url_depth = 1
              LeftParenToken if past_bracket => {
                url_depth = url_depth + 1
                url_buf.write_string(text)
              }
              RightParenToken if url_depth > 1 => {
                url_depth = url_depth - 1
                url_buf.write_string(text)
              }
              RightParenToken if url_depth == 1 => url_depth = 0
              _ if url_depth > 0 => url_buf.write_string(text)
              TextToken if !past_bracket => {
                let unescaped = strip_backslash_escapes(text)
                let literal_marker = is_literal_emphasis_marker_text(text)
                if previous_was_escaped_backtick ||
                  previous_was_literal_emphasis_marker ||
                  (literal_marker && previous_was_text_token) {
                  append_inline_text(display, unescaped)
                } else {
                  display.push(Inline::Text(unescaped))
                }
                preceding_text_ends_escaped = text_ends_with_odd_backslashes(
                  text,
                )
                previous_was_escaped_backtick = false
                previous_was_literal_emphasis_marker = literal_marker
                previous_was_text_token = true
              }
              BacktickToken if !past_bracket => {
                let escaped = preceding_text_ends_escaped
                append_literal_backtick_text(display, text, escaped)
                preceding_text_ends_escaped = false
                previous_was_escaped_backtick = escaped
                previous_was_literal_emphasis_marker = false
                previous_was_text_token = !escaped
              }
              ErrorToken | ErrorNode if !past_bracket => {
                display.push(Inline::Text(text))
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
              // Inline markup inside link display text
              convert_inline_node(inner_node, display)
            }
          }
        }
      }
      inlines.push(
        Inline::Link(ReadOnlyArray::from_array(display), url_buf.to_string()),
      )
    }
    ReferenceLinkOpenerNode => inlines.push(Inline::Text(child.text()))
    ErrorNode =>
      // Error recovery node — preserve recovery as an explicit semantic error.
      inlines.push(Inline::Error(child.text()))
    TaskListMarkerNode => inlines.push(Inline::Text(child.text()))
    ThematicBreakNode => inlines.push(Inline::Text(child.text()))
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
        let token_kind : SyntaxKind = @seam.FromRawKind::from_raw(token.kind())
        match token_kind {
          BlockQuoteMarkerToken | ListMarkerToken | OrderedListMarkerToken => ()
          BacktickToken =>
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
