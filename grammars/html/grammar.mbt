///|
/// HTML language definition: wires stateful raw-text lexer and parser together.
pub let html_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=Stateful(html_stateful_lexer),
  parse=parse_html_root,
  reuse_threshold=0,
  max_errors=50,
  max_depth=512,
)
