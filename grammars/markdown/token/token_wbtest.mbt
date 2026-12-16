///|
test "tokens map to their corresponding syntax raw kind" {
  let cases : Array[(Token, @syntax.SyntaxKind)] = [
    (HeadingMarker(1), @syntax.AtxHeadingMarkerToken),
    (ListMarker, @syntax.ListMarkerToken),
    (
      OrderedListMarker(OrderedListMarker(start=1, delimiter=Period)),
      @syntax.OrderedListMarkerToken,
    ),
    (BlockQuoteMarker, @syntax.BlockQuoteMarkerToken),
    (ThematicBreak, @syntax.ThematicBreakToken),
    (CodeFenceOpen(3, ""), @syntax.CodeFenceOpenToken),
    (CodeFenceClose, @syntax.CodeFenceCloseToken),
    (HtmlBlockOpen("<div>"), @syntax.HtmlBlockOpenToken),
    (HtmlText("text"), @syntax.HtmlTextToken),
    (BlankLine, @syntax.BlankLineToken),
    (Star, @syntax.StarToken),
    (StarStar, @syntax.StarStarToken),
    (Underscore, @syntax.UnderscoreToken),
    (Backtick, @syntax.BacktickToken),
    (LeftBracket, @syntax.LeftBracketToken),
    (RightBracket, @syntax.RightBracketToken),
    (LeftParen, @syntax.LeftParenToken),
    (RightParen, @syntax.RightParenToken),
    (Text("text"), @syntax.TextToken),
    (CodeText("code"), @syntax.CodeTextToken),
    (Indentation("  "), @syntax.IndentationToken),
    (Newline, @syntax.NewlineToken),
    (Error("error"), @syntax.ErrorToken),
    (EOF, @syntax.EofToken),
  ]
  for pair in cases {
    let (token, kind) = pair
    assert_eq(token.to_raw(), kind.to_raw())
  }
}
