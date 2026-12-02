///|
/// One step with no state carried between calls. White-box tests and
/// benchmarks use it as the stateless reference for `MarkdownLexSession::step`.
fn markdown_lex_step(
  input : String,
  pos : Int32,
  mode : MarkdownLexMode,
) -> (@core.LexStep[Token], MarkdownLexMode) {
  markdown_lex_step_inner_with_context(
    input,
    pos,
    mode,
    None,
    None,
    LineFactsCache(),
  )
}

///|
/// A stateless ModeLexer, the reference that session lexing is tested against.
let markdown_mode_lexer : @core.ModeLexer[Token, MarkdownLexMode] = {
  lex_step: markdown_lex_step,
  initial_mode: LineStart,
}
