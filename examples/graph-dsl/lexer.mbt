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
fn scan_number_len(input : StringView) -> Int32 {
  let len = input.length()
  let mut i : Int32 = 0
  if i < len && input[i] == '-' {
    i = i + 1
  }
  while i < len && is_digit_cu(input[i]) {
    i = i + 1
  }
  if i + 1 < len && input[i] == '.' && is_digit_cu(input[i + 1]) {
    i = i + 1
    while i < len && is_digit_cu(input[i]) {
      i = i + 1
    }
  }
  i
}

///|
fn scan_string(input : StringView) -> @loom.LexStep[Token] {
  let len = input.length()
  let mut i : Int32 = 1 // skip opening '"'
  while i < len {
    let cu = input[i]
    if cu == '"' {
      return @loom.LexStep::Token(StringLit, len=i + 1)
    } else if cu == '\\' {
      i = i + 1
      if i >= len {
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
fn graph_step_lexer(input : StringView) -> @loom.LexStep[Token] {
  let len = input.length()
  if len == 0 {
    return @loom.LexStep::Done
  }
  let cu = input[0]
  if cu == '-' && len >= 2 && input[1] == '>' {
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
    let mut i : Int32 = 1
    while i < len && is_horizontal_ws_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(Whitespace, len=i)
  }
  if cu == '"' {
    return scan_string(input)
  }
  if (cu == '-' && len >= 2 && is_digit_cu(input[1])) || is_digit_cu(cu) {
    return @loom.LexStep::Token(Number, len=scan_number_len(input))
  }
  if is_identifier_start_cu(cu) {
    let mut i : Int32 = 1
    while i < len && is_identifier_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(Identifier, len=i)
  }
  // Consume one Unicode scalar (handling surrogate pairs).
  let width : Int32 = if cu >= 0xD800 && cu <= 0xDBFF && len >= 2 {
    2
  } else {
    1
  }
  @loom.LexStep::Invalid(
    offset=0,
    len=width,
    message="unexpected character: " + input[:width].to_owned(),
  )
}
