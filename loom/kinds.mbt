/// Static contract for a language's token type.
pub(open) trait TokenKinds : Eq + Show + @seam.ToRawKind {
  eof() -> Self
  error() -> Self
  trivia() -> ReadOnlyArray[Self]
}

/// Static contract for a language's syntax node/token kind type.
pub(open) trait SyntaxKinds : @seam.ToRawKind {
  root() -> Self
  error() -> Self
  incomplete() -> Self = _
}

impl SyntaxKinds with incomplete() {
  Self::error()
}
