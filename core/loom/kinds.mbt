///|
/// Static contract for a language's token type.
pub(open) trait TokenKinds: Eq + Show {
  fn eof() -> Self
  fn error() -> Self
}

///|
/// Static contract for a language's syntax node/token kind type.
pub(open) trait SyntaxKinds: @seam.ToRawKind {
  fn root() -> Self
  fn error() -> Self
  fn error_kinds() -> ReadOnlyArray[Self] = _
  fn trivia_kinds() -> ReadOnlyArray[Self] = _
  fn incomplete() -> Self? = _
}

///|
impl SyntaxKinds with fn error_kinds() {
  [Self::error()]
}

///|
impl SyntaxKinds with fn trivia_kinds() {
  []
}

///|
impl SyntaxKinds with fn incomplete() {
  None
}
