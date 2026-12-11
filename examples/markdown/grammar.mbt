///|
fn make_markdown_lexer() -> @loom.Lexer[Token] {
  let session = MarkdownLexSession()
  @loom.Lexer::Stateful(
    @loom.StatefulLexer(
      initial_mode=MarkdownLexMode::LineStart,
      step=fn(src : StringView, mode : MarkdownLexMode) {
        session.step(src.data(), src.start_offset(), mode)
      },
      can_resume=fn(mode) { mode is MarkdownLexMode::LineStart },
    ),
  )
}

///|
pub let markdown_language : @loom.Language[Token, SyntaxKind] = @loom.Language(
  lexer=make_markdown_lexer(),
  parse=parse_root,
  reuse_threshold=0,
)
