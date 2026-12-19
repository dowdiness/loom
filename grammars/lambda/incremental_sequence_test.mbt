///|
/// Every intermediate state is edited incrementally and must match a fresh
/// parse. The sequence moves `let b = 2\n` in front of `let a = 1`, passing
/// through texts with stray tokens.
test "incremental parse: sequential edits through invalid states match a fresh parse" {
  let sid = @diagnostic.SourceId("lambda-sequential-edits")
  let mut source = "let a = 1\nlet b = 2\na"
  let parser = @loom.Parser(source, @lambda.lambda_language, source_id=sid)
  let check = fn(incremental : @ast.Term) -> Unit raise {
    let fresh = @lambda.syntax_node_to_term(
      @loom.Parser(source, @lambda.lambda_language, source_id=sid).snapshot().syntax,
    )
    inspect(@ast.print_term(incremental), content=@ast.print_term(fresh))
  }
  for _ in 0..<10 {
    let changes = @text_change.ChangeSet(source_length=source.length(), changes=[
      @text_change.TextChange::ReplaceRange(start=9, delete_len=1, inserted=""),
    ])
    let snap = parser.apply_changes(changes)
    source = snap.source
    check(@lambda.syntax_node_to_term(snap.syntax))
  }
  let moved = "let b = 2\n"
  for i in 0..<moved.length() {
    let ch = moved[i:i + 1].to_owned()
    let changes = @text_change.ChangeSet(source_length=source.length(), changes=[
      @text_change.TextChange::ReplaceRange(start=i, delete_len=0, inserted=ch),
    ])
    let snap = parser.apply_changes(changes)
    source = snap.source
    check(@lambda.syntax_node_to_term(snap.syntax))
  }
}

///|
/// Single deletions at a node boundary must match a fresh parse.
test "incremental parse: single deletions at a node boundary match a fresh parse" {
  let sid = @diagnostic.SourceId("lambda-boundary-deletions")
  let cases = [
    ("let a = 1\n 2\na", 9, 10),
    ("let a = 1= 2\na", 9, 11),
    ("let a = 1\n 2\na", 9, 11),
    ("let a = 1 b 2\na", 13, 14),
    ("let a = 1\nlet b = 2\na", 19, 20),
  ]
  for c in cases {
    let (source, start, end) = c
    let changes = @text_change.ChangeSet(source_length=source.length(), changes=[
      @text_change.TextChange::ReplaceRange(
        start~,
        delete_len=end - start,
        inserted="",
      ),
    ])
    let _ = @testing.assert_changes_match_full_parse(
      source,
      changes,
      @lambda.lambda_language,
      source_id=sid,
    )
  }
}
