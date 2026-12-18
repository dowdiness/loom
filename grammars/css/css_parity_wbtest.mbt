///|
/// CSS parser acceptance, error-recovery, and incremental parsing tests.

///|
fn css_diagnostic_start(diag : @diagnostic.Diagnostic) -> Int32 {
  match diag.labels() {
    [label, ..] => label.span().range().start().value()
    [] => abort("expected CSS diagnostic range")
  }
}

///|
test "acceptance: missing property name recovers until closing brace" {
  let snap = @loom.Parser(
    "x { ; }",
    css_language,
    source_id=@diagnostic.SourceId("css-missing-property-name"),
  ).snapshot()
  inspect(snap.diagnostics.length(), content="1")
  inspect(snap.diagnostics.items()[0].message(), content="expected '}'")
}

///|
test "acceptance: trailing garbage after declarations recovers until closing brace" {
  let snap = @loom.Parser(
    "x { color: red; 1 2 3 }",
    css_language,
    source_id=@diagnostic.SourceId("css-garbage-after-declarations"),
  ).snapshot()
  inspect(snap.diagnostics.length(), content="1")
  inspect(snap.diagnostics.items()[0].message(), content="expected '}'")
  inspect(css_diagnostic_start(snap.diagnostics.items()[0]), content="16")
}

///|
test "acceptance: missing semicolon reports error and recovers" {
  let snap = @loom.Parser(
    "x { color: red font: bold; }",
    css_language,
    source_id=@diagnostic.SourceId("css-missing-semicolon"),
  ).snapshot()
  inspect(snap.diagnostics.length(), content="2")
}

///|
test "demo: single rule, single declaration" {
  let snap = @loom.Parser(
    "div { color: red; }",
    css_language,
    source_id=@diagnostic.SourceId("css-single-rule"),
  ).snapshot()
  inspect(snap.diagnostics.is_empty(), content="true")
}

///|
test "demo: single rule, two declarations" {
  let snap = @loom.Parser(
    "div { color: red; margin: 0; }",
    css_language,
    source_id=@diagnostic.SourceId("css-two-declarations"),
  ).snapshot()
  inspect(snap.diagnostics.is_empty(), content="true")
}

///|
test "demo: multi-rule style block" {
  let snap = @loom.Parser(
    "body { color: red; margin: 0; }\nh1 { font-size: 16; }",
    css_language,
    source_id=@diagnostic.SourceId("css-real-multi-rule"),
  ).snapshot()
  inspect(snap.diagnostics.is_empty(), content="true")
}

///|
test "demo: empty rule" {
  let snap = @loom.Parser(
    "div { }",
    css_language,
    source_id=@diagnostic.SourceId("css-real-empty-rule"),
  ).snapshot()
  inspect(snap.diagnostics.is_empty(), content="true")
}

///|
test "incremental: editing a declaration matches full reparse" {
  let source = "body { color: red; margin: 0; }\nh1 { font-size: 16; }"
  let changes = @text_change.ChangeSet(source_length=source.length(), changes=[
    @text_change.TextChange::ReplaceRange(
      start=14,
      delete_len=3,
      inserted="blue",
    ),
  ])
  let _ = @testing.assert_changes_match_full_parse(
    source,
    changes,
    css_language,
    source_id=@diagnostic.SourceId("css-incremental"),
  )
}
