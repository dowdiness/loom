///|
pub let language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language::stateful(
  lexer=@lexer.new(),
  initial_state=ContainerState::root(),
  parse=parse_root,
  reuse_threshold=0,
)
