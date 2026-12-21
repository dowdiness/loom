// settings_attachment.mbt — parser-owned semantic coordination for settings.

///|
priv struct SettingsModel {
  doc : SettingsDoc
  baseline : @projection.IdentityBaseline[String]
}

///|
priv enum SettingsRejection {
  Parser(Array[String])
  Projection(Array[String])
}

///|
fn build_settings_model(
  previous : SettingsModel?,
  raws : Array[RawSetting],
  transition : @reactive.SourceTransition,
) -> SettingsModel {
  let leaves = raws.map(raw_setting_to_leaf)
  let reserved : Set[String] = Set([])
  if previous is Some(model) {
    for leaf in model.baseline.leaves {
      reserved.insert(leaf.id)
    }
  }
  // All keys share one opaque ID namespace (`setting#0`, `setting#1`, ...).
  // Scan it once per candidate rather than restarting at 0 for each key.
  let mut next : Int32 = 0
  let allocate = (_leaf : @projection.LeafSpan) => {
    let mut id = make_setting_id(next)
    while reserved.contains(id) {
      next += 1
      id = make_setting_id(next)
    }
    next += 1
    id
  }
  let next_baseline = match (previous, transition) {
    (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
    // Ordered edit history: project each setting's key range step by step.
    (Some(model), Steps(steps)) =>
      model.baseline.advance_steps(leaves[:], steps, allocate~)
    // History lost (replace_source or more than 256 unaccepted edits): old
    // positions are meaningless, so match by setting key alone. A key appearing
    // more than once on either side is ambiguous and gets a fresh ID instead
    // of inheriting a possibly deleted setting's ID.
    (Some(model), Unavailable) =>
      model.baseline.advance_by_unique_key(leaves[:], allocate~)
  }
  let settings = Array::makei(raws.length(), i => {
    Setting(id=next_baseline.leaves[i].id, key=raws[i].key, value=raws[i].value)
  })
  { doc: SettingsDoc(settings), baseline: next_baseline, }
}

///|
fn project_settings_candidate(
  previous : @reactive.Accepted[SettingsModel]?,
  snapshot : @loom.ParseSnapshot,
  transition : @reactive.SourceTransition,
) -> @reactive.AnalysisDecision[SettingsModel, SettingsRejection] {
  if !snapshot.diagnostics.is_empty() {
    return @reactive.AnalysisDecision::Reject(
      Parser(snapshot.diagnostics.format()),
    )
  }
  match project_settings(snapshot.syntax) {
    Err(messages) => @reactive.AnalysisDecision::Reject(Projection(messages))
    Ok(raws) => {
      let previous_model = match previous {
        Some(accepted) => Some(accepted.value)
        None => None
      }
      @reactive.AnalysisDecision::Accept(
        build_settings_model(previous_model, raws, transition),
      )
    }
  }
}

///|
/// Health of the latest semantic observation.
#derive(Eq)
pub enum SettingsState {
  Current
  ParserBlocked
  ProjectionBlocked
}

///|
pub impl Show for SettingsState with fn output(self, logger) {
  logger.write_string(
    match self {
      Current => "Current"
      ParserBlocked => "ParserBlocked"
      ProjectionBlocked => "ProjectionBlocked"
    },
  )
}

///|
/// A parser-attached last-good settings projection.
pub struct SettingsAttachment {
  priv parser : @reactive.ReactiveParser
  priv watch : @reactive.SemanticWatch[SettingsModel, SettingsRejection]
}

///|
/// Attach a semantic settings projection over `initial_source`.
pub fn SettingsAttachment::SettingsAttachment(
  source_id : @diagnostic.SourceId,
  initial_source : String,
) -> SettingsAttachment {
  let parser = @reactive.ReactiveParser(
    initial_source,
    @json.json_language,
    source_id~,
  )
  let watch = parser.watch_semantic(project_settings_candidate)
  let self = { parser, watch, }
  ignore(self.watch.evaluate())
  self
}

///|
fn SettingsAttachment::current_state(
  self : SettingsAttachment,
) -> @reactive.AnalysisState[SettingsModel, SettingsRejection] {
  self.watch.last_state().unwrap()
}

///|
/// Health of the latest semantic projection.
pub fn SettingsAttachment::state(self : SettingsAttachment) -> SettingsState {
  match self.current_state() {
    @reactive.AnalysisState::Current(_) => Current
    @reactive.AnalysisState::Rejected(reason=Parser(_), ..) => ParserBlocked
    @reactive.AnalysisState::Rejected(reason=Projection(_), ..) =>
      ProjectionBlocked
  }
}

///|
/// The current settings document. `Ok` only when the latest state is `Current`;
/// retained stale data remains available through `last_good()`.
pub fn SettingsAttachment::current_result(
  self : SettingsAttachment,
) -> Result[SettingsDoc, String] {
  match self.current_state() {
    @reactive.AnalysisState::Current(accepted) => Ok(accepted.value.doc)
    @reactive.AnalysisState::Rejected(reason=Parser(messages), ..) =>
      Err(messages.join("; "))
    @reactive.AnalysisState::Rejected(reason=Projection(messages), ..) =>
      Err(messages.join("; "))
  }
}

///|
/// The last successfully accepted settings document, retained across parser and
/// projection failures.
pub fn SettingsAttachment::last_good(self : SettingsAttachment) -> SettingsDoc? {
  match self.current_state() {
    @reactive.AnalysisState::Current(accepted) => Some(accepted.value.doc)
    @reactive.AnalysisState::Rejected(last_accepted~, ..) =>
      last_accepted.map(a => a.value.doc)
  }
}

///|
/// Apply a validated change set and eagerly settle its semantic state.
pub fn SettingsAttachment::apply_changes(
  self : SettingsAttachment,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
  ignore(self.watch.evaluate())
}

///|
/// Replace the source wholesale and eagerly settle its semantic state.
pub fn SettingsAttachment::replace_source(
  self : SettingsAttachment,
  new_source : String,
) -> Unit {
  self.parser.replace_source(new_source)
  ignore(self.watch.evaluate())
}

///|
fn make_setting_id(occurrence : Int32) -> String {
  "setting#" + occurrence.to_string()
}

///|
pub extend SettingsState with Eq::{equal, not_equal}

///|
pub extend SettingsState with Show::{output, to_string}
