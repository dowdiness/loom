///|
pub let language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=@lexer.new(),
  parse=parse_root,
  reuse_threshold=0,
)
