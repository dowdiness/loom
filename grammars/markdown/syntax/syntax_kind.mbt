///|
#derive(Debug, Eq)
pub(all) enum SyntaxKind {
  // Lexer token kinds (0..23, matching @token.Token)
  AtxHeadingMarkerToken
  ListMarkerToken
  OrderedListMarkerToken
  BlockQuoteMarkerToken
  ThematicBreakToken
  CodeFenceOpenToken
  CodeFenceCloseToken
  HtmlBlockOpenToken
  HtmlTextToken
  BlankLineToken
  StarToken
  UnderscoreToken
  BacktickToken
  LeftBracketToken
  RightBracketToken
  LeftParenToken
  RightParenToken
  TextToken
  EscapedDelimiterToken
  CodeTextToken
  IndentationToken
  NewlineToken
  ErrorToken
  EofToken
  // Parser-synthesized token kinds (24..25)
  SetextHeadingUnderlineToken
  EmphasisDelimiterToken
  // Node kinds (26..45)
  DocumentNode
  HeadingNode
  ParagraphNode
  UnorderedListNode
  OrderedListNode
  ListItemNode
  FencedCodeBlockNode
  IndentedCodeBlockNode
  BoldNode
  ItalicNode
  InlineCodeNode
  LinkNode
  ErrorNode
  BlockQuoteNode
  ThematicBreakNode
  HtmlBlockNode
  LinkReferenceDefinitionNode
  UriAutolinkNode
  EmailAutolinkNode
  InlineHtmlNode
}

///|
pub impl Show for SyntaxKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub fn SyntaxKind::is_token(self : SyntaxKind) -> Bool {
  self.to_raw().0 < DocumentNode.to_raw().0
}

///|
pub impl @seam.ToRawKind for SyntaxKind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      AtxHeadingMarkerToken => 0
      ListMarkerToken => 1
      OrderedListMarkerToken => 2
      BlockQuoteMarkerToken => 3
      ThematicBreakToken => 4
      CodeFenceOpenToken => 5
      CodeFenceCloseToken => 6
      HtmlBlockOpenToken => 7
      HtmlTextToken => 8
      BlankLineToken => 9
      StarToken => 10
      UnderscoreToken => 11
      BacktickToken => 12
      LeftBracketToken => 13
      RightBracketToken => 14
      LeftParenToken => 15
      RightParenToken => 16
      TextToken => 17
      EscapedDelimiterToken => 18
      CodeTextToken => 19
      IndentationToken => 20
      NewlineToken => 21
      ErrorToken => 22
      EofToken => 23
      SetextHeadingUnderlineToken => 24
      EmphasisDelimiterToken => 25
      DocumentNode => 26
      HeadingNode => 27
      ParagraphNode => 28
      UnorderedListNode => 29
      OrderedListNode => 30
      ListItemNode => 31
      FencedCodeBlockNode => 32
      IndentedCodeBlockNode => 33
      BoldNode => 34
      ItalicNode => 35
      InlineCodeNode => 36
      LinkNode => 37
      ErrorNode => 38
      BlockQuoteNode => 39
      ThematicBreakNode => 40
      HtmlBlockNode => 41
      LinkReferenceDefinitionNode => 42
      UriAutolinkNode => 43
      EmailAutolinkNode => 44
      InlineHtmlNode => 45
    },
  )
}

///|
pub impl @seam.FromRawKind for SyntaxKind with fn from_raw(raw) {
  match raw.0 {
    0 => AtxHeadingMarkerToken
    1 => ListMarkerToken
    2 => OrderedListMarkerToken
    3 => BlockQuoteMarkerToken
    4 => ThematicBreakToken
    5 => CodeFenceOpenToken
    6 => CodeFenceCloseToken
    7 => HtmlBlockOpenToken
    8 => HtmlTextToken
    9 => BlankLineToken
    10 => StarToken
    11 => UnderscoreToken
    12 => BacktickToken
    13 => LeftBracketToken
    14 => RightBracketToken
    15 => LeftParenToken
    16 => RightParenToken
    17 => TextToken
    18 => EscapedDelimiterToken
    19 => CodeTextToken
    20 => IndentationToken
    21 => NewlineToken
    22 => ErrorToken
    23 => EofToken
    24 => SetextHeadingUnderlineToken
    25 => EmphasisDelimiterToken
    26 => DocumentNode
    27 => HeadingNode
    28 => ParagraphNode
    29 => UnorderedListNode
    30 => OrderedListNode
    31 => ListItemNode
    32 => FencedCodeBlockNode
    33 => IndentedCodeBlockNode
    34 => BoldNode
    35 => ItalicNode
    36 => InlineCodeNode
    37 => LinkNode
    38 => ErrorNode
    39 => BlockQuoteNode
    40 => ThematicBreakNode
    41 => HtmlBlockNode
    42 => LinkReferenceDefinitionNode
    43 => UriAutolinkNode
    44 => EmailAutolinkNode
    45 => InlineHtmlNode
    _ => ErrorNode
  }
}

///|
pub extend SyntaxKind with @dowdiness/seam.FromRawKind::{from_raw}

///|
pub extend SyntaxKind with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend SyntaxKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SyntaxKind with Eq::{equal, not_equal}

///|
pub extend SyntaxKind with Show::{output, to_string}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn root() {
  DocumentNode
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn error() {
  ErrorNode
}

///|
pub impl @loom.SyntaxKinds for SyntaxKind with fn error_kinds() {
  [ErrorNode, ErrorToken]
}
