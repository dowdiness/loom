///|
/// Default `SourceId` used when callers omit `source_id~` on parse or lex entry points.
pub let default_source_id : @diagnostic.SourceId = @diagnostic.SourceId(
  "<input>",
)

///|
/// Error raised by `Parser::apply_changes` and `Parser::preview_changes` when
/// a `ChangeSet` does not match the parser's current source.
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

///|
/// Immutable parse result for a single committed document revision.
#derive(@debug.Debug)
pub struct ParseSnapshot {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  revision : Int32
  priv owner : Ref[Unit]
}

///|
/// Return `true` when `self` and `other` were produced by the same `Parser`
/// instance.
pub fn ParseSnapshot::same_owner(
  self : ParseSnapshot,
  other : ParseSnapshot,
) -> Bool {
  physical_equal(self.owner, other.owner)
}

///|
pub impl Eq for ParseSnapshot with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  self.revision == other.revision &&
  self.source_id == other.source_id &&
  self.reuse_count == other.reuse_count &&
  self.syntax == other.syntax &&
  self.diagnostics == other.diagnostics &&
  self.source == other.source
}

///|
/// Resolve the source snapshot owned by this immutable parse snapshot.
pub impl @diagnostic.SourceResolver for ParseSnapshot with fn resolve_source(
  self,
  source_id,
) {
  guard source_id == self.source_id else { return None }
  Some(@diagnostic.SourceSnapshot(source_id.0, self.source))
}

///|
/// Immutable result of parsing a candidate `ChangeSet` without committing it.
///
/// Unlike `ParseSnapshot`, a preview does not advance the parser's revision
/// and cannot be passed to committed-history queries.
#derive(Eq, @debug.Debug)
pub struct ParsePreview {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  base_revision : Int32
}

///|
/// Resolve the source owned by this preview.
pub impl @diagnostic.SourceResolver for ParsePreview with fn resolve_source(
  self,
  source_id,
) {
  guard source_id == self.source_id else { return None }
  Some(@diagnostic.SourceSnapshot(source_id.0, self.source))
}

///|
fn[T : TokenKinds, K : SyntaxKinds] run_incremental_parse(
  language~ : Language[T, K],
  source_id~ : @diagnostic.SourceId,
  source~ : String,
  revision~ : Int32,
  owner~ : Ref[Unit],
  lex~ : SessionLexResult[T],
  interner~ : @seam.TokenInterner,
  reuse? : ReuseCursor,
) -> (ParseSnapshot, ReuseMeta) {
  let ctx : SyntaxContext[T, K] = SyntaxContext(
    source_id,
    source,
    lex,
    language.max_errors,
    language.policy,
    language.trivia_raw_kinds,
    language.eof_raw_kind,
    reuse?,
  )
  (language.parse)(ctx)
  let parsed = ctx.finish_incremental(language.reuse_threshold, interner)
  (
    {
      source_id,
      source,
      syntax: parsed.syntax,
      diagnostics: parsed.diagnostics,
      reuse_count: parsed.reuse_count,
      revision,
      owner,
    },
    parsed.reuse_meta,
  )
}

///|
/// Live incremental parser state for a single document.
struct Parser {
  reparse_incremental : (ParseSnapshot, String, DamageRange) -> ParseSnapshot
  reparse_full : (@diagnostic.SourceId, String, Int32) -> ParseSnapshot
  preview_isolated : (ParseSnapshot, String) -> ParsePreview
  mut current : ParseSnapshot
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] Parser::Parser(
  source : String,
  language : Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> Parser {
  // Defined before committed mutable state (`lex_session`, `token_interner`,
  // `last_reuse_meta`) so lexical scoping guarantees candidate previews cannot
  // observe or mutate committed parser internals.
  let preview_isolated = fn(
    prev : ParseSnapshot,
    next_source : String,
  ) -> ParsePreview {
    let (syntax, diagnostics) = language.parse_isolated(
      prev.source_id,
      next_source,
    )
    {
      source_id: prev.source_id,
      source: next_source,
      syntax,
      diagnostics,
      base_revision: prev.revision,
    }
  }
  let owner : Ref[Unit] = Ref::Ref(())
  let lex_session = language.lexer.open_session()
  let token_interner = @seam.TokenInterner()
  let parse_full = fn(
    id : @diagnostic.SourceId,
    src : String,
    revision : Int32,
  ) -> (ParseSnapshot, ReuseMeta) {
    let lex = (lex_session.lex_full)(id, src)
    run_incremental_parse(
      language~,
      source_id=id,
      source=src,
      revision~,
      owner~,
      lex~,
      interner=token_interner,
    )
  }
  let (initial, initial_meta) = parse_full(source_id, source, 0)
  let mut last_reuse_meta = initial_meta
  let run_full = fn(
    id : @diagnostic.SourceId,
    src : String,
    revision : Int32,
  ) -> ParseSnapshot {
    token_interner.clear()
    let (snapshot, reuse_meta) = parse_full(id, src, revision)
    last_reuse_meta = reuse_meta
    snapshot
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
    let reuse_cursor = ReuseCursor(
      prev.syntax.cst_node(),
      last_reuse_meta,
      eff_damage,
    )
    let (snapshot, reuse_meta) = run_incremental_parse(
      language~,
      source_id=prev.source_id,
      source=new_source,
      revision=prev.revision + 1,
      owner~,
      lex~,
      interner=token_interner,
      reuse=reuse_cursor,
    )
    last_reuse_meta = reuse_meta
    snapshot
  }
  {
    reparse_incremental: run_incremental,
    reparse_full: run_full,
    preview_isolated,
    current: initial,
  }
}

///|
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId {
  self.current.source_id
}

///|
pub fn Parser::snapshot(self : Parser) -> ParseSnapshot {
  self.current
}

///|
pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParseSnapshot raise SourceMismatch {
  let prev = self.current
  errdefer {
    self.current = prev
  }
  let next_source = changes.apply(prev.source) catch {
    _ => raise SourceMismatch
  }
  let next = match DamageRange::from_change_set(changes) {
    Some(damage) => (self.reparse_incremental)(prev, next_source, damage)
    None => { ..prev, reuse_count: 1, revision: prev.revision + 1, }
  }
  self.current = next
  next
}

///|
/// Parse `changes` against the current source without mutating committed
/// parser state (`snapshot`, `revision`, lexer session, reuse metadata, or
/// token interner).
///
/// Raises `SourceMismatch` when `changes` does not match the current source.
pub fn Parser::preview_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> ParsePreview raise SourceMismatch {
  let prev = self.current
  let next_source = changes.apply(prev.source) catch {
    _ => raise SourceMismatch
  }
  if changes.is_empty() {
    {
      source_id: prev.source_id,
      source: prev.source,
      syntax: prev.syntax,
      diagnostics: prev.diagnostics,
      base_revision: prev.revision,
    }
  } else {
    (self.preview_isolated)(prev, next_source)
  }
}

///|
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot {
  let prev = self.current
  let next = (self.reparse_full)(prev.source_id, source, prev.revision + 1)
  self.current = next
  next
}
