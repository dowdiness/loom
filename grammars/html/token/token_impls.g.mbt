///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      OpenTag(_) => "<int>"
      CloseTag(_) => "<int>"
      Eq => "="
      StringLit => "<int>"
      Text => "<int>"
      Comment => "<int>"
      Doctype => "<int>"
      RawText => "<int>"
      CData => "<int>"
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
