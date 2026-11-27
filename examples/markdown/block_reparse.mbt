///|
fn is_markdown_reparseable_block(kind : @seam.RawKind) -> Bool {
  kind == CodeBlockNode.to_raw() ||
  kind == HtmlBlockNode.to_raw() ||
  kind == ParagraphNode.to_raw() ||
  kind == HeadingNode.to_raw() ||
  kind == UnorderedListNode.to_raw() ||
  kind == ListItemNode.to_raw()
}

///|
/// Strict-interior edits keep the first character fixed, but marker-prefixed
/// paragraphs can still become headings, lists, or code fences by editing after
/// that first character. Whitespace-prefixed container children can likewise
/// cross an indented-code column after a space or tab edit. Decline both without
/// adding BlockReparseContext so the owning container can reclassify the block.
fn paragraph_start_allows_reparse(text : StringView) -> Bool {
  match text.get_char(0) {
    Some(' ' | '\t' | '\r' | '\n' | '#' | '-' | '*' | '+' | '`' | '>') => false
    Some(_) => true
    None => false
  }
}

///|
/// A paragraph owns an exact-start replacement only when both the old and new
/// candidate remain plain paragraph starts and the edit leaves the candidate's
/// right boundary untouched. Insertions at the shared left boundary remain
/// ambiguous with the preceding block and fail closed.
fn paragraph_exact_start_replacement_is_local(
  node : @seam.SyntaxNode,
  edit : @core.Edit,
  block_text : StringView,
) -> Bool {
  edit.start == node.start() &&
  edit.old_len > 0 &&
  edit.start + edit.old_len < node.end() &&
  edit.start + edit.new_len < node.end() + edit.delta() &&
  paragraph_start_allows_reparse(node.text().to_string_view()) &&
  paragraph_start_allows_reparse(block_text)
}

///|
fn text_starts_with_space_or_tab(text : String) -> Bool {
  match text {
    [' ' | '\t', ..] => true
    _ => false
  }
}

///|
fn token_breaks_isolated_inline_block(token : Token) -> Bool {
  match token {
    EOF => false
    CodeFenceClose => true
    _ => is_block_boundary(token)
  }
}

///|
/// True when a token can remain inline content on an isolated list item line.
/// The parser and block reparse share marker-metadata boundaries; this helper
/// documents the reparse-only extra guard that prevents marker-line splits,
/// indented continuations, and nested/container-looking tokens from being
/// accepted as a single-node replacement.
fn token_stays_on_isolated_list_item_line(
  token : Token,
  saw_content : Bool,
) -> Bool {
  match token {
    EOF => true
    Newline => false
    token if token_breaks_isolated_inline_block(token) => false
    Text(text) => saw_content || !text_starts_with_space_or_tab(text)
    _ => true
  }
}

///|
fn is_paragraph_token_stream(tokens : Array[@core.TokenInfo[Token]]) -> Bool {
  tokens.iter().all(info => !token_breaks_isolated_inline_block(info.token))
}

///|
fn is_marker_line_token_stream(
  tokens : Array[@core.TokenInfo[Token]],
  is_start_marker : (Token) -> Bool,
  allow_trailing_newline~ : Bool,
) -> Bool {
  match tokens {
    [] => false
    [first, ..] => {
      guard is_start_marker(first.token) else { return false }
      let mut saw_newline = false
      let mut saw_content = false
      for i, info in tokens {
        match info.token {
          _ if i == 0 => ()
          EOF => ()
          Newline =>
            if !allow_trailing_newline || saw_newline {
              return false
            } else {
              saw_newline = true
            }
          token if token_breaks_isolated_inline_block(token) => return false
          Text(text) => {
            if saw_newline ||
              (!saw_content && text_starts_with_space_or_tab(text)) {
              return false
            }
            saw_content = true
          }
          _ => {
            if saw_newline {
              return false
            }
            saw_content = true
          }
        }
      }
      true
    }
  }
}

///|
fn is_heading_token_stream(tokens : Array[@core.TokenInfo[Token]]) -> Bool {
  is_marker_line_token_stream(
    tokens,
    token => token is HeadingMarker(_),
    allow_trailing_newline=true,
  )
}

///|
fn is_list_item_token_stream(tokens : Array[@core.TokenInfo[Token]]) -> Bool {
  is_marker_line_token_stream(
    tokens,
    token => token is ListMarker,
    allow_trailing_newline=true,
  )
}

///|
/// Accept a root-aligned unordered-list container, including nested marker
/// lines whose indentation is resolved by `parse_list_at_min_indent`.
fn is_unordered_list_token_stream(
  tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  match tokens {
    [] => false
    [first, ..] => {
      guard first.token is ListMarker else { return false }
      let mut expect_marker = true
      let mut saw_marker = false
      let mut saw_content = false
      let mut saw_non_blank_content = false
      for info in tokens {
        match info.token {
          EOF => ()
          ListMarker =>
            if expect_marker {
              expect_marker = false
              saw_marker = true
              saw_content = false
              saw_non_blank_content = false
            } else {
              return false
            }
          Newline => expect_marker = true
          Indentation(_) if expect_marker => ()
          token if token_continues_lazy_unordered_list_item(
              token, expect_marker, saw_marker, saw_non_blank_content,
            ) => {
            expect_marker = false
            saw_content = true
            saw_non_blank_content = true
          }
          token if expect_marker ||
            !token_stays_on_isolated_list_item_line(token, saw_content) =>
            return false
          _ => {
            saw_content = true
            saw_non_blank_content = saw_non_blank_content ||
              token_has_non_blank_inline_content(info.token)
          }
        }
      }
      saw_marker
    }
  }
}

///|
fn token_continues_lazy_unordered_list_item(
  token : Token,
  expect_marker : Bool,
  saw_marker : Bool,
  saw_non_blank_content : Bool,
) -> Bool {
  expect_marker &&
  saw_marker &&
  saw_non_blank_content &&
  token_can_start_lazy_list_item_continuation(token, allow_ordered_marker=true)
}

///|
fn is_code_block_token_stream(tokens : Array[@core.TokenInfo[Token]]) -> Bool {
  // Require an intact closing fence: removing a close can expand the block past
  // the old splice range, which a single-node replacement cannot represent.
  match tokens {
    [] => false
    [first, ..] => {
      guard first.token is CodeFenceOpen(_, _) else { return false }
      let mut saw_close = false
      let mut trailing_after_close = 0
      for i, info in tokens {
        match info.token {
          CodeFenceOpen(_, _) => if i != 0 { return false }
          CodeFenceClose =>
            if saw_close {
              return false
            } else {
              saw_close = true
            }
          CodeText(_) => if saw_close { return false }
          Newline | BlankLine =>
            if saw_close {
              trailing_after_close = trailing_after_close + 1
              if trailing_after_close > 1 {
                return false
              }
            }
          EOF => ()
          _ => return false
        }
      }
      saw_close
    }
  }
}

///|
/// Isolated indented-code replacement: the splice still starts at four-space
/// indent and never includes an unindented non-blank line. Leftover fence/HTML
/// mode tokens after a newline are allowed only when their payload is still
/// indented. Fence open/close carry no payload indent, so an unprefixed closer
/// after a newline declines local reparse.
fn is_indented_code_token_stream(
  tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  match tokens {
    [] => false
    [first, ..] => {
      guard first.token is Indentation(text) && count_leading_indent(text) >= 4 else {
        return false
      }
      let mut line_indent = count_leading_indent(text)
      for info in tokens {
        match info.token {
          Indentation(spaces) => {
            line_indent = count_leading_indent(spaces)
            if line_indent < 4 {
              return false
            }
          }
          Newline | BlankLine => line_indent = 0
          EOF => ()
          token if token_is_indented_code_leftover(token) =>
            if line_indent == 0 {
              match leftover_token_payload_indent(token) {
                Some(indent) if indent >= 4 => ()
                _ => return false
              }
            }
          _ => if line_indent == 0 { return false }
        }
      }
      true
    }
  }
}

///|
/// Reject HTML block streams when:
/// - Tokens are left unconsumed (blank-line split, structural change).
/// - An Until-delimiter block loses its closing delimiter
///   or the delimiter is no longer the block terminator (e.g. an edit
///   removed it, leaving the block unterminated at EOF).  Like fenced
///   code requiring a closing fence, delimiter-backed HTML blocks must
///   prove the matching terminator is still present.
fn is_html_block_token_stream(tokens : Array[@core.TokenInfo[Token]]) -> Bool {
  match tokens {
    [] => false
    [first, ..] => {
      guard first.token is HtmlBlockOpen(open_line) else { return false }
      guard classify_html_block_opening(open_line[:]) is Some(open_kind) else {
        return false
      }
      let mut i = 1
      if i < tokens.length() && tokens[i].token is Newline {
        i = i + 1
      }
      if open_kind is Type7 {
        // Type 7 body is LineStart tokens until blank / EOF.
        while i < tokens.length() {
          match tokens[i].token {
            BlankLine => break
            EOF => {
              i = i + 1
              break
            }
            _ => i = i + 1
          }
        }
        return i >= tokens.length()
      }
      // Types 1–6 use HtmlText until a delimiter or blank line.
      while i < tokens.length() {
        match tokens[i].token {
          HtmlText(_) => i = i + 1
          Newline =>
            if html_newline_run_continues_in_stream(tokens, i) {
              i = i + 1
              if i < tokens.length() &&
                tokens[i].token is Newline &&
                !(i + 1 < tokens.length() && tokens[i + 1].token is Newline) {
                i = i + 1
              }
            } else {
              break
            }
          EOF => {
            i = i + 1
            break
          }
          _ => break
        }
      }
      while i < tokens.length() && tokens[i].token is Newline {
        i = i + 1
      }
      if i < tokens.length() && tokens[i].token is EOF {
        i = i + 1
      }
      guard i >= tokens.length() else { return false }
      match open_kind {
        Type1(_) | Until(_) =>
          html_block_has_terminator_at_end(tokens, open_line, open_kind)
        Type6 => true
        Type7 => false
      }
    }
  }
}

///|
/// Verify that a delimiter-backed HTML block ends on its terminator line.
fn html_block_has_terminator_at_end(
  tokens : Array[@core.TokenInfo[Token]],
  open_line : String,
  kind : HtmlBlockKind,
) -> Bool {
  let mut last_line = open_line
  for token in tokens {
    match token.token {
      HtmlText(text) => last_line = text
      _ => ()
    }
  }
  match kind {
    Type1(_) => line_contains_type1_html_block_end(last_line[:])
    Until(delimiter) => last_line.to_lower().contains(delimiter)
    Type6 | Type7 => false
  }
}

///|
fn html_newline_run_continues_in_stream(
  tokens : Array[@core.TokenInfo[Token]],
  start : Int32,
) -> Bool {
  for j = start {
    if j >= tokens.length() {
      break false
    }
    match tokens[j].token {
      HtmlText(_) => break true
      Newline => continue j + 1
      _ => break false
    }
  }
}

///|
fn markdown_tokens_safe_for_block_reparse(
  tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  match tokens {
    [] => false
    [first, ..] =>
      match first.token {
        CodeFenceOpen(_, _) => is_code_block_token_stream(tokens)
        Indentation(_) => is_indented_code_token_stream(tokens)
        HtmlBlockOpen(_) => is_html_block_token_stream(tokens)
        HeadingMarker(_) => is_heading_token_stream(tokens)
        ListMarker =>
          is_list_item_token_stream(tokens) ||
          is_unordered_list_token_stream(tokens)
        _ => is_paragraph_token_stream(tokens)
      }
  }
}

///|
fn first_token_text(node : @seam.SyntaxNode) -> String? {
  node.first_token().map(token => token.text())
}

///|
/// The item's marker and optional padding are outside this block's splice.
/// Later-line children have a line break or another block before them.
fn starts_on_list_marker_line(node : @seam.SyntaxNode) -> Bool {
  guard node.parent() is Some(item) && item.kind() == ListItemNode.to_raw() else {
    return false
  }
  for element in item.direct_elements_iter() {
    match element {
      Token(t) if t.kind() == ListMarkerToken.to_raw() ||
        t.kind() == OrderedListMarkerToken.to_raw() ||
        t.kind() == IndentationToken.to_raw() => continue
      Node(first) => return first.start() == node.start()
      _ => return false
    }
  }
  false
}

///|
/// A code block's leading indentation decides both whether it is indented
/// code and which container owns it: `    ```` after `-  a` belongs to the
/// item, and a tab after `> ` is two columns wide in place but four when
/// detached. Keep the isolated reparse only while that indentation is the
/// same text.
fn code_block_leading_indent_changes(
  node : @seam.SyntaxNode,
  tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  let old_indent = match node.first_token() {
    Some(token) if token.kind() == IndentationToken.to_raw() => token.text()
    _ => ""
  }
  let new_indent = match tokens.get(0) {
    Some({ token: Indentation(text), .. }) => text
    _ => ""
  }
  old_indent != new_indent
}

///|
fn parse_code_block_if_still_code_block(
  ctx : @core.ParserContext[Token, SyntaxKind],
  node : @seam.SyntaxNode,
) -> Unit {
  // Keep the previous classification: list/quote fences stay fenced even when
  // the splice is prefixed by four document columns. Root four-space
  // fence-looking openers stay indented.
  if code_block_is_indented_form(node) {
    // Detached line-start lexing would tokenize the first code line
    // differently from the inline lexer following a list marker.
    guard !starts_on_list_marker_line(node) else { return }
    match ctx.peek() {
      Indentation(_) if current_token_leading_indent(ctx) >= 4 =>
        parse_indented_code_block(ctx)
      _ => ()
    }
  } else {
    let mut ancestor = node.parent()
    let mut quote_depth = 0
    while ancestor is Some(parent) {
      let kind : SyntaxKind = @seam.FromRawKind::from_raw(parent.kind())
      if kind is BlockQuoteNode {
        quote_depth += 1
      }
      ancestor = parent.parent()
    }
    match (ctx.peek(), quote_depth > 0) {
      (CodeFenceOpen(_, _), true) =>
        parse_quoted_code_block_with_prefix(ctx, None, quote_depth~)
      (CodeFenceOpen(_, _), false) => parse_code_block_with_prefix(ctx, None)
      (Indentation(_), true) if ctx.peek_nth(1) is CodeFenceOpen(_, _) =>
        parse_quoted_code_block_with_prefix(
          ctx,
          Some(PresentLinePrefix),
          quote_depth~,
        )
      (Indentation(_), false) if ctx.peek_nth(1) is CodeFenceOpen(_, _) =>
        parse_code_block_with_prefix(ctx, Some(PresentLinePrefix))
      _ => ()
    }
  }
}

///|
fn parse_paragraph_if_still_paragraph(
  ctx : @core.ParserContext[Token, SyntaxKind],
) -> Unit {
  // Boundary tokens can change the block extent, so decline by emitting no node.
  // Reference definitions are parser-classified from an otherwise-inline token
  // stream, so they must be checked explicitly at this reparse boundary.
  // A setext underline such as `===` also lexes as paragraph text, but turns
  // the paragraph into a heading.
  if current_line_has_invalid_reference_definition_angle_destination(ctx) {
    parse_invalid_reference_definition_angle_destination_paragraph(ctx)
  } else if !is_block_boundary(ctx.peek()) &&
    !current_line_is_link_reference_definition(ctx) &&
    !root_paragraph_has_setext_candidate(ctx, None) {
    parse_paragraph(ctx)
  }
}

///|
fn parse_marker_block_if_unchanged(
  ctx : @core.ParserContext[Token, SyntaxKind],
  marker_text : String,
  is_marker : (Token) -> Bool,
  parse_block : (@core.ParserContext[Token, SyntaxKind]) -> Unit,
) -> Unit {
  if is_marker(ctx.peek()) && ctx.current_token_text().to_owned() == marker_text {
    parse_block(ctx)
  }
}

///|
fn marker_block_reparser(
  node : @seam.SyntaxNode,
  is_marker : (Token) -> Bool,
  parse_block : (@core.ParserContext[Token, SyntaxKind]) -> Unit,
) -> ((@core.ParserContext[Token, SyntaxKind]) -> Unit)? {
  first_token_text(node).map(marker_text => {
    ctx => {
      parse_marker_block_if_unchanged(ctx, marker_text, is_marker, parse_block)
    }
  })
}

///|
/// `is_balanced` is token-only, so the broader ListMarker predicate needed for
/// UnorderedListNode must not make ListItemNode accept marker-line splits.
/// Re-check the isolated ListItemNode stream before emitting its replacement.
fn list_item_context_allows_reparse(
  ctx : @core.ParserContext[Token, SyntaxKind],
) -> Bool {
  let mut saw_content = false
  for i = 1 {
    match ctx.peek_nth(i) {
      EOF => break true
      token if !token_stays_on_isolated_list_item_line(token, saw_content) =>
        break false
      _ => saw_content = true
    }
    continue i + 1
  }
}

///|
fn parse_list_item_if_unchanged(
  ctx : @core.ParserContext[Token, SyntaxKind],
  marker : UnorderedListMarker,
) -> Unit {
  if list_marker_matches(ctx, marker) && list_item_context_allows_reparse(ctx) {
    parse_list_item(ctx)
  }
}

///|
fn list_item_reparser(
  node : @seam.SyntaxNode,
) -> ((@core.ParserContext[Token, SyntaxKind]) -> Unit)? {
  first_unordered_list_marker(node).map(marker => {
    ctx => parse_list_item_if_unchanged(ctx, marker)
  })
}

///|
fn unordered_list_context_allows_reparse(
  ctx : @core.ParserContext[Token, SyntaxKind],
  opening_marker : UnorderedListMarker,
  min_indent : Int32,
) -> Bool {
  ctx.lookahead(() => {
    let mut result = true
    let mut expect_marker = true
    let mut saw_marker = false
    let mut saw_content = false
    let mut saw_non_blank_content = false
    while result && ctx.peek() != EOF {
      match ctx.peek() {
        ListMarker =>
          if expect_marker &&
            list_marker_matches_at_min_indent(ctx, opening_marker, min_indent) {
            expect_marker = false
            saw_marker = true
            saw_content = false
            saw_non_blank_content = false
            ctx.emit_current_token()
          } else {
            result = false
          }
        Newline => {
          expect_marker = true
          ctx.emit_current_token()
        }
        Indentation(_) if expect_marker && ctx.peek_nth(1) is ListMarker =>
          ctx.emit_current_token()
        token if token_continues_lazy_unordered_list_item(
            token, expect_marker, saw_marker, saw_non_blank_content,
          ) => {
          expect_marker = false
          saw_content = true
          saw_non_blank_content = true
          ctx.emit_current_token()
        }
        token if expect_marker ||
          !token_stays_on_isolated_list_item_line(token, saw_content) =>
          result = false
        _ => {
          let token = ctx.peek()
          saw_content = true
          saw_non_blank_content = saw_non_blank_content ||
            token_has_non_blank_inline_content(token)
          ctx.emit_current_token()
        }
      }
    }
    result && saw_marker
  })
}

///|
fn parse_unordered_list_if_unchanged(
  ctx : @core.ParserContext[Token, SyntaxKind],
  opening_marker : UnorderedListMarker,
  min_indent : Int32,
) -> Unit {
  if list_marker_matches_at_min_indent(ctx, opening_marker, min_indent) &&
    unordered_list_context_allows_reparse(ctx, opening_marker, min_indent) {
    parse_list_at_min_indent(ctx, min_indent)
  }
}

///|
fn unordered_list_reparser(
  node : @seam.SyntaxNode,
) -> ((@core.ParserContext[Token, SyntaxKind]) -> Unit)? {
  // The detached first marker does not carry its parent's content column.
  guard !starts_on_list_marker_line(node) else { return None }
  guard first_token_text(node) is Some(marker_text) else { return None }
  guard unordered_list_marker_from_text(marker_text) is Some(marker) else {
    return None
  }
  guard marker_indent_columns_after_optional_indent(marker_text, 0)
    is Some(min_indent) else {
    return None
  }
  Some(ctx => parse_unordered_list_if_unchanged(ctx, marker, min_indent))
}

///|
/// Returns whether each unordered marker line has a non-zero visual indent.
fn unordered_list_marker_indent_prefixes(
  tokens : Array[@core.TokenInfo[Token]],
) -> Array[Bool] {
  let prefixes : Array[Bool] = []
  let mut indent_columns = 0
  for info in tokens {
    match info.token {
      Indentation(text) =>
        indent_columns = count_indent_columns(text, 0, text.length())
      ListMarker => {
        prefixes.push(indent_columns > 0)
        indent_columns = 0
      }
      Newline => indent_columns = 0
      _ => ()
    }
  }
  prefixes
}

///|
/// Declines a list candidate when a marker line gains or loses an indentation
/// prefix, because that changes sibling/nested ownership beyond a local splice.
fn unordered_list_ownership_changes(
  node : @seam.SyntaxNode,
  new_tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  let old_tokens = tokenize(node.text()) catch { _ => return false }
  let old_prefixes = unordered_list_marker_indent_prefixes(old_tokens)
  let new_prefixes = unordered_list_marker_indent_prefixes(new_tokens)
  if old_prefixes.length() != new_prefixes.length() {
    return false
  }
  for i in 0..<old_prefixes.length() {
    if old_prefixes[i] != new_prefixes[i] {
      return true
    }
  }
  false
}

///|
/// True when a paragraph ends exactly where this list or its first item
/// starts, so the list's first marker line interrupted that paragraph.
fn list_interrupts_paragraph(node : @seam.SyntaxNode) -> Bool {
  let list = if node.kind() == ListItemNode.to_raw() {
    match node.parent() {
      Some(list) if list.start() == node.start() => list
      _ => return false
    }
  } else {
    node
  }
  block_interrupts_paragraph(list)
}

///|
/// True when a paragraph sibling ends exactly where `block` starts.
fn block_interrupts_paragraph(block : @seam.SyntaxNode) -> Bool {
  guard block.parent() is Some(parent) else { return false }
  parent
  .children()
  .iter()
  .any(sibling => {
    sibling.kind() == ParagraphNode.to_raw() && sibling.end() == block.start()
  })
}

///|
/// True when a paragraph or setext heading starts exactly where this list,
/// or the list of this last item, ends. Those lines follow the list only
/// because its last item had no open paragraph; once an edit gives it one,
/// they become the item's lazy continuation lines.
fn list_precedes_lazy_continuation_candidate(node : @seam.SyntaxNode) -> Bool {
  let list = if node.kind() == ListItemNode.to_raw() {
    match node.parent() {
      Some(list) if list.direct_children_of_kind(ListItemNode.to_raw()).last()
        is Some(last) &&
        last.start() == node.start() => list
      _ => return false
    }
  } else {
    node
  }
  guard list.parent() is Some(parent) else { return false }
  parent
  .children()
  .iter()
  .any(sibling => {
    sibling.start() == list.end() &&
    (
      sibling.kind() == ParagraphNode.to_raw() ||
      (
        sibling.kind() == HeadingNode.to_raw() &&
        sibling.has_direct_token_of_kind(SetextHeadingUnderlineToken.to_raw())
      )
    )
  })
}

///|
/// True when the first line holds only a list marker. After a paragraph such
/// a line continues it: `-` becomes a setext underline and `*` becomes text.
fn first_line_is_lone_list_marker(
  tokens : Array[@core.TokenInfo[Token]],
) -> Bool {
  let mut i = 0
  if tokens.get(i) is Some({ token: Indentation(_), .. }) {
    i += 1
  }
  guard tokens.get(i) is Some({ token: ListMarker, .. }) else { return false }
  i += 1
  if tokens.get(i) is Some({ token: Text(text), .. }) &&
    !direct_list_item_text_has_non_blank_content(text) {
    i += 1
  }
  match tokens.get(i) {
    None | Some({ token: Newline | BlankLine | EOF, .. }) => true
    _ => false
  }
}

///|
/// Container-owned HTML must reparse with its parent so structural prefixes
/// cannot be consumed as root HTML text.
fn html_block_has_container_parent(node : @seam.SyntaxNode) -> Bool {
  match node.parent() {
    Some(parent) => {
      let kind = parent.kind()
      kind == BlockQuoteNode.to_raw() || kind == ListItemNode.to_raw()
    }
    None => false
  }
}

///|
let markdown_block_reparse_spec : @core.BlockReparseSpec[Token, SyntaxKind] = @core.BlockReparseSpec::new(
  is_markdown_reparseable_block,
  fn(node, _, tokens) {
    let kind = node.kind()
    if kind == ListItemNode.to_raw() &&
      unordered_list_ownership_changes(node, tokens) {
      None
    } else if (
        kind == ListItemNode.to_raw() || kind == UnorderedListNode.to_raw()
      ) &&
      (
        (
          first_line_is_lone_list_marker(tokens) &&
          list_interrupts_paragraph(node)
        ) ||
        list_precedes_lazy_continuation_candidate(node)
      ) {
      None
    } else if kind == CodeBlockNode.to_raw() {
      if code_block_leading_indent_changes(node, tokens) {
        None
      } else {
        Some(ctx => parse_code_block_if_still_code_block(ctx, node))
      }
    } else if kind == HtmlBlockNode.to_raw() {
      // After a paragraph only an interrupting opening stays a block; a
      // type 7 tag such as `<v>` continues the paragraph as inline HTML.
      if html_block_has_container_parent(node) ||
        (
          block_interrupts_paragraph(node) &&
          !(tokens.get(0) is Some({ token: HtmlBlockOpen(line), .. }) &&
          html_block_open_interrupts_paragraph(line))
        ) {
        None
      } else {
        Some(ctx => {
          if ctx.peek() is HtmlBlockOpen(_) {
            parse_html_block(ctx, None, HtmlRoot)
          }
        })
      }
    } else if kind == ParagraphNode.to_raw() &&
      paragraph_start_allows_reparse(node.text().to_string_view()) {
      Some(parse_paragraph_if_still_paragraph)
    } else if kind == HeadingNode.to_raw() {
      marker_block_reparser(
        node,
        token => token is HeadingMarker(_),
        parse_heading,
      )
    } else if kind == UnorderedListNode.to_raw() {
      unordered_list_reparser(node)
    } else if kind == ListItemNode.to_raw() {
      list_item_reparser(node)
    } else {
      None
    }
  },
  markdown_tokens_safe_for_block_reparse,
  may_reparse_boundary=(node, edit, block_text) => {
    node.kind() == @seam.ToRawKind::to_raw(ParagraphNode) &&
    paragraph_exact_start_replacement_is_local(node, edit, block_text)
  },
)
