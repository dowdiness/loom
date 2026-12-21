///|
fn range_of(start : Int32, end : Int32) -> @diagnostic.TextRange {
  try! @diagnostic.TextRange::from_offsets(start, end)
}

///|
test "fix_to_change_set feeds Parser::preview_changes and apply_changes" {
  let source_id = @diagnostic.SourceId("bridge.min")
  let source = "bad foo bad"
  let fix = try! @diagnostic.DiagnosticFix(
    source_id,
    title="replace bad with ok",
    applicability=Always,
    edits=[
      @diagnostic.TextReplacement(range_of(8, 11), "ok"),
      @diagnostic.TextReplacement(range_of(0, 3), "ok"),
    ],
  )
  let changes = try! @diagnostic_text_change.to_change_set(
    fix,
    source_id~,
    source~,
  )
  let parser = @loom.Parser(source, minimal_lang, source_id~)
  let preview = try! parser.preview_changes(changes)
  assert_eq(preview.source, "ok foo ok")
  assert_eq(parser.snapshot().source, source)
  let committed = try! parser.apply_changes(changes)
  assert_eq(committed.source, "ok foo ok")
}

///|
test "DiagnosticSet::project delegates to diagnostic_text_change and drops stale fixes" {
  let edited = @diagnostic.SourceId("edited.min")
  let untouched = @diagnostic.SourceId("other.min")
  let stale_fix = try! @diagnostic.DiagnosticFix(edited, title="stale", edits=[
    @diagnostic.TextReplacement(range_of(5, 7), "ok"),
  ])
  let diag = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("test"),
    severity=Error,
    message="sample",
    labels=[
      @diagnostic.DiagnosticLabel(
        Primary,
        @diagnostic.SourceSpan(edited, range_of(5, 7)),
        message="here",
      ),
      @diagnostic.DiagnosticLabel(
        Secondary,
        @diagnostic.SourceSpan(untouched, range_of(5, 7)),
        message="there",
      ),
    ],
    fixes=[stale_fix],
  )
  let changes = try! @text_change.ChangeSet::insert(
    old_length=10,
    at=0,
    text="abc",
  )
  let set = @loom.DiagnosticSet([diag])
  let projected = try! set.remap_labels(source_id=edited, through=changes)
  let projected_diag = projected.items()[0]
  assert_eq(
    projected_diag.labels[0].span,
    @diagnostic.SourceSpan(edited, range_of(8, 10)),
  )
  assert_eq(
    projected_diag.labels[1].span,
    @diagnostic.SourceSpan(untouched, range_of(5, 7)),
  )
  assert_eq(projected_diag.fixes, [])

  let empty = try! @text_change.ChangeSet::empty(10)
  assert_eq(try! set.remap_labels(source_id=edited, through=empty), set)
}
