///|
/// Immutable language definition bundling lexing, parsing, and incremental settings.
struct Language[T, K] {
  lexer : Lexer[T]
  parse : (SyntaxContext[T, K]) -> Unit
  reuse_threshold : Int32
  max_errors : Int32
  policy : @seam.SyntaxPolicy
  trivia_raw_kinds : ReadOnlyArray[@seam.RawKind]
  eof_raw_kind : @seam.RawKind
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
  let policy = @seam.SyntaxPolicy(
    trivia_kinds=trivia_raw,
    error_kind=@seam.ToRawKind::to_raw(K::error()),
    incomplete_kind=@seam.ToRawKind::to_raw(K::incomplete()),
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
/// Lex and parse `source` in a fresh, isolated session without constructing
/// incremental reuse metadata or touching any parser state.
fn[T : TokenKinds, K : SyntaxKinds] Language::parse_isolated(
  self : Language[T, K],
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.SyntaxNode, DiagnosticSet) {
  let lex = (self.lexer.open_session().lex_full)(source_id, source)
  let ctx : SyntaxContext[T, K] = SyntaxContext(
    source_id,
    source,
    lex,
    self.max_errors,
    self.policy,
    self.trivia_raw_kinds,
    self.eof_raw_kind,
  )
  (self.parse)(ctx)
  ctx.finish_once()
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] Language::parse_once(
  self : Language[T, K],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> ParseSnapshot {
  let (syntax, diagnostics) = self.parse_isolated(source_id, source)
  {
    source_id,
    source,
    syntax,
    diagnostics,
    reuse_count: 0,
    revision: 0,
    owner: Ref::Ref(()),
  }
}
