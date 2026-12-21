///|
fn range_of(start : Int32, end : Int32) -> @diagnostic.TextRange {
  try! @diagnostic.TextRange::from_offsets(start, end)
}

///|
test "fix_to_change_set normalizes unsorted multi-edit fix" {
  let id = @diagnostic.SourceId("bridge.min")
  let source = "bad foo bad"
  let fix = try! @diagnostic.DiagnosticFix(
    id,
    title="replace bad with ok",
    applicability=Always,
    edits=[
      @diagnostic.TextReplacement(range_of(8, 11), "ok"),
      @diagnostic.TextReplacement(range_of(0, 3), "ok"),
    ],
  )
  let changes = try! @diagnostic_text_change.fix_to_change_set(fix, id, source)
  assert_eq(try! changes.apply(source), "ok foo ok")
  assert_eq(try! fix.apply(id, source), "ok foo ok")
}

///|
test "fix_to_change_set reports source mismatch" {
  let id = @diagnostic.SourceId("a.min")
  let other = @diagnostic.SourceId("b.min")
  let fix = try! @diagnostic.DiagnosticFix(id, title="edit", edits=[
    @diagnostic.TextReplacement(range_of(0, 1), "x"),
  ])
  let result : Result[
    @text_change.ChangeSet,
    @diagnostic_text_change.BridgeError,
  ] = Ok(@diagnostic_text_change.fix_to_change_set(fix, other, "abc")) catch {
    e => Err(e)
  }
  assert_eq(result, Err(FixSourceMismatch(expected=id, actual=other)))
}

///|
test "fix_to_change_set delegates bounds and UTF-16 validation to ChangeSet" {
  let id = @diagnostic.SourceId("u.min")
  let oob_fix = try! @diagnostic.DiagnosticFix(id, title="out of bounds", edits=[
    @diagnostic.TextReplacement(range_of(0, 10), "x"),
  ])
  let oob : Result[@text_change.ChangeSet, @diagnostic_text_change.BridgeError] = Ok(
    @diagnostic_text_change.fix_to_change_set(oob_fix, id, "short"),
  ) catch {
    e => Err(e)
  }
  assert_true(oob is Err(InvalidChange(OutOfBounds(..))))

  // 😀 is a surrogate pair (length 2 in UTF-16). Offset 1 splits it.
  let utf16_fix = try! @diagnostic.DiagnosticFix(id, title="split pair", edits=[
    @diagnostic.TextReplacement(range_of(1, 2), "x"),
  ])
  let bad_boundary : Result[
    @text_change.ChangeSet,
    @diagnostic_text_change.BridgeError,
  ] = Ok(@diagnostic_text_change.fix_to_change_set(utf16_fix, id, "😀")) catch {
    e => Err(e)
  }
  assert_true(bad_boundary is Err(InvalidChange(InvalidBoundary(..))))
}

///|
test "project_text_range handles multi-hunk edits and bias" {
  // "aa bb cc dd" (len 11) -> "XXXX bb c dd"
  let changes = try! @text_change.ChangeSet(source="aa bb cc dd", edits=[
    { start: 0, end: 2, text: "XXXX", },
    { start: 6, end: 7, text: "", },
  ])
  assert_eq(
    try! @diagnostic_text_change.project_text_range(range_of(9, 11), changes),
    range_of(10, 12),
  )
  assert_eq(
    try! @diagnostic_text_change.project_text_range(range_of(3, 5), changes),
    range_of(5, 7),
  )
  let ins = try! @text_change.ChangeSet::insert(old_length=4, at=0, text=">>")
  assert_eq(
    try! @diagnostic_text_change.project_text_range(
      range_of(0, 0),
      ins,
      start_bias=Before,
      end_bias=Before,
    ),
    range_of(0, 0),
  )
  assert_eq(
    try! @diagnostic_text_change.project_text_range(
      range_of(0, 0),
      ins,
      start_bias=After,
      end_bias=After,
    ),
    range_of(2, 2),
  )
}

///|
test "project_diagnostic isolates sources and drops stale fixes for edited source" {
  let edited = @diagnostic.SourceId("edited.min")
  let untouched = @diagnostic.SourceId("other.min")
  let stale_fix = try! @diagnostic.DiagnosticFix(edited, title="stale", edits=[
    @diagnostic.TextReplacement(range_of(5, 7), "ok"),
  ])
  let other_fix = try! @diagnostic.DiagnosticFix(untouched, title="keep", edits=[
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
    fixes=[stale_fix, other_fix],
  )
  let changes = try! @text_change.ChangeSet::insert(
    old_length=10,
    at=0,
    text="abc",
  )
  let projected = try! @diagnostic_text_change.project_diagnostic(
    diag, edited, changes,
  )
  assert_eq(
    projected.labels[0].span,
    @diagnostic.SourceSpan(edited, range_of(8, 10)),
  )
  assert_eq(
    projected.labels[1].span,
    @diagnostic.SourceSpan(untouched, range_of(5, 7)),
  )
  assert_eq(projected.fixes, [other_fix])

  let empty = try! @text_change.ChangeSet::empty(10)
  assert_eq(
    try! @diagnostic_text_change.project_diagnostic(diag, edited, empty),
    diag,
  )
}
