///|
pub impl Show for Token with output(self, logger) {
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
pub impl @seam.ToRawKind for Token with to_raw(self) {
  let n : Int = match self {
    HeadingMarker(_) => 0
    OffsetWord(_) => 1
    CodeFenceOpen(_, _) => 2
    EOF => 3
  }
  @seam.RawKind(n)
}

///|
pub impl @loom.TokenKinds for Token with eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with error() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with trivia() {
  []
}
