// An unknown character in a tag is one token that covers the whole character,
// never one token for each half of a surrogate pair.

///|
fn assert_lossless(source : String) -> Unit raise {
  @testing.assert_snapshot_covers_source(@jsx.jsx_language.parse_once(source))
}

///|
/// Compare incremental, draft and full parses, and the tree text with the new
/// source: the full parse alone is no reference when it loses text itself.
fn assert_edit_lossless(
  before : String,
  start : Int32,
  end : Int32,
  text : String,
) -> Unit raise {
  let changes = @text_change.ChangeSet::replace(
    old_length=before.length(),
    start~,
    end~,
    text~,
  )
  @testing.assert_draft_and_apply_match_full_parse(
    before, changes, @jsx.jsx_language,
  )
  let parser = @loom.Parser(before, @jsx.jsx_language)
  let after = before[:start].to_owned() + text + before[end:].to_owned()
  let snapshot = parser.apply_changes(changes)
  assert_eq(snapshot.source, after)
  assert_eq(snapshot.syntax.text(), after)
}

///|
test "non-BMP character in a tag is one token with one diagnostic" {
  let result = @jsx.lex(@diagnostic.SourceId("jsx-surrogate"), "<😀>")
  let starts : ReadOnlyArray[Int32] = [0, 1, 3]
  assert_eq(result.starts(), starts)
  let diagnostics = result.diagnostics().items()
  assert_eq(diagnostics.length(), 1)
  assert_eq(diagnostics[0].message, "unexpected character in tag: 😀")
  let range = diagnostics[0].labels[0].span.range
  assert_eq((range.start.value, range.end.value), (1, 3))
  // Rendering raises InvalidUtf16Boundary for a range that splits a pair.
  let snapshot = @jsx.jsx_language.parse_once("<😀>")
  for diagnostic in snapshot.diagnostics.items() {
    ignore(diagnostic.render(snapshot))
  }
}

///|
test "full parse is lossless for non-BMP characters in every lexer mode" {
  for
    source in [
      "<😀>", "<a😀b/>", "<a 😀😀=\"x\">y</a>", "<a b=\"😀\\😀\">😀</a>",
      "<a b=\"😀", "<a b=\"\\😀", "{😀\"😀\\😀\"{😀}}", "{'😀", "</😀>",
      "<😀{😀}/>",
    ] {
    assert_lossless(source)
  }
}

///|
test "incremental parse matches a full parse after non-BMP characters" {
  assert_edit_lossless("<😀😀\"\"<b>x<b> ", 0, 1, "")
}

///|
test "lone surrogates in a tag stay one-unit tokens" {
  let high = "😀".unsafe_substring(start=0, end=1)
  let low = "😀".unsafe_substring(start=1, end=2)
  assert_eq((high.length(), low.length()), (1, 1))
  for source in ["<" + high + ">", "<" + low + ">", "<a" + low + high + "/>"] {
    assert_lossless(source)
    let result = @jsx.lex(@diagnostic.SourceId("jsx-lone"), source)
    assert_eq(
      result.diagnostics().length(),
      source.length() - (if source.has_prefix("<a") { 4 } else { 2 }),
    )
  }
  // `ChangeSet` rejects unpaired text and any boundary before a low surrogate,
  // so an edit can sit near lone halves but can neither make nor join them.
  assert_edit_lossless("<" + low + high + "\"\"<b>x<b> ", 0, 0, "y")
  assert_edit_lossless("<" + high + low + "\"\"<b>x<b> ", 0, 1, "")
}
