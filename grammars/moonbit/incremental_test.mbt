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
