// What a paragraph's lines mean once quote markers, indentation and blanks at
// the ends are gone. Expected output comes from commonmark.js 0.31.2.

///|
fn assert_renders(cases : ArrayView[(String, String)]) -> Unit raise {
  for case in cases {
    let (source, html) = case
    let document = @markdown.parse(source)
    assert_eq(document.html_checked(Passthrough), html, msg=source.escape())
  }
}

///|
/// Remove and restore every character of each source, comparing each step with a
/// full parse.
fn assert_single_edits_match_full_parse(
  sources : ArrayView[String],
) -> Unit raise {
  for source in sources {
    for offset in 0..<source.length() {
      let shorter = source[:offset].to_owned() + source[offset + 1:].to_owned()
      for
        case in [
          (source, TestEdit::delete(offset, offset + 1), shorter),
          (shorter, TestEdit::insert(offset, 1), source),
        ] {
        let (old_source, edit, new_source) = case
        ignore(
          assert_test_edit_matches_full_parse(
            @diagnostic.SourceId("markdown"),
            "",
            old_source,
            edit,
            new_source,
            @cst.language,
          ),
        )
      }
    }
  }
}

///|
test "a tab before a line break is text, and blanks at the end are not (#1153)" {
  assert_renders([
    ("a\t\nb", "<p>a\t\nb</p>\n"),
    ("a \t\nb", "<p>a \t\nb</p>\n"),
    ("[a]\t\nb", "<p>[a]\t\nb</p>\n"),
    ("*a*\t\nb", "<p><em>a</em>\t\nb</p>\n"),
    ("a\t", "<p>a</p>\n"),
    ("a \t ", "<p>a</p>\n"),
    ("`a`\t", "<p><code>a</code></p>\n"),
    ("- a\t\n  b\t", "<ul>\n<li>a\t\nb</li>\n</ul>\n"),
    ("# a\t", "<h1>a</h1>\n"),
    ("# a #\t", "<h1>a</h1>\n"),
    ("a\t\nb\t\n===", "<h1>a\t\nb</h1>\n"),
  ])
}

///|
test "only spaces that end a line make a hard break (#1153)" {
  assert_renders([
    ("a  \nb", "<p>a<br />\nb</p>\n"),
    ("a\t  \nb", "<p>a\t<br />\nb</p>\n"),
    ("a  \t\nb", "<p>a  \t\nb</p>\n"),
    ("a \nb", "<p>a\nb</p>\n"),
  ])
}

///|
test "a paragraph after a definition loses all of its indentation (#1153)" {
  assert_renders([("[a]: /u\n      b", "<p>b</p>\n")])
}
