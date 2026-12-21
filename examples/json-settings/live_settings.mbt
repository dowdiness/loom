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
/// Judge one parsed snapshot: reject parser or projection failures, otherwise
/// build the settings model, carrying setting IDs over from the last accepted
/// one.
fn analyze_settings(
  candidate : @reactive.Candidate[SettingsModel],
) -> @reactive.Verdict[SettingsModel, SettingsRejection] {
  let snapshot = candidate.snapshot
  guard snapshot.diagnostics.is_empty() else {
    Reject(Parser(snapshot.diagnostics))
  }
  match project_settings(snapshot.syntax) {
    Err(messages) =>
      Reject(Projection(ReadOnlyArray::from_iter(messages.iter())))
    Ok(raws) =>
      Accept(
        build_settings_model(
          raws,
          previous=candidate.last_accepted.map(accepted => accepted.model),
          edits=candidate.edits,
        ),
      )
  }
}

///|
fn build_settings_model(
  raws : Array[RawSetting],
  previous~ : SettingsModel?,
  edits~ : @reactive.EditHistory,
) -> SettingsModel {
  let leaves = raws.map(RawSetting::to_leaf)
  let allocate = setting_id_allocator(
    reserving=previous.map(model => model.baseline),
  )
  let baseline = match (previous, edits) {
    (None, _) => @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
    // Recorded edits: follow each setting's key range through them.
    (Some(model), Recorded(edits)) =>
      model.baseline.follow_edits(edits, to=leaves[:], allocate~)
    // History lost (replace_source, or more than 256 edits since the last
    // acceptance): old positions say nothing, so match by setting key alone.
    // A key appearing more than once on either side is ambiguous and gets a
    // fresh ID instead of inheriting a possibly deleted setting's ID.
    (Some(model), Lost) =>
      model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
  }
  let settings = Array::makei(raws.length(), i => {
    Setting(id=baseline.leaves[i].id, key=raws[i].key, value=raws[i].value)
  })
  { doc: SettingsDoc(settings), baseline, }
}

///|
/// Allocates `setting#<n>` IDs from one namespace shared by all keys, skipping
/// IDs the previous baseline still uses, in a single forward scan.
fn setting_id_allocator(
  reserving~ : @projection.IdentityBaseline[String]?,
) -> (@projection.LeafSpan) -> String {
  let taken : Set[String] = Set([])
  if reserving is Some(baseline) {
    for leaf in baseline.leaves {
      taken.insert(leaf.id)
    }
  }
  let mut next : Int32 = 0
  _ => {
    while taken.contains(make_setting_id(next)) {
      next += 1
    }
    let id = make_setting_id(next)
    next += 1
    id
  }
}

///|
/// A parser-attached last-good settings projection.
pub struct LiveSettings {
  priv parser : @reactive.ReactiveParser
  priv settings : @reactive.LastGood[SettingsModel, SettingsRejection]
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
  let settings = parser.keep_last_good(analyze_settings)
  { parser, settings, }
}

///|
/// Latest settings observation, retaining `last_good` across rejections.
pub fn LiveSettings::state(self : LiveSettings) -> SettingsState {
  // `LastGood::state` returns settled state without reading the parser's
  // `@incr.Runtime`, so callers inside another reactive runtime can call this.
  match self.settings.state() {
    @reactive.ModelState::Accepted(accepted) => Current(accepted.model.doc)
    @reactive.ModelState::Rejected(reason~, last_accepted~, ..) =>
      Rejected(reason~, last_good=last_accepted.map(a => a.model.doc))
  }
}

///|
/// Apply a validated change set; the settings state is settled on return.
pub fn LiveSettings::apply_changes(
  self : LiveSettings,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
}

///|
/// Replace the source wholesale; the settings state is settled on return.
pub fn LiveSettings::replace_source(
  self : LiveSettings,
  new_source : String,
) -> Unit {
  self.parser.replace_source(new_source)
}

///|
fn make_setting_id(occurrence : Int32) -> String {
  "setting#" + occurrence.to_string()
}
