///|
test "IncrementalParser snapshots its initial source" {
  let parser = @markdown.IncrementalParser::IncrementalParser("first\n")
  let document = parser.snapshot()
  assert_eq(document.source(), "first\n")
  assert_true(document.root().view() is Document)
}

///|
test "IncrementalParser updates from authoritative source without a hint" {
  let parser = @markdown.IncrementalParser::IncrementalParser("first\n")
  let before = parser.snapshot()
  parser.update("second\n")
  assert_eq(parser.snapshot().source(), "second\n")
  assert_eq(before.source(), "first\n")
}

///|
test "IncrementalParser accepts a matching multi-edit hint" {
  let parser = @markdown.IncrementalParser::IncrementalParser("abcd\n")
  let changes = @text_change.ChangeSet::ChangeSet(source_length=5, changes=[
    @text_change.TextChange::ReplaceRange(start=0, delete_len=1, inserted="A"),
    @text_change.TextChange::ReplaceRange(start=3, delete_len=1, inserted="D"),
  ])
  parser.update("AbcD\n", changes~)
  assert_eq(parser.snapshot().source(), "AbcD\n")
}

///|
test "IncrementalParser rejects a mismatched hint without mutation" {
  let parser = @markdown.IncrementalParser::IncrementalParser("abcd\n")
  let changes = @text_change.ChangeSet::ChangeSet(source_length=5, changes=[
    @text_change.TextChange::ReplaceRange(start=0, delete_len=1, inserted="X"),
  ])
  let result : Result[Unit, Error] = Ok(parser.update("Abcd\n", changes~)) catch {
    error => Err(error)
  }
  match result {
    Err(@markdown.UpdateError::ChangeSetMismatch) => ()
    _ => fail("expected ChangeSetMismatch")
  }
  assert_eq(parser.snapshot().source(), "abcd\n")
}

///|
test "IncrementalParser::latest_update exposes validated top-level block reuse" {
  let parser = @markdown.IncrementalParser("Alpha.\n\nBeta.\n")
  let initial = parser.latest_update()
  let previous = initial.as_previous()
  let changes = @text_change.ChangeSet::ChangeSet(source_length=14, changes=[
    @text_change.TextChange::ReplaceRange(
      start=8,
      delete_len=4,
      inserted="Gamma",
    ),
  ])
  parser.update("Alpha.\n\nGamma.\n", changes~)
  let updated = parser.latest_update()
  let blocks = updated.top_level_blocks(previous~)
  assert_eq(blocks.length(), 2)
  assert_eq(blocks[0].matched_previous_block_index, Some(0))
  assert_eq(blocks[1].matched_previous_block_index, None)
}
