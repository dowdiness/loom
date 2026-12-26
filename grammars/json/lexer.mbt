// Stateless LexCursor step lexer for RFC 8259 JSON tokens.

///|
fn is_digit_cu(cu : UInt16) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
fn is_hex_cu(cu : UInt16) -> Bool {
  (cu >= '0' && cu <= '9') ||
  (cu >= 'a' && cu <= 'f') ||
  (cu >= 'A' && cu <= 'F')
}

///|
fn is_ws_cu(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\n' || cu == '\r'
}

///|
fn lex_string(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let mut i : Int32 = 1 // skip opening '"'
  while true {
    let raw = cur.at(i)
    if raw < 0 {
      break
    }
    let cu = raw.to_uint16()
    if cu == '"' {
      return @loom.LexStep::Token(StringLit, len=i + 1)
    }
    if cu == '\\' {
      let esc_start = i
      i = i + 1
      let esc_raw = cur.at(i)
      if esc_raw < 0 {
        return @loom.LexStep::Invalid(
          offset=0,
          len=i,
          message="unterminated string",
        )
      }
      let esc = esc_raw.to_uint16()
      if esc == 'u' {
        i = i + 1
        let mut hex : Int32 = 0
        while hex < 4 {
          let h = cur.at(i)
          if h >= 0 && is_hex_cu(h.to_uint16()) {
            i = i + 1
            hex = hex + 1
          } else {
            break
          }
        }
        if hex != 4 {
          let err_end = i + cur.next_cu_len(i)
          return @loom.LexStep::Invalid(
            offset=esc_start,
            len=err_end - esc_start,
            message="Invalid \\u escape",
          )
        }
      } else if esc == '"' ||
        esc == '\\' ||
        esc == '/' ||
        esc == 'b' ||
        esc == 'f' ||
        esc == 'n' ||
        esc == 'r' ||
        esc == 't' {
        i = i + 1
      } else {
        let step = cur.next_cu_len(i)
        return @loom.LexStep::Invalid(
          offset=esc_start,
          len=1 + step,
          message="Invalid escape sequence",
        )
      }
    } else if cu <= 0x1F {
      return @loom.LexStep::Invalid(
        offset=i,
        len=1,
        message="Invalid control character in string",
      )
    } else if cu >= 0xD800 && cu <= 0xDBFF {
      i = i + cur.next_cu_len(i)
    } else {
      i = i + 1
    }
  }
  @loom.LexStep::Invalid(offset=0, len=i, message="unterminated string")
}

///|
fn lex_number(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let mut i : Int32 = 0
  if cur.at(i) == '-' {
    i = i + 1
  }
  let c0 = cur.at(i)
  if c0 == '0' {
    i = i + 1
  } else if c0 >= '1' && c0 <= '9' {
    i = cur.skip_while(i + 1, is_digit_cu)
  }
  if cur.at(i) == '.' {
    let next = cur.at(i + 1)
    if next >= 0 && is_digit_cu(next.to_uint16()) {
      i = cur.skip_while(i + 2, is_digit_cu)
    }
  }
  let exp = cur.at(i)
  if exp == 'e' || exp == 'E' {
    let saved = i
    i = i + 1
    let sign = cur.at(i)
    if sign == '+' || sign == '-' {
      i = i + 1
    }
    let d = cur.at(i)
    if d >= 0 && is_digit_cu(d.to_uint16()) {
      i = cur.skip_while(i + 1, is_digit_cu)
    } else {
      i = saved
    }
  }
  @loom.LexStep::Token(NumberLit, len=i)
}

///|
/// Stateless step lexer for JSON tokens.
pub fn json_step_lexer(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let raw = cur.at(0)
  if raw < 0 {
    return @loom.LexStep::Done
  }
  let cu = raw.to_uint16()
  if cu == '{' {
    return @loom.LexStep::Token(LBrace, len=1)
  }
  if cu == '}' {
    return @loom.LexStep::Token(RBrace, len=1)
  }
  if cu == '[' {
    return @loom.LexStep::Token(LBracket, len=1)
  }
  if cu == ']' {
    return @loom.LexStep::Token(RBracket, len=1)
  }
  if cu == ':' {
    return @loom.LexStep::Token(Colon, len=1)
  }
  if cu == ',' {
    return @loom.LexStep::Token(Comma, len=1)
  }
  if is_ws_cu(cu) {
    return @loom.LexStep::Token(Whitespace, len=cur.skip_while(1, is_ws_cu))
  }
  if cu == '"' {
    return lex_string(cur)
  }
  if cu == '-' {
    let next = cur.at(1)
    if next >= 0 && is_digit_cu(next.to_uint16()) {
      return lex_number(cur)
    }
    return @loom.LexStep::Invalid(
      offset=0,
      len=1,
      message="Unexpected character: -",
    )
  }
  if is_digit_cu(cu) {
    return lex_number(cur)
  }
  if cu == 't' && cur.starts_with("true") {
    return @loom.LexStep::Token(True, len=4)
  }
  if cu == 'f' && cur.starts_with("false") {
    return @loom.LexStep::Token(False, len=5)
  }
  if cu == 'n' && cur.starts_with("null") {
    return @loom.LexStep::Token(Null, len=4)
  }
  let width = cur.next_cu_len(0)
  let text = cur.slice(0, width)
  @loom.LexStep::Invalid(
    offset=0,
    len=width,
    message="Unexpected character: " + text.to_owned(),
  )
}

///|
/// Tokenize a full JSON source string using the stateless step lexer.
pub fn lex(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @loom.LexResult[Token] {
  @loom.Lexer::Stateless(json_step_lexer).lex(input, source_id~)
}

///|
/// Format a single TokenInfo for display.
pub fn print_token_info(token_info : @loom.TokenInfo[Token]) -> String {
  let tok_str = token_info.token.to_string()
  tok_str + "(" + token_info.len.to_string() + ")"
}

///|
/// Format an array of TokenInfos for display.
pub fn print_token_infos(
  tokens : ReadOnlyArray[@loom.TokenInfo[Token]],
) -> String {
  let parts : Array[String] = []
  for token_info in tokens {
    parts.push(print_token_info(token_info))
  }
  parts.join(", ")
}
