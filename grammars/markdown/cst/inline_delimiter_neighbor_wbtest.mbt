///|
test "delimiter neighbor classification uses Unicode P/S data" {
  assert_true(
    delimiter_neighbor_from_char(Some('—')) ==
    @delimiter.DelimiterPunctuationOrSymbol,
  )
  assert_true(
    delimiter_neighbor_from_char(Some('£')) ==
    @delimiter.DelimiterPunctuationOrSymbol,
  )
  assert_true(
    delimiter_neighbor_from_char(Some('€')) ==
    @delimiter.DelimiterPunctuationOrSymbol,
  )
  assert_true(
    delimiter_neighbor_from_char(Some('文')) == @delimiter.DelimiterOther,
  )
}

///|
test "delimiter neighbor classification uses CommonMark whitespace" {
  // CommonMark whitespace is Unicode Zs plus TAB, LF, FF, and CR. Other
  // characters accepted by Char::is_whitespace remain ordinary neighbors.
  for
    ch in [
      '\t', '\n', '\u{000C}', '\r', ' ', '\u{00A0}', '\u{1680}', '\u{2000}', '\u{2001}',
      '\u{2002}', '\u{2003}', '\u{2004}', '\u{2005}', '\u{2006}', '\u{2007}', '\u{2008}',
      '\u{2009}', '\u{200A}', '\u{202F}', '\u{205F}', '\u{3000}',
    ] {
    assert_true(
      delimiter_neighbor_from_char(Some(ch)) == @delimiter.DelimiterWhitespace,
    )
  }
  for ch in ['\u{000B}', '\u{0085}', '\u{2028}', '\u{2029}'] {
    assert_true(
      delimiter_neighbor_from_char(Some(ch)) == @delimiter.DelimiterOther,
    )
  }
}
