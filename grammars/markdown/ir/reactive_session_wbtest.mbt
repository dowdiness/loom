///|
test "Markdown semantic attachment bounds keyed work across 10000 edits" {
  let source_id = @diagnostic.SourceId(
    "markdown-semantic-attachment-long-churn",
  )
  let initial = "seed\n"
  let parser = @reactive.ReactiveParser(source_id, initial, @cst.language)
  let attachment = ReactiveSession(parser)
  ignore(attachment.read())
    attachment.collect()
  let mut current = initial
  for index = 0; index < 5000; index = index + 1 {
    let replacement = "unique-" + index.to_string() + "\n"
    apply_test_edit(
      parser,
      TestEdit(0, current.length(), replacement.length()),
      replacement,
    )
    ignore(attachment.read())
    attachment.collect()
    assert_true(attachment.shell.plan_by_cst.cache_len() <= 1)
    assert_true(attachment.shell.resolved_by_cst.cache_len() <= 1)
    assert_eq(attachment.shell.definition_by_label.cache_len(), 0)

    apply_test_edit(parser, TestEdit(0, replacement.length(), 0), "")
    ignore(attachment.read())
    attachment.collect()
    assert_eq(attachment.shell.plan_by_cst.cache_len(), 0)
    assert_eq(attachment.shell.resolved_by_cst.cache_len(), 0)
    assert_eq(attachment.shell.definition_by_label.cache_len(), 0)
    current = ""
  }
  attachment.dispose()
}
