///|
#derive(Debug, Eq)
pub(all) enum SyntaxKind {
  // Lexer token kinds (0..22, matching @token.Token)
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
  CodeTextToken
  IndentationToken
  NewlineToken
  ErrorToken
  EofToken
  // Parser-synthesized token kinds (23..24)
  SetextHeadingUnderlineToken
  EmphasisDelimiterToken
  // Node kinds (25..47)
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
  TaskListMarkerNode
  ReferenceLinkOpenerNode
  /// An emphasis or link that may not nest any deeper, as one run of text.
  LiteralTextNode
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
      CodeTextToken => 18
      IndentationToken => 19
      NewlineToken => 20
      ErrorToken => 21
      EofToken => 22
      SetextHeadingUnderlineToken => 23
      EmphasisDelimiterToken => 24
      DocumentNode => 25
      HeadingNode => 26
      ParagraphNode => 27
      UnorderedListNode => 28
      OrderedListNode => 29
      ListItemNode => 30
      FencedCodeBlockNode => 31
      IndentedCodeBlockNode => 32
      BoldNode => 33
      ItalicNode => 34
      InlineCodeNode => 35
      LinkNode => 36
      ErrorNode => 37
      BlockQuoteNode => 38
      ThematicBreakNode => 39
      HtmlBlockNode => 40
      LinkReferenceDefinitionNode => 41
      UriAutolinkNode => 42
      EmailAutolinkNode => 43
      InlineHtmlNode => 44
      TaskListMarkerNode => 45
      ReferenceLinkOpenerNode => 46
      LiteralTextNode => 47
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
    18 => CodeTextToken
    19 => IndentationToken
    20 => NewlineToken
    21 => ErrorToken
    22 => EofToken
    23 => SetextHeadingUnderlineToken
    24 => EmphasisDelimiterToken
    25 => DocumentNode
    26 => HeadingNode
    27 => ParagraphNode
    28 => UnorderedListNode
    29 => OrderedListNode
    30 => ListItemNode
    31 => FencedCodeBlockNode
    32 => IndentedCodeBlockNode
    33 => BoldNode
    34 => ItalicNode
    35 => InlineCodeNode
    36 => LinkNode
    37 => ErrorNode
    38 => BlockQuoteNode
    39 => ThematicBreakNode
    40 => HtmlBlockNode
    41 => LinkReferenceDefinitionNode
    42 => UriAutolinkNode
    43 => EmailAutolinkNode
    44 => InlineHtmlNode
    45 => TaskListMarkerNode
    46 => ReferenceLinkOpenerNode
    47 => LiteralTextNode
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
