/// Error raised by `Parser::apply_changes` when a `ChangeSet` does not match the parser's current source.
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

/// Immutable parse result for a single document revision.
#derive(Eq, @debug.Debug)
pub struct ParseSnapshot {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int
  revision : Int
}

/// Live incremental parser state for a single document.
pub struct Parser {
  priv reparse_incremental : (ParseSnapshot, String, DamageRange) -> ParseSnapshot
  priv reparse_full : (@diagnostic.SourceId, String, Int) -> ParseSnapshot
  priv mut current : ParseSnapshot
}

pub fn[T : TokenKinds, K : SyntaxKinds] Parser::Parser(
  source_id : @diagnostic.SourceId,
  source : String,
  language : Language[T, K],
) -> Parser {
  let lex_session = language.lexer.open_session()
  let mut last_meta : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta] = @hashmap.HashMap(
    [],
  )
  let run_full = fn(
    id : @diagnostic.SourceId,
    src : String,
    revision : Int,
  ) -> ParseSnapshot {
    let lex = (lex_session.lex_full)(id, src)
    let ctx : SyntaxContext[T, K] = SyntaxContext::new(
      id,
      src,
      lex,
      language.max_errors,
      language.policy,
      language.trivia_raw_kinds,
      language.eof_raw_kind,
    )
    (language.parse)(ctx)
    let (syntax, diagnostics, reuse_count, meta) = ctx.finish()
    last_meta = meta
    { source_id: id, source: src, syntax, diagnostics, reuse_count, revision }
  }
  let run_incremental = fn(
    prev : ParseSnapshot,
    new_source : String,
    damage : DamageRange,
  ) -> ParseSnapshot {
    let (lex, eff_damage) = (lex_session.lex_incremental)(
      prev.source_id,
      new_source,
      damage,
    )
    let reuse_index = ReuseIndex::build(
      prev.syntax.cst_node(),
      last_meta,
      eff_damage,
      language.reuse_threshold,
    )
    let ctx : SyntaxContext[T, K] = SyntaxContext::new(
      prev.source_id,
      new_source,
      lex,
      language.max_errors,
      language.policy,
      language.trivia_raw_kinds,
      language.eof_raw_kind,
      reuse=reuse_index,
    )
    (language.parse)(ctx)
    let (syntax, diagnostics, reuse_count, meta) = ctx.finish()
    last_meta = meta
    {
      source_id: prev.source_id,
      source: new_source,
      syntax,
      diagnostics,
      reuse_count,
      revision: prev.revision + 1,
    }
  }
  let initial = run_full(source_id, source, 0)
  {
    reparse_incremental: run_incremental,
    reparse_full: run_full,
    current: initial,
  }
}

pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId {
  self.current.source_id
}

///|
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot {
  self.current
}

pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch {
  let prev = self.current
  errdefer {
    self.current = prev
  }
  if changes.source_length() != prev.source.length() {
    raise SourceMismatch
  }
  let next_source = match changes.apply(prev.source) {
    Some(s) => s
    None => raise SourceMismatch
  }
  let next = match DamageRange::from_change_set(changes) {
    Some(damage) => (self.reparse_incremental)(prev, next_source, damage)
    None =>
      {
        source_id: prev.source_id,
        source: prev.source,
        syntax: prev.syntax,
        diagnostics: prev.diagnostics,
        reuse_count: 1,
        revision: prev.revision + 1,
      }
  }
  self.current = next
  next
}

pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot {
  let prev = self.current
  let next = (self.reparse_full)(prev.source_id, source, prev.revision + 1)
  self.current = next
  next
}
