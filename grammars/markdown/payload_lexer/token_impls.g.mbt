///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      HeadingMarker(_) => "<heading-marker>"
      OffsetWord(_) => "<offset-word>"
      CodeFenceOpen(_, _) => "<code-fence-open>"
      EOF => "EOF"
    },
  )
}

///|
pub impl @seam.ToRawKind for Token with fn to_raw(self) {
  let n : Int32 = match self {
    HeadingMarker(_) => 0
    OffsetWord(_) => 1
    CodeFenceOpen(_, _) => 2
    EOF => 3
  }
  @seam.RawKind(n)
}

///|
pub impl @loom.TokenKinds for Token with fn eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn error() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn trivia() {
  []
}
