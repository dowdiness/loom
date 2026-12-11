///|
/// MoonBit language definition wired with the official lexer adapter and CST parser.
pub let moonbit_language : @loom.Language[MoonToken, MoonbitSyntaxKind] = @loom.Language(
  lexer=Batch((source_id, source) => lex_moonbit(source_id, source)),
  parse=parse_moonbit_root,
  reuse_threshold=0,
  max_errors=50,
)

///|
pub fn moonbit_fold() -> @loom.CstFold[MoonbitParseShell] {
  @loom.CstFold(moonbit_fold_node)
}
