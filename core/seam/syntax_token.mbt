///|
/// Ephemeral positioned view over a `CstToken`.
/// Mirrors `SyntaxNode` but for leaf tokens.
#valtype
#derive(Debug, Eq)
struct SyntaxToken {
  cst : CstToken
  offset : Int32
}

///|
pub fn SyntaxToken::SyntaxToken(cst : CstToken, offset : Int32) -> SyntaxToken {
  { cst, offset, }
}

///|
pub fn SyntaxToken::start(self : SyntaxToken) -> Int32 {
  self.offset
}

///|
pub fn SyntaxToken::end(self : SyntaxToken) -> Int32 {
  self.offset + self.cst.text_len()
}

///|
pub fn SyntaxToken::kind(self : SyntaxToken) -> RawKind {
  self.cst.kind
}

///|
/// Zero-copy view of this token's text.
pub fn SyntaxToken::text(self : SyntaxToken) -> StringView {
  self.cst.text()
}

///|
/// Show: compact form — "SyntaxToken@[start,end)"
pub impl Hash for SyntaxToken with fn hash_combine(self, hasher) {
  hasher.combine_int(self.offset)
  hasher.combine_int(self.cst.hash)
}

///|
pub impl Show for SyntaxToken with fn output(self, logger) {
  logger.write_string("SyntaxToken@[")
  logger.write_string(self.start().to_string())
  logger.write_string(",")
  logger.write_string(self.end().to_string())
  logger.write_string(")")
}

///|
/// A child element — either an interior node or a leaf token, both positioned.
#derive(Debug, Eq)
pub(all) enum SyntaxElement {
  Node(SyntaxNode)
  Token(SyntaxToken)
}

///|
/// Result of a position query on a syntax tree.
///
/// - `None`: no tokens cover the offset (empty tree or out-of-range offset).
/// - `Single`: offset falls inside one token's span, or exactly matches a
///   zero-width token (`start == end == offset`).
/// - `Between`: offset sits exactly on the boundary between two adjacent tokens
///   (`left.end() == offset == right.start()`). The IDE caller should prefer
///   the right token for most completion/hover uses.
#derive(Debug, Eq)
pub enum TokenAtOffset {
  None
  Single(SyntaxToken)
  Between(SyntaxToken, SyntaxToken)
}

///|
pub fn SyntaxElement::start(self : SyntaxElement) -> Int32 {
  match self {
    Node(node) => node.start()
    Token(token) => token.start()
  }
}

///|
pub fn SyntaxElement::end(self : SyntaxElement) -> Int32 {
  match self {
    Node(node) => node.end()
    Token(token) => token.end()
  }
}

///|
/// The kind of the contained syntax node or token.
pub fn SyntaxElement::kind(self : SyntaxElement) -> RawKind {
  match self {
    Node(node) => node.kind()
    Token(token) => token.kind()
  }
}

///|
pub impl Hash for SyntaxElement with fn hash_combine(self, hasher) {
  match self {
    Node(node) => {
      hasher.combine_int(1)
      Hash::hash_combine(node, hasher)
    }
    Token(token) => {
      hasher.combine_int(2)
      Hash::hash_combine(token, hasher)
    }
  }
}

///|
pub impl Show for SyntaxElement with fn output(self, logger) {
  match self {
    Node(node) => Show::output(node, logger)
    Token(token) => Show::output(token, logger)
  }
}
