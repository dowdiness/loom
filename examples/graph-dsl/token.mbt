///|
#derive(Eq, Debug)
pub enum Token {
  Identifier
  Number
  StringLit
  Equal
  LParen
  RParen
  Colon
  Comma
  Arrow
  Newline
  Whitespace
  Error(String)
  EOF
}

///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      Identifier => "<identifier>"
      Number => "<number>"
      StringLit => "<string>"
      Equal => "="
      LParen => "("
      RParen => ")"
      Colon => ":"
      Comma => ","
      Arrow => "->"
      Newline => "\\n"
      Whitespace => " "
      Error(msg) => "<error: " + msg + ">"
      EOF => "EOF"
    },
  )
}

///|
pub impl @seam.IsTrivia for Token with fn is_trivia(self) {
  self == Whitespace
}

///|
pub impl @seam.IsEof for Token with fn is_eof(self) {
  self == EOF
}

///|
pub impl @loom.TokenKinds for Token with fn eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn error() {
  Error("")
}
