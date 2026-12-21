///|
/// The edits that moved this parser's source from snapshot `from` to snapshot
/// `to`, or `Lost` when they were not all recorded: across `replace_source`,
/// beyond the last `MAX_RECORDED_EDITS` (256) edits, while no `LastGood` was
/// attached, or when either snapshot belongs to another document.
///
/// Contract: both snapshots must come from this `ReactiveParser`. A foreign
/// `source_id` is detected and yields `Lost`, but another parser that shares
/// this parser's `SourceId` cannot be told apart and yields meaningless edits.
pub fn ReactiveParser::edits_between(
  self : ReactiveParser,
  from~ : @loom.ParseSnapshot,
  to~ : @loom.ParseSnapshot,
) -> EditHistory {
  let source_id = self.source_id()
  guard from.source_id == source_id && to.source_id == source_id else {
    return Lost
  }
  self.edit_log.between(from=from.revision, to=to.revision)
}

///|
/// An isolated speculative parse produced by `ReactiveParser::preview_changes`.
///
/// Parses the candidate `ChangeSet` once so any number of attached `LastGood`
/// handles can evaluate the same candidate via `LastGood::evaluate` without
/// re-parsing, and cannot be passed to committed-history APIs such as
/// `ReactiveParser::edits_between`.
struct Preview {
  parser : ReactiveParser
  changes : @text_change.ChangeSet
  parsed : @loom.ParsePreview
}

///|
pub fn Preview::parse(self : Preview) -> @loom.ParsePreview {
  self.parsed
}

///|
pub fn Preview::source_id(self : Preview) -> @diagnostic.SourceId {
  self.parsed.source_id
}

///|
pub fn Preview::source(self : Preview) -> String {
  self.parsed.source
}

///|
pub fn Preview::syntax(self : Preview) -> @seam.SyntaxNode {
  self.parsed.syntax
}

///|
pub fn Preview::diagnostics(self : Preview) -> @loom.DiagnosticSet {
  self.parsed.diagnostics
}

///|
pub fn Preview::base_revision(self : Preview) -> Int32 {
  self.parsed.base_revision
}

///|
pub fn Preview::changes(self : Preview) -> @text_change.ChangeSet {
  self.changes
}

///|
/// Reactive wrapper owning a `@loom.Parser` exclusively and publishing `@incr` cells.
struct ReactiveParser {
  parser : @loom.Parser
  rt : @cells.Runtime
  snapshot_input : @cells.Input[@loom.ParseSnapshot]
  snapshot_view : @cells.Derived[@loom.ParseSnapshot]
  source_view : @cells.Derived[String]
  mut syntax_view : @cells.Derived[@seam.SyntaxNode]
  diagnostics_view : @cells.Derived[@loom.DiagnosticSet]
  edit_log : EditLog
  /// Attached `LastGood` handles, settled in attachment order on every edit.
  mut handles : Array[HandleRegistration]
  mut next_handle_token : Int32
  /// True while an edit, preview, or attachment is parsing, running analyzers
  /// or publishing; re-entering the parser then is a programming error.
  mut updating : Bool
}

///|
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] ReactiveParser::ReactiveParser(
  source : String,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
  runtime? : @cells.Runtime,
) -> ReactiveParser {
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
    edit_log: EditLog(),
    handles: [],
    next_handle_token: 0,
    updating: false,
  }
}

///|
pub fn ReactiveParser::current_snapshot(
  self : ReactiveParser,
) -> @loom.ParseSnapshot {
  self.parser.snapshot()
}

///|
pub fn ReactiveParser::source_id(self : ReactiveParser) -> @diagnostic.SourceId {
  self.parser.source_id()
}

///|
pub fn ReactiveParser::runtime(self : ReactiveParser) -> @cells.Runtime {
  self.rt
}

///|
pub fn ReactiveParser::snapshot(
  self : ReactiveParser,
) -> @cells.Derived[@loom.ParseSnapshot] {
  self.snapshot_view
}

///|
pub fn ReactiveParser::source(self : ReactiveParser) -> @cells.Derived[String] {
  self.source_view
}

///|
pub fn ReactiveParser::syntax_tree(
  self : ReactiveParser,
) -> @cells.Derived[@seam.SyntaxNode] {
  if self.syntax_view.is_disposed() {
    let snapshot_input = self.snapshot_input
    self.syntax_view = @incr.Derived(
      self.rt,
      () => snapshot_input.get().syntax,
      label="loom_syntax_view",
    )
  }
  self.syntax_view
}

///|
pub fn ReactiveParser::diagnostics(
  self : ReactiveParser,
) -> @cells.Derived[@loom.DiagnosticSet] {
  self.diagnostics_view
}

///|
/// Apply `changes` to the source, settle every attached `LastGood` against the
/// new snapshot, then publish the snapshot to the reactive cells.
///
/// Aborts when called from a lexer, grammar, analyzer or reactive listener
/// while this parser is updating. A `SourceMismatch` leaves the parser
/// unchanged.
pub fn ReactiveParser::apply_changes(
  self : ReactiveParser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.with_update_guard("ReactiveParser::apply_changes", () => {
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
pub fn ReactiveParser::preview_changes(
  self : ReactiveParser,
  changes : @text_change.ChangeSet,
) -> Preview raise @loom.SourceMismatch {
  self.with_update_guard("ReactiveParser::preview_changes", () => {
    let parsed = self.parser.preview_changes(changes)
    { parser: self, changes, parsed, }
  })
}

///|
/// Replace the whole source, which discards recorded edit history, settle
/// every attached `LastGood`, then publish the new snapshot.
///
/// Aborts when called while this parser is updating.
pub fn ReactiveParser::replace_source(
  self : ReactiveParser,
  source : String,
) -> Unit {
  self.with_update_guard("ReactiveParser::replace_source", () => {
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
pub fn[Ast : Eq] ReactiveParser::derive_ast(
  self : ReactiveParser,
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
