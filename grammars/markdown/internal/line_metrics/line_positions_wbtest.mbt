///|
test "setext underline markers reject internal whitespace" {
  guard parse_setext_underline_depth("= ="[:]) is None else {
    fail("setext underline must reject spaced equals markers")
  }
  guard parse_setext_underline_depth("--- -"[:]) is None else {
    fail("setext underline must reject spaced dash markers")
  }
  guard parse_setext_underline_depth("   ----      "[:]) is Some(2) else {
    fail("setext underline must accept trailing spaces")
  }
  assert_true(is_valid_thematic_break_markers("--- -"[:]))
}
