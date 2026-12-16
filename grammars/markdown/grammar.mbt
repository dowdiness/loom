///|
pub let markdown_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=@lexer.make_markdown_lexer(),
  parse=parse_root,
  reuse_threshold=0,
)
