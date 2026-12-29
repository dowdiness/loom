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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(changes))
  let actual = parser.snapshot()
  let fresh = @loom.Parser(updated, @cst.language, source_id~)
  let expected = fresh.snapshot()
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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(changes))
  let actual = parser.snapshot()
  let expected = @loom.Parser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.snapshot().syntax)
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.snapshot().diagnostics)
  assert_true(actual.reuse_count >= 0)
  let edit_start = updated.find("stable").unwrap()
  let next_source = @text_change.ChangeSet::replace(
    old_length=updated.length(),
    start=edit_start,
    end=edit_start + 1,
    text="S",
  ).apply(updated)

  apply_test_edit(parser, TestEdit(edit_start, 1, 1), next_source)
  let after_edit = parser.snapshot()
  let fresh_after_edit = @loom.Parser(next_source, @cst.language, source_id~)
  assert_eq(after_edit.syntax, fresh_after_edit.snapshot().syntax)
  assert_eq(
    syntax_block_ast(after_edit.syntax),
    parser_block_ast(fresh_after_edit),
  )
  assert_eq(after_edit.diagnostics, fresh_after_edit.snapshot().diagnostics)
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
    let parser = @loom.Parser(source, @cst.language, source_id~)
    ignore(parser.apply_changes(changes))
    let actual = parser.snapshot()
    let expected = @loom.Parser(updated, @cst.language, source_id~)
    assert_eq(actual.syntax, expected.snapshot().syntax)
    assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
    assert_eq(actual.diagnostics, expected.snapshot().diagnostics)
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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(changes))
  let actual = parser.snapshot()
  let expected = @loom.Parser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.snapshot().syntax)
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.snapshot().diagnostics)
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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(changes))
  let actual = parser.snapshot()
  let expected = @loom.Parser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.snapshot().syntax)
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.snapshot().diagnostics)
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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(evidence))
  let actual = parser.snapshot()
  let expected = @loom.Parser(updated, @cst.language, source_id~)
  assert_eq(actual.syntax, expected.snapshot().syntax)
  assert_eq(syntax_block_ast(actual.syntax), parser_block_ast(expected))
  assert_eq(actual.diagnostics, expected.snapshot().diagnostics)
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
  let parser = @loom.Parser(source, @cst.language, source_id~)
  ignore(parser.apply_changes(changes))
  let actual = parser.snapshot()
  let fresh = @loom.Parser(updated, @cst.language, source_id~)
  let expected = fresh.snapshot()
  assert_eq(actual.syntax, expected.syntax)
  assert_eq(syntax_block_ast(actual.syntax), syntax_block_ast(expected.syntax))
  assert_eq(actual.diagnostics, expected.diagnostics)
}

///|
/// The new `_` moves every later emphasis into another one. The nodes whose own
/// text and delimiters stay the same are still reused.
test "emphasis is reused when an edit changes what is around it" {
  let source_id = @diagnostic.SourceId("markdown-emphasis-reuse")
  let source = "x " + "*a* _b_ ".repeat(20) + "z_\n"
  let parser = @loom.Parser(source, @cst.language, source_id~)
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=0,
    end=2,
    text="_x ",
  )
  let actual = parser.apply_changes(changes)
  let (expected, _) = @cst.parse(source_id, "_x " + source[2:].to_owned())
  assert_eq(actual.syntax.cst_node(), expected)
  // All but the one next to the edit.
  assert_true(actual.reuse_count >= 39)
}

///|
/// In each case the text of an emphasis stays the same, and the edit outside it
/// changes how the delimiters inside pair up.
test "emphasis is reparsed when an edit changes what its delimiters mean" {
  let source_id = @diagnostic.SourceId("markdown-emphasis-stale")
  let cases = [
    ("x *x[ x* x[", 10, 11, "]"),
    ("[z *x`](`)x* x", 0, 1, ""),
    ("x *[x***x](u)* x", 0, 0, "](<u)](`)"),
  ]
  for case in cases {
    let (source, start, end, text) = case
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    let parser = @loom.Parser(source, @cst.language, source_id~)
    let actual = parser.apply_changes(changes)
    let (expected, _) = @cst.parse(source_id, changes.apply(source))
    assert_eq(actual.syntax.cst_node(), expected)
  }
}

///|
/// The link's text stays the same, but the edit deletes the `)` that the `(`
/// inside it paired with, so that `(` is no longer read as text.
test "a link is reparsed when an edit changes what its brackets mean" {
  let source_id = @diagnostic.SourceId("markdown-link-stale")
  let source = "[[a](u*](u)[*](u)"
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=12,
    end=source.length(),
    text="",
  )
  let parser = @loom.Parser(source, @cst.language, source_id~)
  let actual = parser.apply_changes(changes)
  let (expected, _) = @cst.parse(source_id, "[[a](u*](u)[")
  assert_eq(actual.syntax.cst_node(), expected)
}
