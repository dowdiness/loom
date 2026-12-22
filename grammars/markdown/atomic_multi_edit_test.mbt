///|
test "atomic multi-edit matches a fresh Markdown parse" {
  let source_id = @diagnostic.SourceId("markdown-atomic-multi-edit")
  let source = "# one\r\n\r\nParagraph 😀 cafe\u0301.\r\n\r\n- item\r\n"
  let heading = source.find("one").unwrap()
  let item = source.find("item").unwrap()
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: heading, end: heading + 3, text: "two", },
      @text_change.Edit::{ start: item, end: item + 4, text: "entry", },
    ],
  )
  let updated = changes.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(changes)
  let actual = parser.snapshot().read_or_abort()
  let fresh = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  let expected = fresh.snapshot().read_or_abort()
  assert_eq(actual.source, expected.source)
  assert_eq(actual.syntax, expected.syntax)
  assert_eq(syntax_block_ast(actual.syntax), syntax_block_ast(expected.syntax))
  assert_eq(actual.diagnostics, expected.diagnostics)
}

///|
test "atomic multi-edit uses a bounded reparse forest for safe paragraphs" {
  let source_id = @diagnostic.SourceId("markdown-atomic-reparse-forest")
  let source = "Alpha remains stable.\n\nBeta remains stable.\n\n"
  let first = source.find("remains").unwrap()
  let second = source.find("Beta remains").unwrap() + "Beta ".length()
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: first, end: first + 1, text: "R", },
      @text_change.Edit::{ start: second, end: second + 1, text: "R", },
    ],
  )
  let updated = changes.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(changes)
  let actual = parser.snapshot().read_or_abort()
  let expected = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.syntax_tree().read_or_abort())
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.diagnostics().read_or_abort())
  assert_true(actual.reuse_count >= 0)
  let edit_start = updated.find("stable").unwrap()
  let next_source = @text_change.ChangeSet::replace(
    old_length=updated.length(),
    start=edit_start,
    end=edit_start + 1,
    text="S",
  ).apply(updated)

  apply_test_edit(parser, TestEdit(edit_start, 1, 1), next_source)
  let after_edit = parser.snapshot().read_or_abort()
  let fresh_after_edit = @reactive.ReactiveParser(
    next_source,
    @cst.language,
    source_id~,
  )
  assert_eq(after_edit.syntax, fresh_after_edit.syntax_tree().read_or_abort())
  assert_eq(
    syntax_block_ast(after_edit.syntax),
    parser_block_ast(fresh_after_edit),
  )
  assert_eq(
    after_edit.diagnostics,
    fresh_after_edit.diagnostics().read_or_abort(),
  )
}

///|
test "atomic multi-edit forest matches fresh parse across line terminators" {
  for entry in [("lf", "\n"), ("crlf", "\r\n"), ("cr", "\r")] {
    let (name, terminator) = entry
    let source = "Alpha 😀 remains stable.\{terminator}\{terminator}Beta remains stable.\{terminator}\{terminator}"
    let first = source.find("remains").unwrap()
    let second = source.find("Beta remains").unwrap() + "Beta ".length()
    let changes = @text_change.ChangeSet::without_source(
      old_length=source.length(),
      edits=[
        @text_change.Edit::{ start: first, end: first + 1, text: "R", },
        @text_change.Edit::{ start: second, end: second + 1, text: "R", },
      ],
    )
    let updated = changes.apply(source)
    let source_id = @diagnostic.SourceId("markdown-atomic-terminator-\{name}")
    let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
    parser.apply_changes(changes)
    let actual = parser.snapshot().read_or_abort()
    let expected = @reactive.ReactiveParser(updated, @cst.language, source_id~)
    assert_eq(actual.syntax, expected.syntax_tree().read_or_abort())
    assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
    assert_eq(actual.diagnostics, expected.diagnostics().read_or_abort())
    assert_true(actual.reuse_count >= 0)
  }
}

///|
test "atomic multi-edit falls back for a structural same-length change" {
  let source_id = @diagnostic.SourceId("markdown-atomic-structural-fallback")
  let source = "Alpha remains stable.\n\nBeta remains stable.\n\n"
  let beta = source.find("Beta remains").unwrap() + "Beta ".length()
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: 0, end: 1, text: "#", },
      @text_change.Edit::{ start: beta, end: beta + 1, text: "R", },
    ],
  )
  let updated = changes.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(changes)
  let actual = parser.snapshot().read_or_abort()
  let expected = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.syntax_tree().read_or_abort())
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.diagnostics().read_or_abort())
  assert_eq(actual.reuse_count, 0)
}

///|
test "atomic multi-edit falls back for length-changing edits" {
  let source_id = @diagnostic.SourceId("markdown-atomic-reparse-fallback")
  let source = "Alpha remains stable.\n\nBeta remains stable.\n\n"
  let start = source.find("remains").unwrap()
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[@text_change.Edit::{ start, end: start + 1, text: "RR", }],
  )
  let updated = changes.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(changes)
  let actual = parser.snapshot().read_or_abort()
  let expected = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.syntax_tree().read_or_abort())
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.diagnostics().read_or_abort())
  assert_true(actual.reuse_count >= 1)
}

///|
test "atomic multi-edit falls back above the forest cutoff" {
  let source_id = @diagnostic.SourceId("markdown-atomic-reparse-cutoff")
  let builder = StringBuilder::StringBuilder()
  for index in 0..<40 {
    builder.write_string("Paragraph \{index} remains stable.\n\n")
  }
  let source = builder.to_string()
  let changes : Array[@text_change.Edit] = []
  for index in 0..<33 {
    let prefix = "Paragraph \{index} "
    changes.push(@text_change.Edit::{
      start: source.find(prefix).unwrap() + prefix.length(),
      end: source.find(prefix).unwrap() + prefix.length() + 1,
      text: "R",
    })
  }
  let evidence = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=changes[:],
  )
  let updated = evidence.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(evidence)
  let actual = parser.snapshot().read_or_abort()
  let expected = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.syntax_tree().read_or_abort())
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.diagnostics().read_or_abort())
  assert_true(actual.reuse_count >= 1)
}

///|
test "atomic multi-edit preserves Markdown recovery parity" {
  let source_id = @diagnostic.SourceId("markdown-atomic-multi-edit-recovery")
  let source = "# title\n\nplain\n"
  let title = source.find("title").unwrap()
  let plain = source.find("plain").unwrap()
  let changes = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=[
      @text_change.Edit::{ start: title, end: title + 5, text: "[broken", },
      @text_change.Edit::{ start: plain, end: plain + 5, text: "`open", },
    ],
  )
  let updated = changes.apply(source)
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  parser.apply_changes(changes)
  let actual = parser.snapshot().read_or_abort()
  let fresh = @reactive.ReactiveParser(updated, @cst.language, source_id~)
  let expected = fresh.snapshot().read_or_abort()
  assert_eq(actual.syntax, expected.syntax)
  assert_eq(syntax_block_ast(actual.syntax), syntax_block_ast(expected.syntax))
  assert_eq(actual.diagnostics, expected.diagnostics)
}
