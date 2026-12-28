///|
test "detached lexeme preserves Unicode content" {
  let source = "prefix 日本語 😀 suffix"
  let cur = @loom.LexCursor(source)
  let detached = cursor_detach_text(cur, 7, source.length() - 7)
  assert_eq(detached, "日本語 😀")
}
