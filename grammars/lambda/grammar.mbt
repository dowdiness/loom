///|
fn lambda_token_kind(tok : @token.Token) -> @syntax.SyntaxKind {
  match tok {
    Lambda => LambdaToken
    Dot => DotToken
    LeftParen => LeftParenToken
    RightParen => RightParenToken
    Plus => PlusToken
    Minus => MinusToken
    If => IfKeyword
    Then => ThenKeyword
    Else => ElseKeyword
    Fn => FnKeyword
    Let => LetKeyword
    Eq => EqToken
    LBrace => LBraceToken
    RBrace => RBraceToken
    Comma => CommaToken
    Semicolon => SemicolonToken
    Colon => ColonToken
    Arrow => ArrowToken
    FatArrow => FatArrowToken
    Hole => HoleToken
    Identifier => IdentToken
    Integer => IntToken
    Whitespace => WhitespaceToken
    Newline => NewlineToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
/// Lambda language definition: handles `(FnDef | LetDef)* Expression?` sequences.
pub let lambda_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language::stateful(
  lexer=@loom.Lexer::Stateless(@lexer.lambda_step_lexer),
  token_kind=lambda_token_kind,
  initial_state=true,
  parse=parse_lambda_root,
  reuse_threshold=0,
  max_errors=50,
)
