///|
/// Immutable language definition bundling lexing, parsing, and incremental settings.
pub struct Language[T, K] {
  priv lexer : Lexer[T]
  priv parse : (SyntaxContext[T, K]) -> Unit
  priv reuse_threshold : Int32
  priv max_errors : Int32
  priv policy : @seam.CstMetadataPolicy
  priv trivia_raw_kinds : ReadOnlyArray[@seam.RawKind]
  priv eof_raw_kind : @seam.RawKind
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] Language::Language(
  lexer~ : Lexer[T],
  parse~ : (SyntaxContext[T, K]) -> Unit,
  reuse_threshold? : Int32,
  max_errors? : Int32,
) -> Language[T, K] {
  let trivia_tokens = T::trivia()
  let trivia_raw : Array[@seam.RawKind] = []
  for tok in trivia_tokens {
    let rk = @seam.ToRawKind::to_raw(tok)
    if !trivia_raw.contains(rk) {
      trivia_raw.push(rk)
    }
  }
  let policy = @seam.CstMetadataPolicy::new(
    trivia_raw,
    error_kind=Some(@seam.ToRawKind::to_raw(K::error())),
    incomplete_kind=Some(@seam.ToRawKind::to_raw(K::incomplete())),
  )
  {
    lexer,
    parse,
    reuse_threshold: reuse_threshold.unwrap_or(16),
    max_errors: max_errors.unwrap_or(50),
    policy,
    trivia_raw_kinds: ReadOnlyArray::from_array(trivia_raw),
    eof_raw_kind: @seam.ToRawKind::to_raw(T::eof()),
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source_id : @diagnostic.SourceId,
  source : String,
) -> ParseSnapshot {
  let lex = (self.lexer.open_session().lex_full)(source_id, source)
  let ctx : SyntaxContext[T, K] = SyntaxContext::new(
    source_id,
    source,
    lex,
    self.max_errors,
    self.policy,
    self.trivia_raw_kinds,
    self.eof_raw_kind,
  )
  (self.parse)(ctx)
  let (syntax, diagnostics) = ctx.finish_once()
  { source_id, source, syntax, diagnostics, reuse_count: 0, revision: 0, }
}
