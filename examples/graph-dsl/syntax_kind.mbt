///|
#derive(Eq, Debug)
pub enum SyntaxKind {
  // Token kinds
  IdentifierToken
  NumberToken
  StringToken
  EqualToken
  LParenToken
  RParenToken
  ColonToken
  CommaToken
  ArrowToken
  NewlineToken
  WhitespaceToken
  ErrorToken
  // Node kinds
  RootNode
  ErrorNode
  BindingNode
  CallNode
  ArgumentNode
  ValueNode
  OutputNode
}

///|
pub impl Show for SyntaxKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
  let n : Int32 = match self {
    IdentifierToken => 0
    NumberToken => 1
    StringToken => 2
    EqualToken => 3
    LParenToken => 4
    RParenToken => 5
    ColonToken => 6
    CommaToken => 7
    ArrowToken => 8
    NewlineToken => 9
    WhitespaceToken => 10
    ErrorToken => 11
    RootNode => 13
    ErrorNode => 14
    BindingNode => 15
    CallNode => 16
    ArgumentNode => 17
    ValueNode => 18
    OutputNode => 19
  }
  @seam.RawKind(n)
}

///|
pub impl @seam.FromRawKind for SyntaxKind with fn from_raw(raw) {
  let @seam.RawKind(n) = raw
  match n {
    0 => IdentifierToken
    1 => NumberToken
    2 => StringToken
    3 => EqualToken
    4 => LParenToken
    5 => RParenToken
    6 => ColonToken
    7 => CommaToken
    8 => ArrowToken
    9 => NewlineToken
    10 => WhitespaceToken
    11 => ErrorToken
    13 => RootNode
    14 => ErrorNode
    15 => BindingNode
    16 => CallNode
    17 => ArgumentNode
    18 => ValueNode
    19 => OutputNode
    _ => abort("unknown raw kind: " + n.to_string())
  }
}

///|
pub impl @seam.IsTrivia for SyntaxKind with fn is_trivia(self) {
  self == WhitespaceToken
}

///|
pub impl @seam.IsError for SyntaxKind with fn is_error(self) {
  self == ErrorNode || self == ErrorToken
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn root() {
  RootNode
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn error() {
  ErrorNode
}

///|
pub extend SyntaxKind with @dowdiness/seam.FromRawKind::{from_raw}

///|
pub extend SyntaxKind with @dowdiness/seam.IsError::{is_error}

///|
pub extend SyntaxKind with @dowdiness/seam.IsTrivia::{is_trivia}

///|
pub extend SyntaxKind with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend SyntaxKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SyntaxKind with Eq::{equal, not_equal}

///|
pub extend SyntaxKind with Show::{output, to_string}
