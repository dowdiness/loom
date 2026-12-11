///|
/// Lambda language definition: handles `(FnDef | LetDef)* Expression?` sequences.
pub let lambda_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(@lexer.lambda_step_lexer),
  parse=parse_lambda_root,
  reuse_threshold=0,
  max_errors=50,
)

///|
/// Memoized CST-to-Term fold.
pub fn lambda_fold() -> @loom.CstFold[@ast.Term] {
  @loom.CstFold(lambda_fold_node)
}
