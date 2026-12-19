///|
fn next_char_width(source : String, pos : Int32) -> Int32 {
  match source.get_char(pos) {
    Some(ch) => ch.utf16_len()
    None => 0
  }
}

///|
/// Step-based lexer (longest-match; declaration order breaks ties).
pub fn step_lex(source : String, pos : Int32) -> @loom.LexStep[Token] {
  if pos >= source.length() {
    return Done
  }
  let view = source[pos:]
  let mut best_len = 0
  let mut best : Token? = None
  match re"^(?:(#{1,6})([ \t]))".execute(view) {
    Some(m) => {
      let len = m.content().length()
      if len > best_len {
        best_len = len
        best = Some(HeadingMarker(m.group(1).unwrap_or("").length()))
      }
    }
    None => ()
  }
  match re"^(?:([a-z]+))".execute(view) {
    Some(m) => {
      let len = m.content().length()
      if len > best_len {
        best_len = len
        best = Some(
          OffsetWord(
            m.group(1).map(fn(v) { v.start_offset() }).unwrap_or(0) * 100 +
            m.group(1).map(fn(v) { v.start_offset() + v.length() }).unwrap_or(0),
          ),
        )
      }
    }
    None => ()
  }
  match re"^(?:(`{3,})([^\r\n]*))".execute(view) {
    Some(m) => {
      let len = m.content().length()
      if len > best_len {
        best_len = len
        best = Some(
          CodeFenceOpen(
            m.group(1).unwrap_or("").length(),
            m.group(2).unwrap_or("").to_owned(),
          ),
        )
      }
    }
    None => ()
  }
  match best {
    None =>
      @loom.LexStep::Invalid(
        offset=0,
        len=next_char_width(source, pos),
        message="Unexpected character",
      )
    Some(tok) => @loom.LexStep::Token(tok, len=best_len)
  }
}
