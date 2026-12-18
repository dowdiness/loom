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
fn[M, R] AnalysisState::source(self : AnalysisState[M, R]) -> String {
  match self {
    Current(acc) => acc.snapshot.source
    Rejected(source~, ..) => source
  }
}

///|
priv enum LastTransition {
  FullReplace
  Step(from~ : String, changes~ : @text_change.ChangeSet)
}

///|
fn compute_transition_changes(
  baseline_source : String,
  source : String,
  last_transition : LastTransition,
) -> @text_change.ChangeSet {
  if baseline_source == source {
    return @text_change.ChangeSet::empty(source.length()) catch {
      _ => abort("unreachable: empty ChangeSet")
    }
  }
  match last_transition {
    Step(from~, changes~) => if from == baseline_source { return changes }
    FullReplace => ()
  }
  let range_change = match
    @text_change.compute_text_change(baseline_source, source) {
    ReplaceRange(..) as ch => ch
    ReplaceAll(inserted) =>
      @text_change.ReplaceRange(
        start=0,
        delete_len=baseline_source.length(),
        inserted~,
      )
  }
  @text_change.ChangeSet(source_length=baseline_source.length(), changes=[
    range_change,
  ]) catch {
    _ => abort("unreachable: validated diff ChangeSet")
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
  mut last_transition : LastTransition
}

///|
pub fn[T : @loom.TokenKinds, K : @loom.SyntaxKinds] ReactiveParser::ReactiveParser(
  source : String,
  language : @loom.Language[T, K],
  source_id~ : @diagnostic.SourceId = @diagnostic.SourceId("<input>"),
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
    last_transition: FullReplace,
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
  let prev_source = self.parser.snapshot().source
  let next = self.parser.apply_changes(changes)
  self.last_transition = Step(from=prev_source, changes~)
  self.rt.batch(() => self.snapshot_input.set(next))
}

///|
pub fn ReactiveParser::replace_source(
  self : ReactiveParser,
  source : String,
) -> Unit {
  let next = self.parser.replace_source(source)
  self.last_transition = FullReplace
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
  { owner: self, evaluate_fn: evaluate, accepted: None, last_observed: None, }
}

///|
pub fn[M, R] SemanticWatch::evaluate(
  self : SemanticWatch[M, R],
) -> AnalysisState[M, R] {
  let snap = self.owner.snapshot_view.read_or_abort()
  match self.last_observed {
    Some(prev_state) =>
      if prev_state.revision() == snap.revision &&
        prev_state.source() == snap.source {
        return prev_state
      }
    None => ()
  }
  let baseline_source = match self.accepted {
    Some(acc) => acc.snapshot.source
    None => snap.source
  }
  let changes = compute_transition_changes(
    baseline_source,
    snap.source,
    self.owner.last_transition,
  )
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
