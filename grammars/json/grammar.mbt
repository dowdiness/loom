///|
fn json_token_kind(tok : Token) -> SyntaxKind {
  match tok {
    LBrace => LBraceToken
    RBrace => RBraceToken
    LBracket => LBracketToken
    RBracket => RBracketToken
    Colon => ColonToken
    Comma => CommaToken
    StringLit => StringToken
    NumberLit => NumberToken
    True => TrueKeyword
    False => FalseKeyword
    Null => NullKeyword
    Whitespace => WhitespaceToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
/// JSON language definition wiring the stateless lexer and recursive-descent parser.
pub let json_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(json_step_lexer),
  token_kind=json_token_kind,
  parse=parse_json_root,
  max_errors=50,
  max_depth=512,
)
