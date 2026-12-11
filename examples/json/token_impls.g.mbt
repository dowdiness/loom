///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      LBrace => "{"
      RBrace => "}"
      LBracket => "["
      RBracket => "]"
      Colon => ":"
      Comma => ","
      StringLit => "<string>"
      NumberLit => "<number>"
      True => "true"
      False => "false"
      Null => "null"
      Whitespace => " "
      Error(msg) => "<error: " + msg + ">"
      EOF => "EOF"
    },
  )
}

///|
/// Maps tokens to the same raw-kind space as SyntaxKind.
pub impl @seam.ToRawKind for Token with fn to_raw(self) {
  let n : Int32 = match self {
    LBrace => 0
    RBrace => 1
    LBracket => 2
    RBracket => 3
    Colon => 4
    Comma => 5
    StringLit => 6
    NumberLit => 7
    True => 8
    False => 9
    Null => 10
    Whitespace => 11
    Error(_) => 12
    EOF => 13
  }
  @seam.RawKind(n)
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
pub impl @loom.TokenKinds for Token with fn trivia() {
  [Whitespace]
}

///|
pub extend Token with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend Token with Show::{output, to_string}
