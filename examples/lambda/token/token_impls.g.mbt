///|
pub impl Show for Token with output(self, logger) {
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
    Lambda => 0
    Dot => 1
    LeftParen => 2
    RightParen => 3
    Plus => 4
    Minus => 5
    If => 6
    Then => 7
    Else => 8
    Fn => 43
    Let => 23
    Eq => 25
    LBrace => 29
    RBrace => 30
    Comma => 31
    Semicolon => 32
    Colon => 37
    Arrow => 38
    FatArrow => 44
    Hole => 35
    Identifier => 9
    Integer => 10
    Whitespace => 11
    Newline => 28
    Error(_) => 12
    EOF => 13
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
