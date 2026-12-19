///|
test "IncrementalParser snapshots its initial source" {
  let parser = @markdown.IncrementalParser("first\n")
  let document = parser.snapshot()
  assert_eq(document.source(), "first\n")
  assert_true(document.root().view() is Document)
}

///|
test "IncrementalParser replaces full source cleanly" {
  let parser = @markdown.IncrementalParser("first\n")
  let before = parser.snapshot()
  parser.replace_source("second\n")
  assert_eq(parser.snapshot().source(), "second\n")
  assert_eq(before.source(), "first\n")
}

///|
test "IncrementalParser applies a multi-edit ChangeSet incrementally" {
  let parser = @markdown.IncrementalParser("abcd\n")
  let changes = @text_change.ChangeSet::without_source(old_length=5, edits=[
    @text_change.Edit::{ start: 0, end: 1, text: "A", },
    @text_change.Edit::{ start: 3, end: 4, text: "D", },
  ])
  parser.apply_changes(changes)
  assert_eq(parser.snapshot().source(), "AbcD\n")
}

///|
test "IncrementalParser rejects a mismatched ChangeSet without mutation" {
  let parser = @markdown.IncrementalParser("abcd\n")
  let changes = @text_change.ChangeSet::replace(
    old_length=99,
    start=0,
    end=1,
    text="X",
  )
  let result : Result[Unit, Error] = Ok(parser.apply_changes(changes)) catch {
    error => Err(error)
  }
  match result {
    Err(@loom.SourceMismatch) => ()
    _ => fail("expected SourceMismatch")
  }
  assert_eq(parser.snapshot().source(), "abcd\n")
}

///|
test "IncrementalParser::latest_update exposes validated top-level block reuse" {
  let parser = @markdown.IncrementalParser("Alpha.\n\nBeta.\n")
  let initial = parser.latest_update()
  let previous = initial.as_previous()
  let changes = @text_change.ChangeSet::replace(
    old_length=14,
    start=8,
    end=12,
    text="Gamma",
  )
  parser.apply_changes(changes)
  let updated = parser.latest_update()
  let blocks = updated.top_level_blocks(previous~)
  assert_eq(blocks.length(), 2)
  assert_eq(blocks[0].matched_previous_block_index, Some(0))
  assert_eq(blocks[1].matched_previous_block_index, None)
}
