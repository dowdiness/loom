// Deterministic work counters for the localized-edit performance envelope.

///|
fn perf_work_paragraph_doc(count : Int32) -> String {
  let out = StringBuilder()
  out.write_string("# Document Title\n\n")
  for i = 0; i < count; i = i + 1 {
    out.write_string(
      "Paragraph \{i + 1} with some content that needs parsing. ",
    )
    out.write_string("This is a *sample* paragraph with **formatting**.\n\n")
  }
  out.to_string()
}

///|
fn perf_work_find_from(
  source : String,
  target : String,
  start : Int32,
) -> Int32 {
  for i = start; i < source.length() - target.length() + 1; i = i + 1 {
    if source[i:i + target.length()].to_owned() == target {
      return i
    }
  }
  -1
}

///|
fn perf_work_middle_edit(source : String) -> (String, TestEdit) {
  let pos = perf_work_find_from(source, "sample", source.length() / 2)
  guard pos >= 0 else { abort("middle edit target not found") }
  (
    source[:pos].to_owned() + "S" + source[pos + 1:].to_owned(),
    TestEdit::replace(pos, pos + 1, pos + 1),
  )
}

///|
test "perf envelope: paragraph corpus byte sizes stay stable" {
  inspect(perf_work_paragraph_doc(10).length(), content="1029")
  inspect(perf_work_paragraph_doc(100).length(), content="10210")
  inspect(perf_work_paragraph_doc(500).length(), content="51410")
}

///|
test "perf envelope: isolated full-parse stages preserve the production result" {
  let source_id = @diagnostic.SourceId("markdown-perf-stage-parity")
  let source = perf_work_paragraph_doc(10)
  let (production_cst, production_diagnostics) = @cst.parse(source_id, source)
  let snap = @cst.language.parse_once(source, source_id~)
  assert_eq(snap.syntax.cst_node(), production_cst)
  assert_eq(snap.diagnostics, production_diagnostics)
  let staged_ir = @ir.from_syntax_snapshot(snap)
  assert_eq(staged_ir, parse(source, source_id~).root())
}

///|
fn perf_local_edit_work(count : Int32) -> (Int32, Int32, Int32) {
  let source = perf_work_paragraph_doc(count)
  let (edited, edit) = perf_work_middle_edit(source)
  let parser = @loom.Parser(
    source,
    @cst.language,
    source_id=@diagnostic.SourceId("markdown-perf-work"),
  )
  let updater = @ir.IncrementalUpdater()
  let _ = updater.update(parser.snapshot())
  let snapshot = apply_imperative_test_edit(parser, edit, edited)
  let matches = updater.update(snapshot).matched_previous_block_indices
  let mut reused = 0
  let mut recomputed = 0
  for m in matches {
    match m {
      Some(_) => reused += 1
      None => recomputed += 1
    }
  }
  (snapshot.reuse_count, reused, recomputed)
}

///|
test "perf envelope: localized AST work stays bounded across paragraph scale" {
  let small = perf_local_edit_work(10)
  let medium = perf_local_edit_work(100)
  let large = perf_local_edit_work(500)
  assert_true(small.0 > 0)
  assert_true(medium.1 > small.1)
  assert_true(large.1 > medium.1)
  assert_eq(small.2, medium.2)
  assert_eq(medium.2, large.2)
}
