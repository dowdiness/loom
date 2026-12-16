///|
/// CommonMark 0.31.2 defines Unicode whitespace as every Zs character plus
/// TAB, LF, FF, and CR. This is intentionally narrower than
/// `Char::is_whitespace`, which also accepts VT, NEL, LS, and PS.
pub fn is_commonmark_unicode_whitespace(ch : Char) -> Bool {
  let codepoint = ch.to_int()
  codepoint == 0x09 ||
  codepoint == 0x0A ||
  codepoint == 0x0C ||
  codepoint == 0x0D ||
  codepoint == 0x20 ||
  codepoint == 0xA0 ||
  codepoint == 0x1680 ||
  (codepoint >= 0x2000 && codepoint <= 0x200A) ||
  codepoint == 0x202F ||
  codepoint == 0x205F ||
  codepoint == 0x3000
}

///|
pub fn strip_backslash_escapes(text : String) -> String {
  let buf = StringBuilder()
  let mut pending_backslash = false
  for ch in text {
    if pending_backslash {
      if ch.is_ascii_punctuation() {
        buf.write_char(ch)
      } else {
        buf.write_char('\\')
        buf.write_char(ch)
      }
      pending_backslash = false
    } else if ch == '\\' {
      pending_backslash = true
    } else {
      buf.write_char(ch)
    }
  }
  if pending_backslash {
    buf.write_char('\\')
  }
  buf.to_string()
}
