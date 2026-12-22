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
pub fn lambda_step_lexer(input : StringView) -> @loom.LexStep[@token.Token] {
  let len = input.length()
  if len == 0 {
    return @loom.LexStep::Done
  }
  let cu = input[0]
  if cu == '\n' {
    return @loom.LexStep::Token(@token.Newline, len=1)
  }
  if cu == '\r' {
    if len >= 2 && input[1] == '\n' {
      return @loom.LexStep::Token(@token.Newline, len=2)
    }
    return @loom.LexStep::Token(@token.Newline, len=1)
  }
  if is_horizontal_ws_cu(cu) {
    let mut i : Int32 = 1
    while i < len && is_horizontal_ws_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(@token.Whitespace, len=i)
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
    if len >= 2 && input[1] == '>' {
      return @loom.LexStep::Token(@token.Arrow, len=2)
    }
    return @loom.LexStep::Token(@token.Minus, len=1)
  }
  if cu == '=' {
    if len >= 2 && input[1] == '>' {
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
    let mut i : Int32 = 1
    while i < len && is_identifier_cu(input[i]) {
      i = i + 1
    }
    let text = input[:i]
    let token = match text {
      "if" => @token.Token::If
      "then" => @token.Token::Then
      "else" => @token.Token::Else
      "fn" => @token.Token::Fn
      "let" => @token.Token::Let
      _ => @token.Token::Identifier
    }
    return @loom.LexStep::Token(token, len=i)
  }
  if is_numeric_cu(cu) {
    let mut i : Int32 = 1
    while i < len && is_numeric_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(@token.Integer, len=i)
  }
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
    match lambda_step_lexer(input[pos:]) {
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
