///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      Ident => "<ident>"
      Colon => ":"
      Semicolon => ";"
      LBrace => "{"
      RBrace => "}"
      Number => "<int>"
      Whitespace => "whitespace"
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
