///|
/// Regression for #1081.
test "incremental: an unclosed header keeps its error when the edit is elsewhere" {
  let cases = [
    ("// a\nfn f(", 4, 4, "b"),
    ("// a\nfn f(\n\nfn g() {\n}\n", 4, 4, "b"),
    ("let a = 1\nfn f(x : Int", 8, 9, "2"),
  ]
  for c in cases {
    let (source, start, end, text) = c
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        @moonbit-example.moonbit_language,
        label=source.escape(),
      ),
    )
  }
}

///|
/// `b + c` must not stay one operand of `*`.
test "incremental: an operand is reparsed when a tighter operator precedes it" {
  let cases = [("let a = b + c\n", 7, 7, "g *")]
  for c in cases {
    let (source, start, end, text) = c
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        @moonbit-example.moonbit_language,
        label=source.escape(),
      ),
    )
  }
}

///|
/// The header is the only node outside the edit, so it is the one reused.
test "incremental: a closed header is reused when the body changes" {
  let source = "fn f(x : Int) -> Int {\n  x\n}\n"
  let start = source.find("  x").unwrap() + 2
  let reused = @testing.assert_changes_match_full_parse(
    source,
    @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end=start + 1,
      text="y",
    ),
    @moonbit-example.moonbit_language,
  )
  inspect(reused, content="1")
}

///|
test "incremental: moonbit_language reuses unchanged top-level items with ASI" {
  let source = "let a = 1\nlet b = 2\nlet c = 3\n"
  let start = source.find("2").unwrap()
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start~,
    end=start + 1,
    text="99",
  )
  let reused = @testing.assert_changes_match_full_parse(
    source, changes, @moonbit-example.moonbit_language,
  )
  assert_true(reused > 0)
  inspect(reused, content="3")
}

///|
test "incremental: moonbit_language handles empty input and ASI at EOF" {
  let parser = @loom.Parser("", @moonbit-example.moonbit_language)
  let empty_snap = parser.snapshot()
  assert_eq(empty_snap.diagnostics.length(), 0)

  let insert_no_nl = @text_change.ChangeSet::replace(
    old_length=0,
    start=0,
    end=0,
    text="let x = 1",
  )
  let s1 = parser.apply_changes(insert_no_nl)
  assert_eq(s1.diagnostics.length(), 0)

  // Draft editing with ASI newline insertion matches apply_changes.
  let add_item = @text_change.ChangeSet::replace(
    old_length=s1.source.length(),
    start=s1.source.length(),
    end=s1.source.length(),
    text="\nlet y = 2\n",
  )
  let oracle = @loom.Parser("", @moonbit-example.moonbit_language)
  ignore(oracle.apply_changes(insert_no_nl))
  let draft = parser.draft_changes(add_item)
  let committed = draft.commit()
  let applied = oracle.apply_changes(add_item)
  assert_eq(committed, applied)
  assert_eq(committed.reuse_count, 1)
}
