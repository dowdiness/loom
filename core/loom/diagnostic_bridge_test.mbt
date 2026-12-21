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
test "DiagnosticSet::remap_labels delegates to diagnostic_text_change and drops stale fixes" {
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

///|
test "remap APIs enforce source bounds even on empty changes" {
  let id = @diagnostic.SourceId("a")
  let range = range_of(1, 4)
  let span = @diagnostic.SourceSpan(id, range)
  let d = @diagnostic.Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("demo"),
    severity=Error,
    message="msg",
    labels=[@diagnostic.DiagnosticLabel(Primary, span)],
  )
  let s = @loom.DiagnosticSet([d])
  let empty = @text_change.ChangeSet::empty(3)
  let ins = @text_change.ChangeSet::insert(old_length=3, at=0, text="x")
  for cs in [empty, ins] {
    let range_error = try {
      ignore(@diagnostic_text_change.project_range(range, through=cs))
      false
    } catch {
      OutOfBounds(..) => true
      _ => false
    }
    let span_error = try {
      ignore(
        @diagnostic_text_change.project_span(span, source_id=id, through=cs),
      )
      false
    } catch {
      OutOfBounds(..) => true
      _ => false
    }
    let diag_error = try {
      ignore(@diagnostic_text_change.remap_labels(d, source_id=id, through=cs))
      false
    } catch {
      OutOfBounds(..) => true
      _ => false
    }
    let set_error = try {
      ignore(s.remap_labels(source_id=id, through=cs))
      false
    } catch {
      OutOfBounds(..) => true
      _ => false
    }
    assert_true(range_error)
    assert_true(span_error)
    assert_true(diag_error)
    assert_true(set_error)
    assert_eq(
      s.remap_labels(source_id=@diagnostic.SourceId("b"), through=cs),
      s,
    )
  }
}

///|
test "to_change_set checks adjacent surrogate boundaries before normalization" {
  let id = @diagnostic.SourceId("a")
  let fix = @diagnostic.DiagnosticFix(id, title="x", edits=[
    @diagnostic.TextReplacement(range_of(0, 1), "x"),
    @diagnostic.TextReplacement(range_of(1, 2), "y"),
  ])
  let refused = try {
    ignore(
      @diagnostic_text_change.to_change_set(fix, source_id=id, source="😀"),
    )
    false
  } catch {
    InvalidEdit(InvalidBoundary(..)) => true
    _ => false
  }
  assert_true(refused)
}
