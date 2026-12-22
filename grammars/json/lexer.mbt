// Stateless StringView step lexer for RFC 8259 JSON tokens.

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
fn next_cu_len(view : StringView, pos : Int32) -> Int32 {
  if pos >= view.length() {
    return 0
  }
  let cu = view[pos]
  if cu >= 0xD800 && cu <= 0xDBFF && pos + 1 < view.length() {
    let next = view[pos + 1]
    if next >= 0xDC00 && next <= 0xDFFF {
      return 2
    }
  }
  1
}

///|
fn lex_string(view : StringView) -> @loom.LexStep[Token] {
  let len = view.length()
  let mut i = 1 // skip opening '"'
  while i < len {
    let cu = view[i]
    if cu == '"' {
      return @loom.LexStep::Token(StringLit, len=i + 1)
    }
    if cu == '\\' {
      let esc_start = i
      i = i + 1
      if i >= len {
        return @loom.LexStep::Invalid(
          offset=0,
          len=i,
          message="unterminated string",
        )
      }
      let esc = view[i]
      if esc == 'u' {
        i = i + 1
        let mut hex = 0
        while hex < 4 && i < len && is_hex_cu(view[i]) {
          i = i + 1
          hex = hex + 1
        }
        if hex != 4 {
          let err_end = i + next_cu_len(view, i)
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
        let step = next_cu_len(view, i)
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
    } else {
      i = i + next_cu_len(view, i)
    }
  }
  @loom.LexStep::Invalid(offset=0, len~, message="unterminated string")
}

///|
fn lex_number(view : StringView) -> @loom.LexStep[Token] {
  let len = view.length()
  let mut i = 0
  if i < len && view[i] == '-' {
    i = i + 1
  }
  if i < len && view[i] == '0' {
    i = i + 1
  } else if i < len && view[i] >= '1' && view[i] <= '9' {
    i = i + 1
    while i < len && is_digit_cu(view[i]) {
      i = i + 1
    }
  }
  if i < len && view[i] == '.' && i + 1 < len && is_digit_cu(view[i + 1]) {
    i = i + 1
    while i < len && is_digit_cu(view[i]) {
      i = i + 1
    }
  }
  if i < len && (view[i] == 'e' || view[i] == 'E') {
    let saved = i
    i = i + 1
    if i < len && (view[i] == '+' || view[i] == '-') {
      i = i + 1
    }
    if i < len && is_digit_cu(view[i]) {
      while i < len && is_digit_cu(view[i]) {
        i = i + 1
      }
    } else {
      i = saved
    }
  }
  @loom.LexStep::Token(NumberLit, len=i)
}

///|
/// Stateless step lexer for JSON tokens.
pub fn json_step_lexer(view : StringView) -> @loom.LexStep[Token] {
  if view.length() == 0 {
    return @loom.LexStep::Done
  }
  let cu = view[0]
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
    let mut i = 1
    while i < view.length() && is_ws_cu(view[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(Whitespace, len=i)
  }
  if cu == '"' {
    return lex_string(view)
  }
  if cu == '-' {
    if view.length() > 1 && is_digit_cu(view[1]) {
      return lex_number(view)
    }
    return @loom.LexStep::Invalid(
      offset=0,
      len=1,
      message="Unexpected character: -",
    )
  }
  if is_digit_cu(cu) {
    return lex_number(view)
  }
  match view {
    [.. "true", ..] => @loom.LexStep::Token(True, len=4)
    [.. "false", ..] => @loom.LexStep::Token(False, len=5)
    [.. "null", ..] => @loom.LexStep::Token(Null, len=4)
    [ch, ..] =>
      @loom.LexStep::Invalid(
        offset=0,
        len=next_cu_len(view, 0),
        message="Unexpected character: \{ch.to_string()}",
      )
    _ =>
      @loom.LexStep::Invalid(
        offset=0,
        len=next_cu_len(view, 0),
        message="Invalid character",
      )
  }
}

///|
/// Tokenize a full JSON source string using the stateless step lexer.
pub fn lex(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @loom.LexResult[Token] {
  let tokens : Array[@loom.TokenInfo[Token]] = []
  let mut pos = 0
  let len = input.length()
  while pos < len {
    let slice = input.unsafe_view(start=pos, end=len)
    match json_step_lexer(slice) {
      @loom.LexStep::Token(tok, len=tlen) => {
        tokens.push(@loom.TokenInfo(tok, len=tlen))
        pos = pos + tlen
      }
      @loom.LexStep::Invalid(offset~, len=elen, message~) => {
        let advance = offset + elen
        tokens.push(@loom.TokenInfo(Error(message), len=advance))
        pos = pos + advance
      }
      @loom.LexStep::Incomplete(expected~) => {
        let rem = len - pos
        tokens.push(@loom.TokenInfo(Error(expected), len=rem))
        pos = len
      }
      @loom.LexStep::Done => break
    }
  }
  ignore(source_id)
  @loom.LexResult(tokens[:])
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
