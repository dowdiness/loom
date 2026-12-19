///|
/// Static contract for a language's token type.
pub(open) trait TokenKinds: Eq + Show + @seam.ToRawKind {
  fn eof() -> Self
  fn error() -> Self
  fn trivia() -> ReadOnlyArray[Self] = _
}

///|
impl TokenKinds with fn trivia() {
  []
}

///|
/// Static contract for a language's syntax node/token kind type.
pub(open) trait SyntaxKinds: @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn incomplete() -> Self = _
}

///|
impl SyntaxKinds with fn incomplete() {
  Self::error()
}
