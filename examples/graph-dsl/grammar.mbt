///|
fn graph_token_kind(tok : Token) -> SyntaxKind {
  match tok {
    Identifier => IdentifierToken
    Number => NumberToken
    StringLit => StringToken
    Equal => EqualToken
    LParen => LParenToken
    RParen => RParenToken
    Colon => ColonToken
    Comma => CommaToken
    Arrow => ArrowToken
    Newline => NewlineToken
    Whitespace => WhitespaceToken
    Error(_) | EOF => ErrorToken
  }
}

///|
pub let graph_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(graph_step_lexer),
  token_kind=graph_token_kind,
  parse=parse_graph_root,
  reuse_threshold=0,
  max_errors=50,
)
