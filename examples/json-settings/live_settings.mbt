// live_settings.mbt — parser-owned semantic coordination for settings.

///|
priv struct SettingsModel {
  doc : SettingsDoc
  baseline : @projection.IdentityBaseline[String]
}

///|
/// Why the latest source revision failed semantic projection.
#derive(Eq, @debug.Debug)
pub(all) enum SettingsRejection {
  Parser(@loom.DiagnosticSet)
  Projection(ReadOnlyArray[String])
}

///|
/// Single source of truth for the latest settings observation.
#derive(Eq, @debug.Debug)
pub enum SettingsState {
  Current(SettingsDoc)
  Rejected(reason~ : SettingsRejection, last_good~ : SettingsDoc?)
}

///|
fn reconcile_settings(
  previous : SettingsModel?,
  parsed : Array[RawSetting],
  transition : @reactive.SourceTransition,
) -> SettingsModel {
  let leaves = parsed.map(raw_setting_to_leaf)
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
  let settings = Array::makei(parsed.length(), i => {
    Setting(
      id=next_baseline.leaves[i].id,
      key=parsed[i].key,
      value=parsed[i].value,
    )
  })
  { doc: SettingsDoc(settings), baseline: next_baseline, }
}

///|
fn evaluate_settings(
  previous : @reactive.Accepted[SettingsModel]?,
  snapshot : @loom.ParseSnapshot,
  transition : @reactive.SourceTransition,
) -> @reactive.AnalysisDecision[SettingsModel, SettingsRejection] {
  guard snapshot.diagnostics.is_empty() else {
    return @reactive.AnalysisDecision::Reject(Parser(snapshot.diagnostics))
  }
  match project_settings(snapshot.syntax) {
    Err(messages) =>
      @reactive.AnalysisDecision::Reject(
        Projection(ReadOnlyArray::from_iter(messages.iter())),
      )
    Ok(parsed) =>
      @reactive.AnalysisDecision::Accept(
        reconcile_settings(previous.map(p => p.value), parsed, transition),
      )
  }
}

///|
/// A parser-attached last-good settings projection.
pub struct LiveSettings {
  priv parser : @reactive.ReactiveParser
  priv watch : @reactive.SemanticWatch[SettingsModel, SettingsRejection]
}

///|
/// Attach a semantic settings projection over `initial_source`.
pub fn LiveSettings::LiveSettings(
  initial_source : String,
  source_id~ : @diagnostic.SourceId = @loom.default_source_id,
) -> LiveSettings {
  let parser = @reactive.ReactiveParser(
    initial_source,
    @json.json_language,
    source_id~,
  )
  let watch = parser.watch_semantic(evaluate_settings)
  ignore(watch.evaluate())
  { parser, watch, }
}

///|
/// Latest settings observation, retaining `last_good` across rejections.
pub fn LiveSettings::state(self : LiveSettings) -> SettingsState {
  // Read the cached state without touching the parser's `@incr.Runtime`,
  // so callers inside another reactive runtime do not trigger a cross-runtime read.
  match self.watch.last_state().unwrap() {
    @reactive.AnalysisState::Current(accepted) => Current(accepted.value.doc)
    @reactive.AnalysisState::Rejected(reason~, last_accepted~, ..) =>
      Rejected(reason~, last_good=last_accepted.map(a => a.value.doc))
  }
}

///|
/// Apply a validated change set and eagerly settle its semantic state.
pub fn LiveSettings::apply_changes(
  self : LiveSettings,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
  ignore(self.watch.evaluate())
}

///|
/// Replace the source wholesale and eagerly settle its semantic state.
pub fn LiveSettings::replace_source(
  self : LiveSettings,
  new_source : String,
) -> Unit {
  self.parser.replace_source(new_source)
  ignore(self.watch.evaluate())
}

///|
fn make_setting_id(occurrence : Int32) -> String {
  "setting#" + occurrence.to_string()
}
