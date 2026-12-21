///|
priv struct GraphModel {
  doc : GraphDoc
  baseline : @projection.IdentityBaseline[String]
}

///|
priv enum GraphRejection {
  Parser(Array[String])
  Projection(Array[String])
}

///|
fn build_graph_model(
  previous : GraphModel?,
  raw : RawGraphProjection,
  transition : @reactive.SourceTransition,
) -> GraphModel {
  let leaves = raw.nodes.map(raw_node_to_leaf)
  let pool = match previous {
    Some(model) =>
      @projection.StringIdPool(format=make_node_id, baseline=model.baseline)
    None => @projection.StringIdPool(format=make_node_id)
  }
  let allocate = (leaf : @projection.LeafSpan) => pool.allocate(leaf)
  let next_baseline = match (previous, transition) {
    (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
    // Ordered edit history: project each binding's range step by step.
    (Some(model), Steps(steps)) =>
      model.baseline.advance_steps(leaves[:], steps, allocate~)
    // History lost (replace_source or more than 256 unaccepted edits): old
    // positions are meaningless, so match by binding name alone. A name that
    // appears more than once on either side is ambiguous and gets a fresh ID
    // instead of inheriting a possibly deleted node's ID.
    (Some(model), Unavailable) =>
      model.baseline.advance_by_unique_key(leaves[:], allocate~)
  }
  { doc: build_doc_from_baseline(raw, next_baseline), baseline: next_baseline, }
}

///|
fn project_graph_candidate(
  previous : @reactive.Accepted[GraphModel]?,
  snapshot : @loom.ParseSnapshot,
  transition : @reactive.SourceTransition,
) -> @reactive.AnalysisDecision[GraphModel, GraphRejection] {
  if !snapshot.diagnostics.is_empty() {
    return @reactive.AnalysisDecision::Reject(
      Parser(snapshot.diagnostics.format()),
    )
  }
  match project_graph_raw(snapshot.source, snapshot.syntax) {
    Err(messages) => @reactive.AnalysisDecision::Reject(Projection(messages))
    Ok(raw) => {
      let previous_model = match previous {
        Some(accepted) => Some(accepted.value)
        None => None
      }
      @reactive.AnalysisDecision::Accept(
        build_graph_model(previous_model, raw, transition),
      )
    }
  }
}

///|
#derive(Eq, Debug)
pub enum GraphAttachmentState {
  Current
  ParserBlocked
  ProjectionBlocked
}

///|
pub impl Show for GraphAttachmentState with fn output(self, logger) {
  logger.write_string(
    match self {
      Current => "Current"
      ParserBlocked => "ParserBlocked"
      ProjectionBlocked => "ProjectionBlocked"
    },
  )
}

///|
priv struct GraphListener {
  id : Int32
  callback : () -> Unit
}

///|
pub struct GraphAttachment {
  priv parser : @reactive.ReactiveParser
  priv watch : @reactive.SemanticWatch[GraphModel, GraphRejection]
  priv mut listeners : Array[GraphListener]
  priv mut next_listener_id : Int32
}

///|
pub fn GraphAttachment::GraphAttachment(
  source_id : @diagnostic.SourceId,
  initial_source : String,
) -> GraphAttachment {
  let parser = @reactive.ReactiveParser(
    initial_source,
    graph_language,
    source_id~,
  )
  let watch = parser.watch_semantic(project_graph_candidate)
  ignore(watch.evaluate())
  { parser, watch, listeners: [], next_listener_id: 0, }
}

///|
fn GraphAttachment::current_observation(
  self : GraphAttachment,
) -> @reactive.AnalysisState[GraphModel, GraphRejection] {
  match self.watch.last_state() {
    Some(state) => state
    None => self.watch.evaluate()
  }
}

///|
pub fn GraphAttachment::state(self : GraphAttachment) -> GraphAttachmentState {
  match self.current_observation() {
    @reactive.AnalysisState::Current(_) => Current
    @reactive.AnalysisState::Rejected(reason~, ..) =>
      match reason {
        Parser(_) => ParserBlocked
        Projection(_) => ProjectionBlocked
      }
  }
}

///|
pub fn GraphAttachment::current_result(
  self : GraphAttachment,
) -> Result[GraphDoc, String] {
  match self.current_observation() {
    @reactive.AnalysisState::Current(accepted) => Ok(accepted.value.doc)
    @reactive.AnalysisState::Rejected(reason~, ..) =>
      match reason {
        Parser(messages) | Projection(messages) => Err(messages.join("; "))
      }
  }
}

///|
pub fn GraphAttachment::diagnostics(self : GraphAttachment) -> Array[String] {
  match self.current_observation() {
    @reactive.AnalysisState::Current(_) => []
    @reactive.AnalysisState::Rejected(reason~, ..) =>
      match reason {
        Parser(messages) | Projection(messages) => messages.copy()
      }
  }
}

///|
pub fn GraphAttachment::last_good(self : GraphAttachment) -> GraphDoc? {
  match self.current_observation() {
    @reactive.AnalysisState::Current(accepted) => Some(accepted.value.doc)
    @reactive.AnalysisState::Rejected(last_accepted~, ..) =>
      match last_accepted {
        Some(accepted) => Some(accepted.value.doc)
        None => None
      }
  }
}

///|
pub fn GraphAttachment::apply_changes(
  self : GraphAttachment,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
  ignore(self.watch.evaluate())
  self.notify_listeners()
}

///|
pub fn GraphAttachment::replace_source(
  self : GraphAttachment,
  new_source : String,
) -> Unit {
  self.parser.replace_source(new_source)
  ignore(self.watch.evaluate())
  self.notify_listeners()
}

///|
/// Subscribe to settle notifications. `listener` is invoked — with no payload —
/// at the end of every `apply_changes` / `replace_source`, regardless of the
/// projection outcome.
pub fn GraphAttachment::subscribe(
  self : GraphAttachment,
  listener : () -> Unit,
) -> GraphAttachmentSubscription {
  let id = self.next_listener_id
  self.next_listener_id = id + 1
  self.listeners.push({ id, callback: listener, })
  { attachment: self, id, }
}

///|
fn GraphAttachment::notify_listeners(self : GraphAttachment) -> Unit {
  for listener in self.listeners.copy() {
    (listener.callback)()
  }
}

///|
pub struct GraphAttachmentSubscription {
  priv attachment : GraphAttachment
  priv id : Int32
}

///|
pub fn GraphAttachmentSubscription::unsubscribe(
  self : GraphAttachmentSubscription,
) -> Unit {
  self.attachment.listeners = self.attachment.listeners.filter(listener => {
    listener.id != self.id
  })
}

///|
pub fn GraphAttachment::dispose(self : GraphAttachment) -> Unit {
  self.listeners = []
}

///|
pub extend GraphAttachmentState with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend GraphAttachmentState with Eq::{equal, not_equal}

///|
pub extend GraphAttachmentState with Show::{output, to_string}
