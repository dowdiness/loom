///|
fn make_markdown_lexer() -> @loom.Lexer[@token.Token] {
  @loom.Lexer::Stateful(
    @loom.StatefulLexer::chunked(
      initial_mode=MarkdownLexMode::LineStart,
      step=fn(src : StringView, mode : MarkdownLexMode, emit) {
        lex_chunk(src.data(), src.start_offset(), mode, emit)
      },
      can_resume=fn(_) { true },
    ),
  )
}

///|
pub let markdown_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=make_markdown_lexer(),
  parse=parse_root,
  reuse_threshold=0,
)
