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
fn EditHistory::with_edit(
  self : EditHistory,
  edit : @text_change.ChangeSet,
) -> EditHistory {
  match self {
    Lost => Lost
    Recorded(prev) =>
      if edit.is_empty() {
        Recorded(prev)
      } else {
        Recorded([..prev, edit][:])
      }
  }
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
/// snapshot with a reason. It must not mutate `candidate.last_accepted`, and
/// must not edit, attach to or detach from the parser that is settling it.
pub type Analyzer[Model, Reason] = (Candidate[Model]) -> Verdict[Model, Reason]

///|
/// Keeps the last model that `analyze` accepted while the source passes
/// through states it rejects. The parser settles it on every edit, so
/// `state()` is always current.
struct LastGood[Model, Reason] {
  /// The parser this handle is attached to; `None` once detached.
  mut parser : ReactiveParser?
  token : Int32
  analyze : Analyzer[Model, Reason]
  mut state : ModelState[Model, Reason]
}

///|
/// A type-erased attached handle. `prepare` analyzes a new snapshot and returns
/// the step that publishes the result, so every handle is analyzed before any
/// of them changes its visible state.
priv struct HandleRegistration {
  token : Int32
  prepare : (ReactiveParser, @loom.ParseSnapshot) -> () -> Unit
}

///|
/// Keep the last model `analyze` accepts for this parser's source.
///
/// `analyze` runs immediately on the current snapshot and then once for every
/// `apply_changes` or `replace_source`, in attachment order, before the new
/// snapshot is published to reactive cells. Attaching the first handle starts
/// recording edit history; one bounded history is shared by all handles.
/// Aborts when called while this parser is updating.
pub fn[Model, Reason] ReactiveParser::keep_last_good(
  self : ReactiveParser,
  analyze : Analyzer[Model, Reason],
) -> LastGood[Model, Reason] {
  let initial = self.with_update_guard("ReactiveParser::keep_last_good", () => {
    let snapshot = self.parser.snapshot()
    if self.handles.is_empty() {
      self.edit_log.start_recording(after_revision=snapshot.revision)
    }
    judge(analyze, snapshot, last_accepted=None, edits=Recorded([]))
  })
  let token = self.next_handle_token
  self.next_handle_token += 1
  let handle = { parser: Some(self), token, analyze, state: initial, }
  self.handles.push({
    token,
    prepare: (parser, snapshot) => {
      let last_accepted = handle.state.last_accepted()
      let edits = match last_accepted {
        Some(accepted) =>
          parser.edits_between(from=accepted.snapshot, to=snapshot)
        None => Recorded([])
      }
      let next = judge(analyze, snapshot, last_accepted~, edits~)
      () => handle.state = next
    },
  })
  handle
}

///|
/// Run the analyzer on one candidate and turn its verdict into a state.
fn[Model, Reason] judge(
  analyze : Analyzer[Model, Reason],
  snapshot : @loom.ParseSnapshot,
  last_accepted~ : AcceptedModel[Model]?,
  edits~ : EditHistory,
) -> ModelState[Model, Reason] {
  match analyze({ snapshot, last_accepted, edits, }) {
    Accept(model) => Accepted({ model, snapshot, })
    Reject(reason) => Rejected(reason~, snapshot~, last_accepted~)
  }
}

///|
/// The outcome of analyzing the parser's latest snapshot (or, once detached,
/// the last snapshot analyzed before detaching).
pub fn[Model, Reason] LastGood::state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  self.state
}

///|
/// Evaluate `changes` against this handle's current baseline without mutating
/// committed parser state, `state()`, `last_accepted`, edit history, or
/// reactive observers.
///
/// Raises `@loom.SourceMismatch` when `changes` does not match the parser's
/// current source. Aborts if this handle has been detached or while the parser
/// is updating.
pub fn[Model, Reason] LastGood::preview_changes(
  self : LastGood[Model, Reason],
  changes : @text_change.ChangeSet,
) -> ModelState[Model, Reason] raise @loom.SourceMismatch {
  guard self.parser is Some(parser) else {
    abort("LastGood::preview_changes was called after LastGood::detach")
  }
  parser.with_update_guard("LastGood::preview_changes", () => {
    let committed = parser.parser.snapshot()
    let candidate_snapshot = parser.parser.preview_changes(changes)
    let last_accepted = self.state.last_accepted()
    let edits = match last_accepted {
      Some(accepted) =>
        parser
        .edits_between(from=accepted.snapshot, to=committed)
        .with_edit(changes)
      None => Recorded([])
    }
    judge(self.analyze, candidate_snapshot, last_accepted~, edits~)
  })
}

///|
/// Stop settling this handle and freeze its state. Detaching the last handle
/// stops edit-history recording. Detaching twice is harmless; detaching while
/// the parser is updating aborts.
pub fn[Model, Reason] LastGood::detach(self : LastGood[Model, Reason]) -> Unit {
  guard self.parser is Some(parser) else { return }
  parser.abort_if_updating("LastGood::detach")
  parser.handles = parser.handles.filter(handle => handle.token != self.token)
  if parser.handles.is_empty() {
    parser.edit_log.stop()
  }
  self.parser = None
}

///|
/// Settle every attached handle against `next`, then publish `next` to the
/// reactive cells. Analysis for all
/// handles completes before any handle's state changes, and all states are
/// current before reactive listeners run.
fn ReactiveParser::settle_and_publish(
  self : ReactiveParser,
  next : @loom.ParseSnapshot,
) -> Unit {
  let publish_steps = self.handles.map(handle => (handle.prepare)(self, next))
  for publish in publish_steps {
    publish()
  }
  self.rt.batch(() => self.snapshot_input.set(next))
}

///|
/// Run `body` while marking the parser as updating for `operation`, aborting on
/// re-entry and releasing the flag on every normal or raising exit path.
fn[T] ReactiveParser::with_update_guard(
  self : ReactiveParser,
  operation : String,
  body : () -> T raise?,
) -> T raise? {
  self.abort_if_updating(operation)
  self.updating = true
  defer {
    self.updating = false
  }
  body()
}

///|
fn ReactiveParser::abort_if_updating(
  self : ReactiveParser,
  operation : String,
) -> Unit {
  if self.updating {
    abort(
      "\{operation} was called while the parser is updating; lexers, grammars, analyzers and reactive listeners must not edit, attach to or detach from the parser they belong to",
    )
  }
}
