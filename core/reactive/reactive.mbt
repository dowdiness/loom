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
/// An isolated speculative parse produced by `Parser::preview_changes`.
///
/// Parses the candidate `ChangeSet` once so any number of attached `LastGood`
/// handles can evaluate the same candidate via `LastGood::evaluate` without
/// re-parsing, and cannot be passed to committed-history APIs such as
/// `Parser::edits_between`.
pub struct Preview {
  priv parser : Parser
  parse : @loom.ParsePreview
  changes : @text_change.ChangeSet
}

///|
/// Resolve the source owned by this preview.
pub impl @diagnostic.SourceResolver for Preview with fn resolve_source(
  self,
  source_id,
) {
  @diagnostic.SourceResolver::resolve_source(self.parse, source_id)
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
  /// True while an edit, preview, or attachment is parsing, running analyzers
  /// or publishing; re-entering the parser then is a programming error.
  mut updating : Bool
}

///|
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] Parser::Parser(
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
/// Parse `changes` against the current source without recording edit history,
/// settling `LastGood` handles, or publishing to reactive cells.
///
/// Pass the returned `Preview` to `LastGood::evaluate` on any attached handle
/// to evaluate semantic models against the same parsed candidate without
/// re-parsing.
///
/// Raises `@loom.SourceMismatch` when `changes` does not match the current
/// source. Aborts when called while this parser is updating.
pub fn Parser::preview_changes(
  self : Parser,
  changes : @text_change.ChangeSet,
) -> Preview raise @loom.SourceMismatch {
  self.with_update_guard("Parser::preview_changes", () => {
    let parse = self.parser.preview_changes(changes)
    { parser: self, parse, changes, }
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
