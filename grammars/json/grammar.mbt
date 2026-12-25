///|
/// JSON language definition wiring the stateless lexer and recursive-descent parser.
pub let json_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(json_step_lexer),
  parse=parse_json_root,
  max_errors=50,
  max_depth=512,
)
