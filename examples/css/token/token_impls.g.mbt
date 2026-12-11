///|
pub impl Show for Token with output(self, logger) {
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
pub impl @seam.IsTrivia for Token with is_trivia(self) {
  match self {
    Whitespace => true
    _ => false
  }
}

///|
pub impl @seam.IsEof for Token with is_eof(self) {
  match self {
    EOF => true
    _ => false
  }
}

///|
/// Maps tokens to the same raw-kind space as SyntaxKind.
pub impl @seam.ToRawKind for Token with to_raw(self) {
  let n : Int32 = match self {
    Ident => 0
    Colon => 1
    Semicolon => 2
    LBrace => 3
    RBrace => 4
    Number => 5
    Whitespace => 6
    Error(_) => 7
    EOF => 8
  }
  @seam.RawKind(n)
}

///|
pub impl @loom.TokenKinds for Token with eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with error() {
  Error("")
}

///|
pub impl @loom.TokenKinds for Token with trivia() {
  [Whitespace]
}

///|
pub extend Token with @dowdiness/seam.IsEof::{is_eof}

///|
pub extend Token with @dowdiness/seam.IsTrivia::{is_trivia}

///|
pub extend Token with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend Token with Show::{output, to_string}
