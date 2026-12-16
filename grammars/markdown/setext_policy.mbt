///|
fn text_has_min_leading_spaces(text : StringView, min_indent : Int32) -> Bool {
  let spaces = for ch in text; count = 0 {
    match ch {
      ' ' => continue count + 1
      _ => break count
    }
  } nobreak {
    count
  }
  spaces >= min_indent
}

///|
fn current_token_text_has_min_leading_spaces(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Bool {
  text_has_min_leading_spaces(ctx.current_text(), min_indent)
}

///|
fn setext_list_marker_line_ends_after_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  match ctx.peek_ahead(1) {
    Newline | BlankLine | EOF => true
    Text(text) if !direct_list_item_text_has_non_blank_content(text) =>
      ctx.peek_ahead(2) is Newline ||
      ctx.peek_ahead(2) is BlankLine ||
      ctx.peek_ahead(2) is EOF
    _ => false
  }
}

///|
fn setext_text_run_ends_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  for i = 1 {
    match ctx.peek_ahead(i) {
      Newline | BlankLine | EOF => break true
      Text(text) if text.iter().all(ch => ch == ' ' || ch == '\t') =>
        continue i + 1
      _ => break false
    }
  }
}

///|
fn setext_underline_depth_at_current_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_list_marker~ : Bool,
  min_indent~ : Int32,
) -> Int32? {
  match ctx.peek() {
    // An underline run can end at an inline token boundary (`-` before a
    // backtick or `*`); only trailing blank text may follow it on the line.
    Text(text) if text_has_min_leading_spaces(text[:], min_indent) &&
      setext_text_run_ends_line(ctx) =>
      @line_metrics.parse_setext_underline_depth(text[:])
    ThematicBreak if current_token_text_has_min_leading_spaces(ctx, min_indent) =>
      @line_metrics.parse_setext_underline_depth(ctx.current_text())
    ListMarker if allow_list_marker &&
      current_token_text_has_min_leading_spaces(ctx, min_indent) &&
      setext_list_marker_line_ends_after_marker(ctx) =>
      @line_metrics.parse_setext_underline_depth(ctx.current_text())
    _ => None
  }
}

///|
fn setext_underline_depth_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_list_marker~ : Bool,
  min_indent~ : Int32,
) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      Indentation(_) => {
        let indent = current_token_leading_indent(ctx)
        if indent >= min_indent && indent < min_indent + 4 {
          ctx.bump(@syntax.IndentationToken)
          setext_underline_depth_at_current_line(
            ctx,
            allow_list_marker~,
            min_indent=0,
          )
        } else {
          None
        }
      }
      _ =>
        setext_underline_depth_at_current_line(
          ctx,
          allow_list_marker~,
          min_indent~,
        )
    }
  })
}

///|
fn quoted_setext_underline_depth_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      BlockQuoteMarker => {
        ctx.bump(@syntax.BlockQuoteMarkerToken)
        setext_underline_depth_at_current_line(
          ctx,
          allow_list_marker=true,
          min_indent=0,
        )
      }
      _ => None
    }
  })
}
