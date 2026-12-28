///|
/// MoonBit language definition wired with the official lexer adapter and CST parser.
pub let moonbit_language : @loom.Language[MoonToken, MoonbitSyntaxKind] = @loom.Language::stateful(
  lexer=@loom.Lexer::whole_source((source, emit) => {
    lex_moonbit_into(source, emit)
  }),
  token_kind=MoonToken::syntax_kind,
  initial_state=(),
  parse=parse_moonbit_root,
  reuse_threshold=0,
  max_errors=50,
)
