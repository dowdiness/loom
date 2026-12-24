///|
fn setext_list_marker_line_ends_after_marker(ctx : Ctx) -> Bool {
  match ctx.peek_ahead(1) {
    Newline | BlankLine | EOF => true
    Text(text) if !@line_metrics.has_non_blank_inline_content(text) =>
      ctx.peek_ahead(2) is Newline ||
      ctx.peek_ahead(2) is BlankLine ||
      ctx.peek_ahead(2) is EOF
    _ => false
  }
}

///|
fn setext_text_run_ends_line(ctx : Ctx) -> Bool {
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
fn setext_underline_depth_at_current_line(ctx : Ctx) -> Int32? {
  let ends_line = match ctx.peek() {
    // An underline run can end at an inline token boundary (`-` before a
    // backtick or `*`); only trailing blank text may follow it on the line.
    Text(_) => setext_text_run_ends_line(ctx)
    ThematicBreak => true
    ListMarker => setext_list_marker_line_ends_after_marker(ctx)
    _ => false
  }
  guard ends_line else { return None }
  @line_metrics.parse_setext_underline_depth(ctx.current_text())
}
