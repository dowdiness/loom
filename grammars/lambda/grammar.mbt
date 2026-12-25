///|
/// Lambda language definition: handles `(FnDef | LetDef)* Expression?` sequences.
pub let lambda_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language::stateful(
  lexer=@loom.Lexer::Stateless(@lexer.lambda_step_lexer),
  initial_state=LambdaState::initial(),
  parse=parse_lambda_root,
  reuse_threshold=0,
  max_errors=50,
)
