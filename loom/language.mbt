/// Immutable language definition bundling lexing, parsing, and incremental settings.
pub struct Language[T, K] {
  priv lexer : Lexer[T]
  priv parse : (SyntaxContext[T, K]) -> Unit
  priv reuse_threshold : Int
  priv max_errors : Int
}

pub fn[T, K] Language::Language(
  lexer~ : Lexer[T],
  parse~ : (SyntaxContext[T, K]) -> Unit,
  reuse_threshold? : Int,
  max_errors? : Int,
) -> Language[T, K] {
  {
    lexer,
    parse,
    reuse_threshold: reuse_threshold.unwrap_or(16),
    max_errors: max_errors.unwrap_or(50),
  }
}

pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source_id : @diagnostic.SourceId,
  source : String,
) -> ParseSnapshot {
  let lex = self.lexer.lex(source_id, source)
  let ctx : SyntaxContext[T, K] = SyntaxContext::new(
    source_id,
    source,
    lex,
    self.max_errors,
  )
  (self.parse)(ctx)
  let (syntax, diagnostics, reuse_count, _) = ctx.finish()
  { source_id, source, syntax, diagnostics, reuse_count, revision: 0 }
}
