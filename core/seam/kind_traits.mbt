///|
/// Convert a language-specific syntax kind to its language-agnostic RawKind.
/// Implement this on any syntax-kind type used with LanguageSpec.
pub(open) trait ToRawKind {
  fn to_raw(Self) -> RawKind
}

///|
/// Convert a language-agnostic `RawKind` back to a language-specific syntax kind.
///
/// Total by contract for trees produced by the implementing language; callers
/// passing an unrecognized `RawKind` fall back to the language's error kind.
pub(open) trait FromRawKind {
  fn from_raw(RawKind) -> Self
}

///|
/// Classify a token or syntax-kind as trivia (whitespace, comments).
/// Trivia is skipped during non-trivia token queries.
pub(open) trait IsTrivia {
  fn is_trivia(Self) -> Bool
}

///|
/// Classify a token or syntax-kind as an error sentinel.
pub(open) trait IsError {
  fn is_error(Self) -> Bool
}

///|
/// Classify a token as end-of-input.
/// Implement this on the token type T used with LanguageSpec.
pub(open) trait IsEof {
  fn is_eof(Self) -> Bool
}

///|
/// Marker trait for typed SyntaxNode view types.
/// Every view type in your language package should implement this trait.
pub(open) trait AstView {
  fn syntax_node(Self) -> SyntaxNode
  fn start(Self) -> Int32 = _
  fn end(Self) -> Int32 = _
  fn text(Self) -> String = _
  fn tight_span(Self) -> (Int32, Int32) = _
  fn contains_error(Self) -> Bool = _
}

///|
impl AstView with fn start(self) -> Int32 {
  self.syntax_node().start()
}

///|
impl AstView with fn end(self) -> Int32 {
  self.syntax_node().end()
}

///|
impl AstView with fn text(self) -> String {
  self.syntax_node().text()
}

///|
impl AstView with fn tight_span(self) -> (Int32, Int32) {
  self.syntax_node().tight_span()
}

///|
impl AstView with fn contains_error(self) -> Bool {
  self.syntax_node().contains_error()
}
