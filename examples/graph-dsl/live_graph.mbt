///|
priv struct GraphModel {
  doc : GraphDoc
  baseline : @projection.IdentityBaseline[String]
}

///|
/// Why the latest source revision failed semantic projection.
#derive(Eq, @debug.Debug)
pub(all) enum GraphRejection {
  Parser(@loom.DiagnosticSet)
  Projection(ReadOnlyArray[String])
}

///|
/// Single source of truth for the latest graph observation.
#derive(Eq, @debug.Debug)
pub enum GraphState {
  Current(GraphDoc)
  Rejected(reason~ : GraphRejection, last_good~ : GraphDoc?)
}

///|
fn reconcile_graph(
  previous : GraphModel?,
  parsed : RawGraphProjection,
  edits : @reactive.EditHistory,
) -> GraphModel {
  let leaves = parsed.nodes.map(raw_node_to_leaf)
  let pool = match previous {
    Some(model) =>
      @projection.StringIdPool(format=make_node_id, baseline=model.baseline)
    None => @projection.StringIdPool(format=make_node_id)
  }
  let allocate = (leaf : @projection.LeafSpan) => pool.allocate(leaf)
  let next_baseline = match (previous, edits) {
    (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
    // Ordered edit history: project each binding's range step by step.
    (Some(model), Recorded(edits)) =>
      model.baseline.advance_steps(leaves[:], edits, allocate~)
    // History lost (replace_source or more than 256 unaccepted edits): old
    // positions are meaningless, so match by binding name alone. A name that
    // appears more than once on either side is ambiguous and gets a fresh ID
    // instead of inheriting a possibly deleted node's ID.
    (Some(model), Lost) =>
      model.baseline.advance_by_unique_key(leaves[:], allocate~)
  }
  {
    doc: build_doc_from_baseline(parsed, next_baseline),
    baseline: next_baseline,
  }
}

///|
fn evaluate_graph(
  candidate : @reactive.Candidate[GraphModel],
) -> @reactive.Verdict[GraphModel, GraphRejection] {
  let snapshot = candidate.snapshot
  guard snapshot.diagnostics.is_empty() else {
    return Reject(Parser(snapshot.diagnostics))
  }
  match project_graph_raw(snapshot.source, snapshot.syntax) {
    Err(messages) =>
      Reject(Projection(ReadOnlyArray::from_iter(messages.iter())))
    Ok(parsed) =>
      Accept(
        reconcile_graph(
          candidate.last_accepted.map(accepted => accepted.model),
          parsed,
          candidate.edits,
        ),
      )
  }
}

///|
pub struct LiveGraph {
  priv parser : @reactive.ReactiveParser
  priv watch : @reactive.LastGood[GraphModel, GraphRejection]
}

///|
pub fn LiveGraph::LiveGraph(
  initial_source : String,
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
) -> LiveGraph {
  let parser = @reactive.ReactiveParser(
    initial_source,
    graph_language,
    source_id~,
  )
  let watch = parser.keep_last_good(evaluate_graph)
  ignore(watch.evaluate())
  { parser, watch, }
}

///|
/// Latest graph observation, retaining `last_good` across rejections.
pub fn LiveGraph::state(self : LiveGraph) -> GraphState {
  // Read the cached state without touching the parser's `@incr.Runtime`,
  // so callers inside another reactive runtime do not trigger a cross-runtime read.
  match self.watch.last_state().unwrap() {
    @reactive.ModelState::Accepted(accepted) => Current(accepted.model.doc)
    @reactive.ModelState::Rejected(reason~, last_accepted~, ..) =>
      Rejected(reason~, last_good=last_accepted.map(a => a.model.doc))
  }
}

///|
pub fn LiveGraph::apply_changes(
  self : LiveGraph,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
  ignore(self.watch.evaluate())
}

///|
pub fn LiveGraph::replace_source(self : LiveGraph, new_source : String) -> Unit {
  self.parser.replace_source(new_source)
  ignore(self.watch.evaluate())
}
