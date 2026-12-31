///|
pub fn token_kind(tok : @token.Token) -> @syntax.SyntaxKind {
  match tok {
    HeadingMarker(_) => AtxHeadingMarkerToken
    ListMarker => ListMarkerToken
    OrderedListMarker(_) => OrderedListMarkerToken
    BlockQuoteMarker => BlockQuoteMarkerToken
    ThematicBreak => ThematicBreakToken
    CodeFenceOpen(_, _) => CodeFenceOpenToken
    CodeFenceClose => CodeFenceCloseToken
    HtmlBlockOpen(_) => HtmlBlockOpenToken
    HtmlText(_) => HtmlTextToken
    BlankLine => BlankLineToken
    Star => StarToken
    Underscore => UnderscoreToken
    Backtick => BacktickToken
    LeftBracket => LeftBracketToken
    RightBracket => RightBracketToken
    LeftParen => LeftParenToken
    RightParen => RightParenToken
    Text(_) => TextToken
    EscapedDelimiter(_) => EscapedDelimiterToken
    CodeText(_) => CodeTextToken
    Indentation(_) => IndentationToken
    Newline => NewlineToken
    Error => ErrorToken
    EOF => EofToken
  }
}

///|
/// A quote, list, emphasis or image opens only where at most this many nodes are
/// open, which allows 256 quotes or 128 lists. Parsing, lowering and rendering
/// all recurse per node; the deepest of them overflows Node's default stack
/// between 400 and 600 nodes.
const MAX_NESTING_DEPTH : Int32 = 255

///|
pub let language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language::stateful(
  lexer=@lexer.new(),
  token_kind~,
  initial_state=ContainerState::root(),
  parse=parse_root,
  max_depth=MAX_NESTING_DEPTH,
  reuse_threshold=0,
  definitions=@loom.Definitions(names=defined_labels, may_occur=source => {
    source.contains("]:")
  }),
)
