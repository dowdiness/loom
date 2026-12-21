///|
/// Last accepted semantic model paired with its parse snapshot.
#derive(Eq, @debug.Debug)
pub struct Accepted[M] {
  value : M
  snapshot : @loom.ParseSnapshot
}

///|
/// Outcome returned by a semantic evaluator callback.
#derive(Eq, @debug.Debug)
pub(all) enum AnalysisDecision[M, R] {
  Accept(M)
  Reject(R)
}

///|
/// Sum-type state of a `SemanticWatch` evaluation making invalid states unrepresentable.
#derive(Eq, @debug.Debug)
pub enum AnalysisState[M, R] {
  Current(Accepted[M])
  Rejected(
    revision~ : Int32,
    source~ : String,
    reason~ : R,
    last_accepted~ : Accepted[M]?,
  )
}

///|
fn[M, R] AnalysisState::revision(self : AnalysisState[M, R]) -> Int32 {
  match self {
    Current(acc) => acc.snapshot.revision
    Rejected(revision~, ..) => revision
  }
}

///|
let max_transition_history : Int32 = 256

///|
fn diff_to_change_set(
  old_text : String,
  new_text : String,
) -> @text_change.ChangeSet {
  let old_len = old_text.length()
  let new_len = new_text.length()
  let min_len = old_len.min(new_len)
  let mut prefix = 0
  while prefix < min_len &&
        old_text.code_unit_at(prefix) == new_text.code_unit_at(prefix) {
    prefix += 1
  }
  if prefix == old_len && old_len == new_len {
    return try! @text_change.ChangeSet::empty(old_len)
  }
  if prefix > 0 && old_text.code_unit_at(prefix - 1).is_leading_surrogate() {
    prefix -= 1
  }
  let rem_min = (old_len - prefix).min(new_len - prefix)
  let mut suffix = 0
  while suffix < rem_min &&
        old_text.code_unit_at(old_len - 1 - suffix) ==
        new_text.code_unit_at(new_len - 1 - suffix) {
    suffix += 1
  }
  if suffix > 0 &&
    old_text.code_unit_at(old_len - suffix).is_trailing_surrogate() {
    suffix -= 1
  }
  let end = old_len - suffix
  let text = new_text[prefix:new_len - suffix].to_owned()
  try! @text_change.ChangeSet::replace(
    old_length=old_len,
    start=prefix,
    end~,
    text~,
  )
}

///|
/// Return the ordered sequence of recorded `ChangeSet` transitions from
/// `baseline` to `current`, or `None` if transition history is unavailable
/// (across `replace_source`, after exceeding `max_transition_history`, before
/// any `SemanticWatch` was attached, or when either snapshot belongs to another
/// document).
///
/// Contract: `baseline` and `current` must both have been produced by this
/// `ReactiveParser`. Snapshots whose `source_id` differs from `source_id()` are
/// rejected with `None`, but snapshots from a different parser that shares the
/// same `SourceId` cannot be distinguished and yield meaningless steps.
pub fn ReactiveParser::history_since(
  self : ReactiveParser,
  baseline : @loom.ParseSnapshot,
  current : @loom.ParseSnapshot,
) -> Array[@text_change.ChangeSet]? {
  let source_id = self.source_id()
  guard baseline.source_id == source_id && current.source_id == source_id else {
    return None
  }
  if baseline.revision == current.revision {
    return Some([])
  }
  let start_idx = baseline.revision - self.history_base_revision
  let end_idx = current.revision - self.history_base_revision
  if start_idx >= 0 && end_idx > start_idx && end_idx <= self.history.length() {
    return Some(
      Array::makei(end_idx - start_idx, i => self.history[start_idx + i]),
    )
  }
  None
}

///|
fn ReactiveParser::changes_since(
  self : ReactiveParser,
  baseline : @loom.ParseSnapshot,
  current : @loom.ParseSnapshot,
) -> @text_change.ChangeSet {
  match self.history_since(baseline, current) {
    Some([]) => try! @text_change.ChangeSet::empty(current.source.length())
    Some([first, .. rest]) =>
      for step in rest; composed = first {
        continue try! composed.compose(step)
      } nobreak {
        composed
      }
    None => diff_to_change_set(baseline.source, current.source)
  }
}

///|
/// Reactive wrapper owning a `@loom.Parser` exclusively and publishing `@incr` cells.
struct ReactiveParser {
  parser : @loom.Parser
  rt : @cells.Runtime
  snapshot_input : @cells.Input[@loom.ParseSnapshot]
  snapshot_view : @cells.Derived[@loom.ParseSnapshot]
  source_view : @cells.Derived[String]
  syntax_view : @cells.Derived[@seam.SyntaxNode]
  diagnostics_view : @cells.Derived[@loom.DiagnosticSet]
  mut history_base_revision : Int32
  history : @deque.Deque[@text_change.ChangeSet]
  mut has_watchers : Bool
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
    history_base_revision: initial.revision,
    history: @deque.Deque([]),
    has_watchers: false,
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
  self.syntax_view
}

///|
pub fn ReactiveParser::diagnostics(
  self : ReactiveParser,
) -> @cells.Derived[@loom.DiagnosticSet] {
  self.diagnostics_view
}

///|
pub fn ReactiveParser::apply_changes(
  self : ReactiveParser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  let prev_rev = self.parser.snapshot().revision
  let next = self.parser.apply_changes(changes)
  if self.has_watchers {
    if self.history.is_empty() {
      self.history_base_revision = prev_rev
    } else if self.history.length() >= max_transition_history {
      ignore(self.history.pop_front())
      self.history_base_revision += 1
    }
    self.history.push_back(changes)
  }
  self.rt.batch(() => self.snapshot_input.set(next))
}

///|
pub fn ReactiveParser::replace_source(
  self : ReactiveParser,
  source : String,
) -> Unit {
  let next = self.parser.replace_source(source)
  self.history.clear()
  self.history_base_revision = next.revision
  self.rt.batch(() => self.snapshot_input.set(next))
}

///|
/// Derive a memoized reactive AST cell from this parser's syntax tree.
///
/// Ownership contract: `Derived[Ast]` caches and publishes `Ast` values by
/// reference and uses `Eq` for reactive backdating. `Ast` must be externally
/// immutable, with `ReadOnlyArray[T]` for any exposed sequence payload or
/// accessor. For mutable or non-`Eq` semantic state, use `syntax_tree()` or
/// `watch_semantic` instead.
pub fn[Ast : Eq] ReactiveParser::derive_ast(
  self : ReactiveParser,
  algebra : (@seam.CstNode, (@seam.CstNode) -> Ast) -> Ast,
) -> @cells.Derived[Ast] {
  let syntax_view = self.syntax_view
  let fold = @loom.CstFold(algebra)
  @incr.Derived(
    self.rt,
    () => fold.fold(syntax_view.read_or_abort().cst_node()),
    label="loom_derived_ast",
  )
}

///|
/// Last-good semantic watcher attached to a `ReactiveParser`.
struct SemanticWatch[M, R] {
  owner : ReactiveParser
  evaluate_fn : (Accepted[M]?, @loom.ParseSnapshot, @text_change.ChangeSet) -> AnalysisDecision[
    M,
    R,
  ]
  mut accepted : Accepted[M]?
  mut last_observed : AnalysisState[M, R]?
}

///|
pub fn[M, R] ReactiveParser::watch_semantic(
  self : ReactiveParser,
  evaluate : (Accepted[M]?, @loom.ParseSnapshot, @text_change.ChangeSet) -> AnalysisDecision[
    M,
    R,
  ],
) -> SemanticWatch[M, R] {
  if !self.has_watchers {
    self.has_watchers = true
    self.history.clear()
    self.history_base_revision = self.parser.snapshot().revision
  }
  { owner: self, evaluate_fn: evaluate, accepted: None, last_observed: None, }
}

///|
pub fn[M, R] SemanticWatch::evaluate(
  self : SemanticWatch[M, R],
) -> AnalysisState[M, R] {
  let snap = self.owner.snapshot_view.read_or_abort()
  if self.last_observed is Some(prev_state) &&
    prev_state.revision() == snap.revision {
    return prev_state
  }
  let baseline = self.accepted.map_or(snap, acc => acc.snapshot)
  let changes = self.owner.changes_since(baseline, snap)
  let state : AnalysisState[M, R] = match
    (self.evaluate_fn)(self.accepted, snap, changes) {
    Accept(model) => {
      let acc : Accepted[M] = { value: model, snapshot: snap, }
      self.accepted = Some(acc)
      Current(acc)
    }
    Reject(reason) =>
      Rejected(
        revision=snap.revision,
        source=snap.source,
        reason~,
        last_accepted=self.accepted,
      )
  }
  self.last_observed = Some(state)
  state
}

///|
pub fn[M, R] SemanticWatch::last_state(
  self : SemanticWatch[M, R],
) -> AnalysisState[M, R]? {
  self.last_observed
}
