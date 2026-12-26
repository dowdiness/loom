///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      Lambda => "λ"
      Dot => "."
      LeftParen => "("
      RightParen => ")"
      Plus => "+"
      Minus => "-"
      If => "if"
      Then => "then"
      Else => "else"
      Fn => "fn"
      Let => "let"
      Eq => "="
      LBrace => "{"
      RBrace => "}"
      Comma => ","
      Semicolon => ";"
      Colon => ":"
      Arrow => "->"
      FatArrow => "=>"
      Hole => "_"
      Identifier => "<ident>"
      Integer => "<int>"
      Whitespace => "whitespace"
      Newline => "newline"
      Error(msg) => "<error: " + msg + ">"
      EOF => "EOF"
    },
  )
}

///|
pub impl @loom.TokenKinds for Token with fn eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn error() {
  Error("")
}

///|
pub extend Token with Show::{output, to_string}
