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
  let changes = @text_change.ChangeSet::without_source(old_length=5, edits=[
    @text_change.Edit::{ start: 0, end: 1, text: "A", },
    @text_change.Edit::{ start: 3, end: 4, text: "D", },
  ])
  parser.update("AbcD\n", changes~)
  assert_eq(parser.snapshot().source(), "AbcD\n")
}

///|
test "IncrementalParser rejects a mismatched hint without mutation" {
  let parser = @markdown.IncrementalParser::IncrementalParser("abcd\n")
  let changes = @text_change.ChangeSet::without_source(old_length=5, edits=[
    @text_change.Edit::{ start: 0, end: 1, text: "X", },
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
  let changes = @text_change.ChangeSet::without_source(old_length=14, edits=[
    @text_change.Edit::{ start: 8, end: 12, text: "Gamma", },
  ])
  parser.update("Alpha.\n\nGamma.\n", changes~)
  let updated = parser.latest_update()
  let blocks = updated.top_level_blocks(previous~)
  assert_eq(blocks.length(), 2)
  assert_eq(blocks[0].matched_previous_block_index, Some(0))
  assert_eq(blocks[1].matched_previous_block_index, None)
}
