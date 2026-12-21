///|
/// A model the analyzer accepted, paired with the snapshot it was built from.
#derive(Eq, @debug.Debug)
pub struct AcceptedModel[Model] {
  model : Model
  snapshot : @loom.ParseSnapshot
}

///|
/// The analyzer's judgement of one candidate snapshot.
#derive(Eq, @debug.Debug)
pub(all) enum Verdict[Model, Reason] {
  Accept(Model)
  Reject(Reason)
}

///|
/// The outcome of analyzing the parser's latest snapshot.
///
/// - `Accepted(accepted)`: the latest snapshot produced `accepted`.
/// - `Rejected(reason~, snapshot~, last_accepted~)`: the analyzer rejected
///   `snapshot` for `reason`; `last_accepted` is the most recent model that is
///   still good, if any was ever accepted.
#derive(Eq, @debug.Debug)
pub enum ModelState[Model, Reason] {
  Accepted(AcceptedModel[Model])
  Rejected(
    reason~ : Reason,
    snapshot~ : @loom.ParseSnapshot,
    last_accepted~ : AcceptedModel[Model]?,
  )
}

///|
/// The most recent good model: the current one when accepted, otherwise the
/// one retained across the rejection.
pub fn[Model, Reason] ModelState::last_accepted(
  self : ModelState[Model, Reason],
) -> AcceptedModel[Model]? {
  match self {
    Accepted(accepted) => Some(accepted)
    Rejected(last_accepted~, ..) => last_accepted
  }
}

///|
/// How the source got from the last accepted snapshot to the candidate.
///
/// - `Recorded(edits)`: every `ChangeSet` applied since the last accepted
///   snapshot, in order, including those of rejected candidates (empty on the
///   first analysis). Each edit is relative to the source the previous one
///   produced. Project positions through them one by one rather than through
///   their `compose()`, which can merge a deleted element's range with a
///   survivor's.
/// - `Lost`: no recorded edits relate the two sources, after `replace_source`
///   or once the edits since the last acceptance exceed `MAX_RECORDED_EDITS`
///   (256, counting the current one). Positions in the last accepted snapshot
///   then say nothing about the candidate's source.
#derive(Eq, @debug.Debug)
pub(all) enum EditHistory {
  Recorded(ArrayView[@text_change.ChangeSet])
  Lost
}

///|
/// Everything an analyzer needs to judge one snapshot.
#derive(Eq, @debug.Debug)
pub struct Candidate[Model] {
  /// The snapshot to judge.
  snapshot : @loom.ParseSnapshot
  /// The most recent accepted model, if any.
  last_accepted : AcceptedModel[Model]?
  /// The edits from `last_accepted`'s snapshot to `snapshot`.
  edits : EditHistory
}

///|
/// Judges a candidate snapshot: `Accept` a freshly built model or `Reject` the
/// snapshot with a reason. It must not mutate `candidate.last_accepted`.
pub type Analyzer[Model, Reason] = (Candidate[Model]) -> Verdict[Model, Reason]

///|
/// Keeps the last model that `analyze` accepted while the source passes
/// through states it rejects.
struct LastGood[Model, Reason] {
  parser : ReactiveParser
  analyze : Analyzer[Model, Reason]
  mut last_accepted : AcceptedModel[Model]?
  mut cached_state : ModelState[Model, Reason]?
}

///|
/// Keep the last model `analyze` accepts for this parser's source.
///
/// Attaching the first `LastGood` starts recording edit history in this
/// parser; one bounded history buffer is shared by all of them.
pub fn[Model, Reason] ReactiveParser::keep_last_good(
  self : ReactiveParser,
  analyze : Analyzer[Model, Reason],
) -> LastGood[Model, Reason] {
  self.edit_log.start_recording(after_revision=self.parser.snapshot().revision)
  { parser: self, analyze, last_accepted: None, cached_state: None, }
}

///|
pub fn[Model, Reason] LastGood::evaluate(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  let snapshot = self.parser.snapshot_view.read_or_abort()
  if self.cached_state is Some(state) &&
    analyzed_revision(state) == snapshot.revision {
    return state
  }
  let edits = match self.last_accepted {
    Some(accepted) =>
      self.parser.edits_between(from=accepted.snapshot, to=snapshot)
    None => Recorded([])
  }
  let candidate = { snapshot, last_accepted: self.last_accepted, edits, }
  let state : ModelState[Model, Reason] = match (self.analyze)(candidate) {
    Accept(model) => {
      let accepted = { model, snapshot, }
      self.last_accepted = Some(accepted)
      Accepted(accepted)
    }
    Reject(reason) =>
      Rejected(reason~, snapshot~, last_accepted=self.last_accepted)
  }
  self.cached_state = Some(state)
  state
}

///|
fn[Model, Reason] analyzed_revision(state : ModelState[Model, Reason]) -> Int32 {
  match state {
    Accepted(accepted) => accepted.snapshot.revision
    Rejected(snapshot~, ..) => snapshot.revision
  }
}

///|
pub fn[Model, Reason] LastGood::last_state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason]? {
  self.cached_state
}
