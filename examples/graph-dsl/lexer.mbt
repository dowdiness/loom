///|
fn is_digit_cu(cu : UInt16) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
fn is_identifier_start_cu(cu : UInt16) -> Bool {
  (cu >= 'A' && cu <= 'Z') || (cu >= 'a' && cu <= 'z') || cu == '_'
}

///|
fn is_identifier_cu(cu : UInt16) -> Bool {
  is_identifier_start_cu(cu) || is_digit_cu(cu)
}

///|
fn is_horizontal_ws_cu(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t' || cu == '\r'
}

///|
fn scan_number_len(cur : @loom.LexCursor) -> Int32 {
  let mut i : Int32 = 0
  if cur.at(i) == '-' {
    i = i + 1
  }
  i = cur.skip_while(i, is_digit_cu)
  if cur.at(i) == '.' {
    let next = cur.at(i + 1)
    if next >= 0 && is_digit_cu(next.to_uint16()) {
      i = cur.skip_while(i + 2, is_digit_cu)
    }
  }
  i
}

///|
fn scan_string(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let mut i : Int32 = 1 // skip opening '"'
  while true {
    let raw = cur.at(i)
    if raw < 0 {
      break
    }
    let cu = raw.to_uint16()
    if cu == '"' {
      return @loom.LexStep::Token(StringLit, len=i + 1)
    } else if cu == '\\' {
      i = i + 1
      if cur.at(i) < 0 {
        return @loom.LexStep::Invalid(
          offset=0,
          len=i,
          message="unterminated string",
        )
      }
      i = i + 1
    } else if cu == '\n' || cu == '\r' {
      return @loom.LexStep::Invalid(
        offset=0,
        len=i,
        message="unterminated string",
      )
    } else {
      i = i + 1
    }
  }
  @loom.LexStep::Invalid(offset=0, len=i, message="unterminated string")
}

///|
fn graph_step_lexer(cur : @loom.LexCursor) -> @loom.LexStep[Token] {
  let raw = cur.at(0)
  if raw < 0 {
    return @loom.LexStep::Done
  }
  let cu = raw.to_uint16()
  if cu == '-' && cur.at(1) == '>' {
    return @loom.LexStep::Token(Arrow, len=2)
  }
  if cu == '=' {
    return @loom.LexStep::Token(Equal, len=1)
  }
  if cu == '(' {
    return @loom.LexStep::Token(LParen, len=1)
  }
  if cu == ')' {
    return @loom.LexStep::Token(RParen, len=1)
  }
  if cu == ':' {
    return @loom.LexStep::Token(Colon, len=1)
  }
  if cu == ',' {
    return @loom.LexStep::Token(Comma, len=1)
  }
  if cu == '\n' {
    return @loom.LexStep::Token(Newline, len=1)
  }
  if is_horizontal_ws_cu(cu) {
    return @loom.LexStep::Token(
      Whitespace,
      len=cur.skip_while(1, is_horizontal_ws_cu),
    )
  }
  if cu == '"' {
    return scan_string(cur)
  }
  if is_digit_cu(cu) {
    return @loom.LexStep::Token(Number, len=scan_number_len(cur))
  }
  if cu == '-' {
    let next = cur.at(1)
    if next >= 0 && is_digit_cu(next.to_uint16()) {
      return @loom.LexStep::Token(Number, len=scan_number_len(cur))
    }
  }
  if is_identifier_start_cu(cu) {
    return @loom.LexStep::Token(
      Identifier,
      len=cur.skip_while(1, is_identifier_cu),
    )
  }
  // Consume one Unicode scalar (handling surrogate pairs).
  let width = cur.next_cu_len(0)
  @loom.LexStep::Invalid(
    offset=0,
    len=width,
    message="unexpected character: " + cur.slice(0, width).to_owned(),
  )
}
