///|
pub let graph_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(graph_step_lexer),
  parse=parse_graph_root,
  reuse_threshold=0,
  max_errors=50,
)
