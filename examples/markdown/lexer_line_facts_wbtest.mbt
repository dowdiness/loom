///|
test "lexer line facts: indented same-line thematic break" {
  assert_true(
    LineFactsCache().facts_at("  - - - -\n", 4).prefix is NoListItemPrefix,
  )
}
