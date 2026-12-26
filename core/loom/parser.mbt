///|
/// Default `SourceId` used when callers omit `source_id~` on parse or lex entry points.
pub let default_source_id : @diagnostic.SourceId = @diagnostic.SourceId(
  "<input>",
)

///|
/// Error raised by `Parser::apply_changes` and `Parser::draft_changes` when
/// a `ChangeSet` does not match the parser's current source.
#derive(Eq, @debug.Debug)
pub suberror SourceMismatch

///|
pub impl Show for SourceMismatch with fn output(_self, logger) {
  logger.write_string("SourceMismatch: ChangeSet does not match current source")
}

///|
pub extend SourceMismatch with Show::{to_string}

///|
/// Error raised when committing or evaluating a `Draft` after its owning
/// `Parser` has advanced past `base_revision` (including double-commit).
#derive(Eq, @debug.Debug)
pub suberror StaleDraft {
  StaleDraft(base_revision~ : Int32, current_revision~ : Int32)
}

///|
pub impl Show for StaleDraft with fn output(self, logger) {
  let StaleDraft(base_revision~, current_revision~) = self
  logger.write_string(
    "StaleDraft(base_revision=\{base_revision}, current_revision=\{current_revision})",
  )
}

///|
pub extend StaleDraft with Show::{to_string}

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
/// An uncommitted incremental parse draft bound to its owning `Parser`.
///
/// Inspect its read-only fields (`source_id`, `source`, `syntax`,
/// `diagnostics`, `reuse_count`, `base_revision`), then call `Draft::commit`
/// to promote it in O(1) without re-parsing, or discard it with zero side
/// effects on committed parser state.
pub struct Draft {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  base_revision : Int32
  priv parser : Parser
  priv next_snapshot : ParseSnapshot
  priv mut promote : (() -> Unit)?
}

///|
/// Resolve the source owned by this draft.
pub impl @diagnostic.SourceResolver for Draft with fn resolve_source(
  self,
  source_id,
) {
  guard source_id == self.source_id else { return None }
  Some(@diagnostic.SourceSnapshot(source_id.0, self.source))
}

///|
/// Verify that this `Draft` is still based on its owning `Parser`'s current
/// revision, raising `StaleDraft` if the parser has advanced.
pub fn Draft::ensure_fresh(self : Draft) -> Unit raise StaleDraft {
  let current = self.parser.current
  guard current.revision == self.base_revision else {
    raise StaleDraft(
      base_revision=self.base_revision,
      current_revision=current.revision,
    )
  }
}

///|
/// Promote this staged `Draft` to the parser's committed snapshot in O(1)
/// without re-lexing or re-parsing.
///
/// Raises `StaleDraft` if the parser has advanced since `draft_changes`
/// (including if this `Draft` was already committed).
pub fn Draft::commit(self : Draft) -> ParseSnapshot raise StaleDraft {
  self.ensure_fresh()
  if self.promote is Some(promote) {
    self.promote = None
    promote()
  }
  self.parser.current = self.next_snapshot
  self.next_snapshot
}

///|
/// Live incremental parser state for a single document.
struct Parser {
  reparse_incremental : (ParseSnapshot, String, DamageRange) -> ParseSnapshot
  reparse_full : (@diagnostic.SourceId, String, Int32) -> ParseSnapshot
  stage_incremental : (ParseSnapshot, String, DamageRange) -> (
    ParseSnapshot,
    () -> Unit,
  )
  mut current : ParseSnapshot
}

///|
pub fn[T, K] Parser::Parser(
  source : String,
  language : Language[T, K],
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> Parser {
  let session = (language.open_session)(source_id, source)
  {
    reparse_incremental: session.reparse_incremental,
    reparse_full: session.reparse_full,
    stage_incremental: session.stage_incremental,
    current: session.initial,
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
/// Incrementally parse `changes` against the current source without mutating
/// committed parser state (`snapshot`, `revision`, lexer session, reuse
/// metadata, or token interner).
///
/// Call `Draft::commit` on the returned `Draft` to promote it in O(1), or
/// discard it with zero side effects. Raises `SourceMismatch` when `changes`
/// does not match the current source.
pub fn Parser::draft_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Draft raise SourceMismatch {
  let prev = self.current
  let next_source = changes.apply(prev.source) catch {
    _ => raise SourceMismatch
  }
  let (next_snapshot, promote) = match DamageRange::from_change_set(changes) {
    Some(damage) => {
      let (snap, promote) = (self.stage_incremental)(prev, next_source, damage)
      (snap, Some(promote))
    }
    None => ({ ..prev, reuse_count: 1, revision: prev.revision + 1, }, None)
  }
  {
    source_id: next_snapshot.source_id,
    source: next_snapshot.source,
    syntax: next_snapshot.syntax,
    diagnostics: next_snapshot.diagnostics,
    reuse_count: next_snapshot.reuse_count,
    base_revision: prev.revision,
    parser: self,
    next_snapshot,
    promote,
  }
}

///|
pub fn Parser::replace_source(self : Parser, source : String) -> ParseSnapshot {
  let prev = self.current
  let next = (self.reparse_full)(prev.source_id, source, prev.revision + 1)
  self.current = next
  next
}
