///|
fn cst_parser_wbtest_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-cst-parser-wbtest")
}

///|
fn apply_single_change(
  source_id : @diagnostic.SourceId,
  old_source : String,
  start : Int32,
  delete_len : Int32,
  inserted : String,
) -> @loom.ParseSnapshot {
  let parser = @loom.Parser(old_source, lambda_language, source_id~)
  let changes = try! @text_change.ChangeSet::without_source(
    old_length=old_source.length(),
    edits=[
      @text_change.Edit::{ start, end: start + delete_len, text: inserted, },
    ],
  )
  try! parser.apply_changes(changes)
}

///|
test "reuse fires: VarRef unchanged after identifier edit" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "x + y", 0, 1, "z")
  let (full_tree, _) = parse_cst(source_id, "z + y")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
  inspect(snap.reuse_count > 0, content="true")
}

///|
test "reuse fires: lambda body VarRef unchanged after parameter edit" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "(x) => y", 1, 1, "z")
  let (full_tree, _) = parse_cst(source_id, "(z) => y")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
  inspect(snap.reuse_count > 0, content="true")
}

///|
test "incremental reuse: identifier boundary merge matches full reparse" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "x y", 1, 1, "")
  let (full_tree, _) = parse_cst(source_id, "xy")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
}

///|
test "incremental reuse: integer boundary merge matches full reparse" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "1 2", 1, 1, "")
  let (full_tree, _) = parse_cst(source_id, "12")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
}

///|
test "incremental reuse: deletion at operator boundary matches full reparse" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "x + y", 1, 1, "")
  let (full_tree, _) = parse_cst(source_id, "x+ y")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
}

///|
test "incremental reuse: preserves diagnostics on unchanged invalid subtree" {
  let source_id = cst_parser_wbtest_source_id()
  let source = "let a = (x) => +\nlet b = y\nb"
  let (old_tree, old_errors) = parse_cst(source_id, source)
  ignore(old_tree)
  inspect(old_errors.length() > 0, content="true")
  let snap = apply_single_change(source_id, source, 25, 1, "z")
  let (full_tree, full_errors) = parse_cst(
    source_id, "let a = (x) => +\nlet b = z\nb",
  )
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content=full_errors.length().to_string())
}

///|
test "reuse fires: let init IntLiteral reused after def value edit" {
  let source_id = cst_parser_wbtest_source_id()
  let snap = apply_single_change(source_id, "let x = 1\ny", 10, 1, "z")
  let (full_tree, _) = parse_cst(source_id, "let x = 1\nz")
  inspect(snap.syntax.cst_node() == full_tree, content="true")
  inspect(snap.diagnostics.length(), content="0")
  inspect(snap.reuse_count > 0, content="true")
}
