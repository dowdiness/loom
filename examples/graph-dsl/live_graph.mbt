///|
priv struct GraphModel {
  doc : GraphDoc
  baseline : @projection.IdentityBaseline[String, String]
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
/// Judge one parsed candidate: reject parser or projection failures, otherwise
/// build the graph model, carrying node IDs over from the last accepted one.
fn analyze_graph(
  candidate : @loom_reactive.Candidate[GraphModel],
) -> @loom_reactive.Verdict[GraphModel, GraphRejection] {
  guard candidate.diagnostics.is_empty() else {
    Reject(Parser(candidate.diagnostics))
  }
  match project_graph_raw(candidate.source, candidate.syntax) {
    Err(messages) =>
      Reject(Projection(ReadOnlyArray::from_iter(messages.iter())))
    Ok(raw) =>
      Accept(
        build_graph_model(
          raw,
          previous=candidate.last_accepted.map(accepted => accepted.model),
          edits=candidate.edits,
        ),
      )
  }
}

///|
fn build_graph_model(
  raw : RawGraphProjection,
  previous~ : GraphModel?,
  edits~ : @loom_reactive.EditHistory,
) -> GraphModel {
  let leaves = raw.nodes.map(RawGraphNode::to_leaf)
  let pool = @projection.StringIdPool(
    format=make_node_id,
    baseline?=previous.map(model => model.baseline),
  )
  let allocate = (leaf : @projection.LeafSpan[String]) => pool.allocate(leaf)
  let baseline = match (previous, edits) {
    (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
    // Recorded edits: follow each binding's range through them.
    (Some(model), Recorded(edits)) =>
      try! model.baseline.follow_or_rescue(edits, to=leaves[:], allocate~)
    // History lost (replace_source, or more than 256 edits since the last
    // acceptance): old positions say nothing, so match by binding name alone.
    // A name that appears more than once on either side is ambiguous and gets
    // a fresh ID instead of inheriting a possibly deleted node's ID.
    (Some(model), Lost) =>
      model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
  }
  { doc: build_doc_from_baseline(raw, baseline), baseline, }
}

///|
pub struct LiveGraph {
  priv parser : @loom_reactive.Parser
  priv graph : @loom_reactive.LastGood[GraphModel, GraphRejection]
}

///|
pub fn LiveGraph::LiveGraph(
  initial_source : String,
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
) -> LiveGraph {
  let parser = @loom_reactive.Parser(initial_source, graph_language, source_id~)
  let graph = parser.keep_last_good(analyze_graph)
  { parser, graph, }
}

///|
/// Current source text held by the live parser.
pub fn LiveGraph::source(self : LiveGraph) -> String {
  self.parser.snapshot().source
}

///|
pub impl @diagnostic.SourceResolver for LiveGraph with fn resolve_source(
  self,
  source_id,
) {
  @diagnostic.SourceResolver::resolve_source(self.parser.snapshot(), source_id)
}

///|
/// Latest graph observation, retaining `last_good` across rejections.
pub fn LiveGraph::state(self : LiveGraph) -> GraphState {
  match self.graph.snapshot() {
    @loom_reactive.ModelState::Accepted(accepted) => Current(accepted.model.doc)
    @loom_reactive.ModelState::Rejected(reason~, last_accepted~, ..) =>
      Rejected(reason~, last_good=last_accepted.map(a => a.model.doc))
  }
}

///|
/// Evaluate `changes` against this live graph without committing or mutating
/// committed syntax, `state()`, or node identity baselines.
pub fn LiveGraph::preview_changes(
  self : LiveGraph,
  changes : @text_change.ChangeSet,
) -> GraphState raise @loom.SourceMismatch {
  let preview = self.parser.preview_changes(changes)
  match self.graph.evaluate(preview) {
    Accept(model) => Current(model.doc)
    Reject(reason) =>
      Rejected(
        reason~,
        last_good=self.graph.snapshot().last_accepted().map(a => a.model.doc),
      )
  }
}

///|
pub fn LiveGraph::apply_changes(
  self : LiveGraph,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
}

///|
pub fn LiveGraph::replace_source(self : LiveGraph, new_source : String) -> Unit {
  self.parser.replace_source(new_source)
}
