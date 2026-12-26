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
pub impl @loom.TokenKinds for Token with fn eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn error() {
  EOF
}
