///|
test "document update match validation rejects duplicate and invalid indexes" {
  assert_eq(validated_document_update_matches([Some(0), Some(0)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(0), Some(2)], Some(2)), [
    None,
    None,
  ])
  assert_eq(validated_document_update_matches([Some(1), Some(0)], Some(2)), [
    Some(1),
    Some(0),
  ])
}

///|
test "incremental updater shifts reused block origins to match direct lowering" {
  let source_id = @diagnostic.SourceId("markdown-incremental-shift")
  let tail =
    #|# Heading
    #|
    #|> Quote with [inline](/url "Title") and <https://example.com/>
    #|
    #|- [x] Done with `code` and **strong**
    #|- Soft
    #|break and hard  
    #|break
    #|
    #|```mbt
    #|let x = 1
    #|```
    #|
  let before = "first\n\n" + tail
  let after = "first updated\n\n" + tail
  let parser = @loom.Parser(before, @cst.language, source_id~)
  let before_snapshot = parser.snapshot()
  let after_snapshot = apply_imperative_test_edit(
    parser,
    TestEdit::insert(5, 8),
    after,
  )
  let updater = IncrementalUpdater(extensions=Extensions::task_list())
  let _ = updater.update(before_snapshot)
  let update = updater.update(after_snapshot)
  let actual = update.root
  let matches = update.matched_previous_block_indices
  let expected = from_syntax_snapshot(
    after_snapshot,
    extensions=Extensions::task_list(),
  )
  assert_eq(actual, expected)
  assert_eq(matches, [None, Some(1), Some(2), Some(3), Some(4)])
}
