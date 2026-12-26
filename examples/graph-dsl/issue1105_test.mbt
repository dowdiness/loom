///|
test "issue #1105: graph-dsl decimal lookahead (1. -> 1.2) matches full parse" {
  let old_src = "a -> b (w: 1.)"
  let changes = @text_change.ChangeSet::replace(
    old_length=old_src.length(),
    start=13,
    end=13,
    text="2",
  )
  let lang = @graph-dsl.graph_language
  let sid = @diagnostic.SourceId("graph-dsl-1105")
  let expected_src = "a -> b (w: 1.2)"
  let full = lang.parse_once(expected_src, source_id=sid)

  // 1. apply_changes
  let parser = @loom.Parser(old_src, lang, source_id=sid)
  let inc = parser.apply_changes(changes)
  assert_eq(inc.source, expected_src)
  assert_eq(inc.syntax, full.syntax)
  assert_eq(inc.diagnostics, full.diagnostics)

  // 2. draft_changes + commit
  let draft_parser = @loom.Parser(old_src, lang, source_id=sid)
  let draft = draft_parser.draft_changes(changes)
  assert_eq(draft.syntax, full.syntax)
  assert_eq(draft.diagnostics, full.diagnostics)
  let committed = draft.commit()
  assert_eq(committed.syntax, full.syntax)
  assert_eq(committed.diagnostics, full.diagnostics)
}
