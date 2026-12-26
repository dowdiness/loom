// Lexer for Lambda Calculus

///|
fn is_big_alphabet_cu(cu : UInt16) -> Bool {
  cu >= 'A' && cu <= 'Z'
}

///|
fn is_small_alphabet_cu(cu : UInt16) -> Bool {
  cu >= 'a' && cu <= 'z'
}

///|
fn is_alphabet_cu(cu : UInt16) -> Bool {
  is_big_alphabet_cu(cu) || is_small_alphabet_cu(cu)
}

///|
fn is_numeric_cu(cu : UInt16) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
fn is_identifier_cu(cu : UInt16) -> Bool {
  is_alphabet_cu(cu) || is_numeric_cu(cu)
}

///|
fn is_horizontal_ws_cu(cu : UInt16) -> Bool {
  cu == ' ' || cu == '\t'
}

///|
/// Stateless step lexer for the lambda grammar (newlines as separate tokens).
pub fn lambda_step_lexer(cur : @loom.LexCursor) -> @loom.LexStep[@token.Token] {
  let raw = cur.at(0)
  if raw < 0 {
    return @loom.LexStep::Done
  }
  let cu = raw.to_uint16()
  if cu == '\n' {
    return @loom.LexStep::Token(@token.Newline, len=1)
  }
  if cu == '\r' {
    if cur.at(1) == '\n' {
      return @loom.LexStep::Token(@token.Newline, len=2)
    }
    return @loom.LexStep::Token(@token.Newline, len=1)
  }
  if is_horizontal_ws_cu(cu) {
    return @loom.LexStep::Token(
      @token.Whitespace,
      len=cur.skip_while(1, is_horizontal_ws_cu),
    )
  }
  if cu == 'λ' || cu == '\\' {
    return @loom.LexStep::Token(@token.Lambda, len=1)
  }
  if cu == '.' {
    return @loom.LexStep::Token(@token.Dot, len=1)
  }
  if cu == '(' {
    return @loom.LexStep::Token(@token.LeftParen, len=1)
  }
  if cu == ')' {
    return @loom.LexStep::Token(@token.RightParen, len=1)
  }
  if cu == '+' {
    return @loom.LexStep::Token(@token.Plus, len=1)
  }
  if cu == '-' {
    if cur.at(1) == '>' {
      return @loom.LexStep::Token(@token.Arrow, len=2)
    }
    return @loom.LexStep::Token(@token.Minus, len=1)
  }
  if cu == '=' {
    if cur.at(1) == '>' {
      return @loom.LexStep::Token(@token.FatArrow, len=2)
    }
    return @loom.LexStep::Token(@token.Eq, len=1)
  }
  if cu == '{' {
    return @loom.LexStep::Token(@token.LBrace, len=1)
  }
  if cu == '}' {
    return @loom.LexStep::Token(@token.RBrace, len=1)
  }
  if cu == ',' {
    return @loom.LexStep::Token(@token.Comma, len=1)
  }
  if cu == ';' {
    return @loom.LexStep::Token(@token.Semicolon, len=1)
  }
  if cu == ':' {
    return @loom.LexStep::Token(@token.Colon, len=1)
  }
  if cu == '_' {
    return @loom.LexStep::Token(@token.Hole, len=1)
  }
  if is_alphabet_cu(cu) {
    let i = cur.skip_while(1, is_identifier_cu)
    let token = if cur.range_equals(0, i, "if") {
      @token.Token::If
    } else if cur.range_equals(0, i, "then") {
      @token.Token::Then
    } else if cur.range_equals(0, i, "else") {
      @token.Token::Else
    } else if cur.range_equals(0, i, "fn") {
      @token.Token::Fn
    } else if cur.range_equals(0, i, "let") {
      @token.Token::Let
    } else {
      @token.Token::Identifier
    }
    return @loom.LexStep::Token(token, len=i)
  }
  if is_numeric_cu(cu) {
    return @loom.LexStep::Token(
      @token.Integer,
      len=cur.skip_while(1, is_numeric_cu),
    )
  }
  let width = cur.next_cu_len(0)
  @loom.LexStep::Invalid(
    offset=0,
    len=width,
    message="unexpected character: " + cur.text(0, width),
  )
}

///|
/// Lexer error raised by `tokenize` on invalid characters.
pub suberror LexError {
  LexError(String)
}

///|
/// Tokenize a full source string, raising `LexError` on invalid input.
/// Returns non-empty tokens (without a synthetic EOF token).
pub fn tokenize(
  input : String,
) -> Array[@loom.TokenInfo[@token.Token]] raise LexError {
  let tokens : Array[@loom.TokenInfo[@token.Token]] = []
  let mut pos : Int32 = 0
  let len = input.length()
  while pos < len {
    match lambda_step_lexer(@loom.LexCursor(input, base=pos)) {
      @loom.LexStep::Token(tok, len=tlen) => {
        tokens.push(@loom.TokenInfo(tok, len=tlen))
        pos = pos + tlen
      }
      @loom.LexStep::Invalid(message~, ..) => raise LexError(message)
      @loom.LexStep::Incomplete(expected~) =>
        raise LexError("incomplete token: expected " + expected)
      @loom.LexStep::Done => break
    }
  }
  tokens
}

///|
/// Tokenize a slice of the input string and return tokens.
pub fn tokenize_range(
  input : String,
  start : Int32,
  end : Int32,
) -> Array[@loom.TokenInfo[@token.Token]] raise LexError {
  tokenize(input[start:end].to_owned())
}

///|
/// Total structured lexer returning non-empty tokens and lexer diagnostics.
pub fn lex(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @loom.LexResult[@token.Token] {
  @loom.Lexer::Stateless(lambda_step_lexer).lex(input, source_id~)
}
