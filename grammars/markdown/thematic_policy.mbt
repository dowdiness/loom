///|
fn line_at_offset_is_thematic_break(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  offset : Int32,
) -> Bool {
  let line = StringBuilder()
  for i = offset {
    match ctx.peek_ahead(i) {
      ThematicBreak => break true
      Newline | EOF =>
        break @line_metrics.is_valid_thematic_break_markers(line.to_string()[:])
      Text(text) => line.write_string(text)
      Star => line.write_string("*")
      StarStar => line.write_string("**")
      _ => break false
    }
    continue i + 1
  }
}

///|
fn next_unquoted_line_is_thematic_break(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  line_at_offset_is_thematic_break(ctx, 1)
}
