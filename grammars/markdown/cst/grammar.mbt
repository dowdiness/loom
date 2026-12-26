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
    CodeText(_) => CodeTextToken
    Indentation(_) => IndentationToken
    Newline => NewlineToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
pub let language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language::stateful(
  lexer=@lexer.new(),
  token_kind~,
  initial_state=ContainerState::root(),
  parse=parse_root,
  reuse_threshold=0,
)
