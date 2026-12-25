///|
/// The edits that moved this parser's source from snapshot `from` to snapshot
/// `to`, or `Lost` when they were not all recorded: across `replace_source`,
/// once reclaimed under the parser's `EditHistoryLimit` (default
/// `KeepWhileNeeded(recent=256)`), while no `LastGood` was attached, or when
/// either snapshot was not produced by this `Parser` instance.
pub fn Parser::edits_between(
  self : Parser,
  from~ : @loom.ParseSnapshot,
  to~ : @loom.ParseSnapshot,
) -> EditHistory {
  let current = self.parser.snapshot()
  guard current.same_owner(from) && current.same_owner(to) else { return Lost }
  self.edit_log.between(from=from.revision, to=to.revision)
}

///|
/// Error raised when evaluating or committing a `Draft` after its owning
/// `Parser` has advanced past `base_revision` (including double-commit).
#derive(Eq, @debug.Debug)
pub suberror StaleDraft {
  StaleDraft(base_revision~ : Int32, current_revision~ : Int32)
}

///|
/// An uncommitted staged edit handle bound to its owning `Parser`.
///
/// Parses the candidate `ChangeSet` once so any number of attached `LastGood`
/// handles can evaluate it via `LastGood::evaluate` without re-parsing, and
/// cannot be passed to committed-history APIs such as `Parser::edits_between`.
/// Evaluated handle verdicts are memoized on the `Draft` and reused if
/// `Draft::commit` is called while the parser is still at `base_revision`.
/// Discarding a `Draft` leaves committed parser state, edit history, and
/// reactive cells untouched.
struct Draft {
  parser : Parser
  parse : @loom.ParsePreview
  changes : @text_change.ChangeSet
  evaluated : Map[Int32, (@loom.ParseSnapshot) -> () -> Unit]
}

///|
pub fn Draft::source_id(self : Draft) -> @diagnostic.SourceId {
  self.parse.source_id
}

///|
pub fn Draft::source(self : Draft) -> String {
  self.parse.source
}

///|
pub fn Draft::syntax(self : Draft) -> @seam.SyntaxNode {
  self.parse.syntax
}

///|
pub fn Draft::diagnostics(self : Draft) -> @loom.DiagnosticSet {
  self.parse.diagnostics
}

///|
pub fn Draft::changes(self : Draft) -> @text_change.ChangeSet {
  self.changes
}

///|
pub fn Draft::base_revision(self : Draft) -> Int32 {
  self.parse.base_revision
}

///|
/// Resolve the source owned by this draft.
pub impl @diagnostic.SourceResolver for Draft with fn resolve_source(
  self,
  source_id,
) {
  @diagnostic.SourceResolver::resolve_source(self.parse, source_id)
}

///|
/// Commit this staged `Draft` to its owning `Parser`, recording edit history,
/// settling every attached `LastGood` handle (reusing verdicts already
/// evaluated on this `Draft`), and publishing the new snapshot in one batch.
///
/// Raises `StaleDraft` if the parser has advanced since `draft_changes`
/// (including if this `Draft` was already committed). Aborts when called while
/// the parser is updating.
pub fn Draft::commit(self : Draft) -> Unit raise StaleDraft {
  let parser = self.parser
  parser.with_update_guard("Draft::commit", () => {
    let committed = parser.parser.snapshot()
    guard committed.revision == self.parse.base_revision else {
      raise StaleDraft(
        base_revision=self.parse.base_revision,
        current_revision=committed.revision,
      )
    }
    let next = try! parser.parser.apply_changes(self.changes)
    parser.edit_log.record(self.changes, from_revision=committed.revision)
    parser.settle_and_publish(next, cached=self.evaluated)
  })
}

///|
/// Reactive wrapper owning a `@loom.Parser` exclusively and publishing `@incr` cells.
struct Parser {
  parser : @loom.Parser
  rt : @cells.Runtime
  snapshot_input : @cells.Input[@loom.ParseSnapshot]
  mut snapshot_view : @cells.Derived[@loom.ParseSnapshot]
  mut source_view : @cells.Derived[String]
  mut syntax_view : @cells.Derived[@seam.SyntaxNode]
  mut diagnostics_view : @cells.Derived[@loom.DiagnosticSet]
  edit_log : EditLog
  /// Attached `LastGood` handles, settled in attachment order on every edit.
  mut handles : Array[HandleRegistration]
  mut next_handle_token : Int32
  /// True while an edit, draft, or attachment is parsing, running analyzers
  /// or publishing; re-entering the parser then is a programming error.
  mut updating : Bool
}

///|
pub fn[T, K] Parser::Parser(
  source : String,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
  runtime? : @cells.Runtime,
  edit_history~ : EditHistoryLimit = Default::default(),
) -> Parser {
  let edit_log = EditLog(limit=edit_history)
  let parser = @loom.Parser(source, language, source_id~)
  let initial = parser.snapshot()
  let rt = match runtime {
    Some(r) => r
    None => @incr.Runtime()
  }
  let snapshot_input = @incr.Input(rt, initial, label="loom_snapshot")
  let snapshot_view = @incr.Derived(
    rt,
    () => snapshot_input.get(),
    label="loom_snapshot_view",
  )
  let source_view = @incr.Derived(
    rt,
    () => snapshot_input.get().source,
    label="loom_source_view",
  )
  let syntax_view = @incr.Derived(
    rt,
    () => snapshot_input.get().syntax,
    label="loom_syntax_view",
  )
  let diagnostics_view = @incr.Derived(
    rt,
    () => snapshot_input.get().diagnostics,
    label="loom_diagnostics_view",
  )
  {
    parser,
    rt,
    snapshot_input,
    snapshot_view,
    source_view,
    syntax_view,
    diagnostics_view,
    edit_log,
    handles: [],
    next_handle_token: 0,
    updating: false,
  }
}

///|
/// A non-reactive point-in-time read of the parser's latest committed
/// `ParseSnapshot`. Does not record an `@incr` dependency and is safe to call
/// from any `@incr.Runtime`.
pub fn Parser::snapshot(self : Parser) -> @loom.ParseSnapshot {
  self.parser.snapshot()
}

///|
pub fn Parser::source_id(self : Parser) -> @diagnostic.SourceId {
  self.parser.source_id()
}

///|
pub fn Parser::runtime(self : Parser) -> @cells.Runtime {
  self.rt
}

///|
fn[T : Eq] live_derived(
  rt : @cells.Runtime,
  current : @cells.Derived[T],
  label~ : String,
  compute : () -> T raise Failure,
) -> @cells.Derived[T] {
  if current.is_disposed() {
    @incr.Derived(rt, compute, label~)
  } else {
    current
  }
}

///|
/// Reactive cell publishing the parser's latest committed `ParseSnapshot`.
pub fn Parser::state(self : Parser) -> @cells.Derived[@loom.ParseSnapshot] {
  let snapshot_input = self.snapshot_input
  self.snapshot_view = live_derived(
    self.rt,
    self.snapshot_view,
    label="loom_snapshot_view",
    () => snapshot_input.get(),
  )
  self.snapshot_view
}

///|
pub fn Parser::source(self : Parser) -> @cells.Derived[String] {
  let snapshot_input = self.snapshot_input
  self.source_view = live_derived(
    self.rt,
    self.source_view,
    label="loom_source_view",
    () => snapshot_input.get().source,
  )
  self.source_view
}

///|
pub fn Parser::syntax_tree(self : Parser) -> @cells.Derived[@seam.SyntaxNode] {
  let snapshot_input = self.snapshot_input
  self.syntax_view = live_derived(
    self.rt,
    self.syntax_view,
    label="loom_syntax_view",
    () => snapshot_input.get().syntax,
  )
  self.syntax_view
}

///|
pub fn Parser::diagnostics(
  self : Parser,
) -> @cells.Derived[@loom.DiagnosticSet] {
  let snapshot_input = self.snapshot_input
  self.diagnostics_view = live_derived(
    self.rt,
    self.diagnostics_view,
    label="loom_diagnostics_view",
    () => snapshot_input.get().diagnostics,
  )
  self.diagnostics_view
}

///|
/// Apply `changes` to the source, settle every attached `LastGood` against the
/// new snapshot, then publish the snapshot to the reactive cells.
///
/// Aborts when called from a lexer, grammar, analyzer or reactive listener
/// while this parser is updating. A `SourceMismatch` leaves the parser
/// unchanged.
pub fn Parser::apply_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.with_update_guard("Parser::apply_changes", () => {
    let from_revision = self.parser.snapshot().revision
    let next = self.parser.apply_changes(changes)
    self.edit_log.record(changes, from_revision~)
    self.settle_and_publish(next)
  })
}

///|
/// Stage `changes` against the current source without recording edit history,
/// settling `LastGood` handles, or publishing to reactive cells.
///
/// Pass the returned `Draft` to `LastGood::evaluate` on any attached handle to
/// evaluate semantic models against the same parsed candidate without
/// re-parsing, then call `Draft::commit` to apply it or discard it with zero
/// side effects.
///
/// Raises `@loom.SourceMismatch` when `changes` does not match the current
/// source. Aborts when called while this parser is updating.
pub fn Parser::draft_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Draft raise @loom.SourceMismatch {
  self.with_update_guard("Parser::draft_changes", () => {
    let parse = self.parser.preview_changes(changes)
    { parser: self, parse, changes, evaluated: Map([]), }
  })
}

///|
/// Replace the whole source, which discards recorded edit history, settle
/// every attached `LastGood`, then publish the new snapshot.
///
/// Aborts when called while this parser is updating.
pub fn Parser::replace_source(self : Parser, source : String) -> Unit {
  self.with_update_guard("Parser::replace_source", () => {
    let next = self.parser.replace_source(source)
    self.edit_log.restart(after_revision=next.revision)
    self.settle_and_publish(next)
  })
}

///|
/// Derive a memoized reactive AST cell from this parser's syntax tree.
///
/// Ownership contract: `Derived[Ast]` caches and publishes `Ast` values by
/// reference and uses `Eq` for reactive backdating. `Ast` must be externally
/// immutable, with `ReadOnlyArray[T]` for any exposed sequence payload or
/// accessor. For mutable or non-`Eq` semantic state, use `syntax_tree()` or
/// `keep_last_good` instead.
pub fn[Ast : Eq] Parser::derive_ast(
  self : Parser,
  algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast,
) -> @cells.Derived[Ast] {
  let syntax_view = self.syntax_tree()
  let fold = @loom.CstFold(algebra)
  @incr.Derived(
    self.rt,
    () => fold.fold(syntax_view.read_or_abort().cst_node()),
    label="loom_derived_ast",
  )
}
