///|
test "markdown role view matches pure initial projection" {
  let source_id = @diagnostic.SourceId("markdown-role-view-initial")
  let source = "# Hello\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  let expected = @roles.project(parser.syntax_tree().read_or_abort())
  assert_eq(roles.current(), expected)
}

///|
test "markdown role view updates after syntax parser edit" {
  let source_id = @diagnostic.SourceId("markdown-role-view-edit")
  let source = "# Hello\n"
  let updated = "# World\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  apply_test_edit(parser, TestEdit(2, 5, 5), updated)
  let fresh_parser = @reactive.ReactiveParser(
    updated,
    @cst.language,
    source_id~,
  )
  let expected = @roles.project(fresh_parser.syntax_tree().read_or_abort())
  assert_eq(roles.current(), expected)
}

///|
test "markdown role view survives parser runtime gc" {
  let source_id = @diagnostic.SourceId("markdown-role-view-gc")
  let source = "`code`\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  parser.runtime().gc()
  let expected = @roles.project(parser.syntax_tree().read_or_abort())
  assert_eq(roles.current(), expected)
}

///|
test "markdown role view exports pure spans" {
  let source_id = @diagnostic.SourceId("markdown-role-view-export")
  let source = "[text](page_(C).html)\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  let expected = @roles.export_json(
    @roles.project(parser.syntax_tree().read_or_abort()),
  )
  assert_eq(@roles.export_json(roles.current()), expected)
}

///|
test "markdown role view leaves unmatched emphasis as ordinary text" {
  let source_id = @diagnostic.SourceId("markdown-role-view-unmatched-emphasis")
  let source = "**unclosed\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  let expected : Array[(@roles.Role, Int32, Int32)] = []
  assert_eq(markdown_test_observations(roles.current()), expected)
}

///|
test "markdown role view leaves diagnostics parser-owned" {
  let source_id = @diagnostic.SourceId("markdown-role-view-parser-diagnostics")
  let source = "**unclosed\n"
  let updated = "**changed\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let before = parser.diagnostics().read_or_abort().format()
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  ignore(roles.current())
  ignore(@roles.export_json(roles.current()))
  assert_eq(parser.diagnostics().read_or_abort().format(), before)
  apply_test_edit(parser, TestEdit(2, 8, 7), updated)
  let fresh_parser = @reactive.ReactiveParser(
    updated,
    @cst.language,
    source_id~,
  )
  assert_eq(
    parser.diagnostics().read_or_abort().format(),
    fresh_parser.diagnostics().read_or_abort().format(),
  )
}

///|
test "markdown role view returns immutable cached spans without copying" {
  let source_id = @diagnostic.SourceId("markdown-role-view-immutable-spans")
  let source = "# Hello\n"
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  defer roles.detach()
  let first = roles.current()
  let second = roles.current()
  let expected = @roles.project(parser.syntax_tree().read_or_abort())
  assert_true(physical_equal(first, second))
  assert_eq(first, expected)
}

///|
test "markdown role view detach is idempotent" {
  let source_id = @diagnostic.SourceId("markdown-role-view-detach")
  let parser = @reactive.ReactiveParser("# Hello\n", @cst.language, source_id~)
  let roles = parser.view(@roles.project, label="markdown_role_spans")
  roles.detach()
  roles.detach()
}
