///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      OpenTagStart => "<"
      TagName => "<int>"
      Slash => "/"
      TagEnd => ">"
      SelfCloseEnd => "/>"
      AttrName => "<int>"
      Eq => "="
      AttrStringLit => "<int>"
      AttrStringLitUnterminated => "<int>"
      BraceOpen => "{"
      BraceClose => "}"
      ExprRawText => "<int>"
      ExprStringUnterminated => "<int>"
      Text => "<int>"
      FragmentOpen => "<>"
      FragmentClose => "</>"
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
