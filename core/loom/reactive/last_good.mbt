///|
/// A model the analyzer accepted, paired with the snapshot it was built from.
#derive(Eq, @debug.Debug)
pub struct AcceptedModel[Model] {
  model : Model
  snapshot : @loom.ParseSnapshot
}

///|
/// The analyzer's judgement of one candidate parse.
#derive(Eq, @debug.Debug)
pub(all) enum Verdict[Model, Reason] {
  Accept(Model)
  Reject(Reason)
}

///|
/// The outcome of analyzing the parser's latest committed snapshot.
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
/// Everything an analyzer needs to judge one parsed source (committed or
/// previewed) without depending on parser revisions or reuse telemetry.
#derive(Eq, @debug.Debug)
pub struct Candidate[Model] {
  source_id : @diagnostic.SourceId
  source : String
  syntax : @seam.SyntaxNode
  diagnostics : @loom.DiagnosticSet
  /// The most recent accepted model, if any.
  last_accepted : AcceptedModel[Model]?
  /// The edits from `last_accepted`'s snapshot to this candidate.
  edits : EditHistory
}

///|
/// Resolve the source owned by this candidate.
pub impl[Model] @diagnostic.SourceResolver for Candidate[Model] with fn resolve_source(
  self,
  source_id,
) {
  guard source_id == self.source_id else { return None }
  Some(@diagnostic.SourceSnapshot(source_id.0, self.source))
}

///|
/// Judges a candidate parse: `Accept` a freshly built model or `Reject` the
/// candidate with a reason. Keep it pure with respect to external state: do not
/// mutate `candidate.last_accepted` or capture mutable counters/ID generators
/// outside `Model` (carry them inside `Model` so discarded
/// `LastGood::evaluate` previews cannot affect future commits), and do not
/// edit, attach to or detach from the parser that is settling it.
pub type Analyzer[Model, Reason] = (Candidate[Model]) -> Verdict[Model, Reason]

///|
/// Keeps the last model that `analyze` accepted while the source passes
/// through states it rejects. The parser settles it on every edit and publishes
/// its state to the parser's `@incr` runtime in the same batch as the snapshot.
struct LastGood[Model, Reason] {
  /// The parser this handle is attached to; `None` once detached.
  mut parser : ReactiveParser?
  token : Int32
  analyze : Analyzer[Model, Reason]
  /// Synchronously settled state; read by analyzers, `evaluate`, and
  /// non-reactive `snapshot()`.
  mut settled_state : ModelState[Model, Reason]
  /// Reactive cell updated on every edit inside `settle_and_publish`'s batch.
  published_state : @cells.Input[ModelState[Model, Reason]]
  /// Reactive cell updated only when the analyzer returns `Accept`.
  published_accepted : @cells.Input[AcceptedModel[Model]?]
}

///|
/// The two publication phases for one settled handle: updating its synchronous
/// `settled_state`, then publishing its reactive `@incr` cells inside the
/// parser's commit batch.
priv struct PendingSettlement {
  commit_settled : () -> Unit
  publish_reactive : () -> Unit
}

///|
/// A type-erased attached handle. `prepare` analyzes a new snapshot and returns
/// the settlement steps, so every handle is analyzed before any of them changes
/// its visible state.
priv struct HandleRegistration {
  token : Int32
  prepare : (ReactiveParser, @loom.ParseSnapshot) -> PendingSettlement
}

///|
/// Keep the last model `analyze` accepts for this parser's source.
///
/// `analyze` runs immediately on the current snapshot and then once for every
/// `apply_changes` or `replace_source`, in attachment order, before the new
/// states and snapshot are published to reactive cells in one batch. Attaching
/// the first handle starts recording edit history; one bounded history is
/// shared by all handles. Aborts when called while this parser is updating.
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
  let published_state = @incr.Input(
    self.rt,
    initial,
    label="loom_last_good_state",
  )
  let published_accepted = @incr.Input(
    self.rt,
    initial.last_accepted(),
    label="loom_last_good_accepted",
  )
  let handle = {
    parser: Some(self),
    token,
    analyze,
    settled_state: initial,
    published_state,
    published_accepted,
  }
  self.handles.push({
    token,
    prepare: (parser, snapshot) => {
      let last_accepted = handle.settled_state.last_accepted()
      let edits = match last_accepted {
        Some(accepted) =>
          parser.edits_between(from=accepted.snapshot, to=snapshot)
        None => Recorded([])
      }
      let next = judge(analyze, snapshot, last_accepted~, edits~)
      {
        commit_settled: () => handle.settled_state = next,
        publish_reactive: () => {
          handle.published_state.force_set(next)
          if next is Accepted(accepted) {
            handle.published_accepted.force_set(Some(accepted))
          }
        },
      }
    },
  })
  handle
}

///|
/// Run the analyzer on one committed snapshot and turn its verdict into a state.
fn[Model, Reason] judge(
  analyze : Analyzer[Model, Reason],
  snapshot : @loom.ParseSnapshot,
  last_accepted~ : AcceptedModel[Model]?,
  edits~ : EditHistory,
) -> ModelState[Model, Reason] {
  match
    analyze({
      source_id: snapshot.source_id,
      source: snapshot.source,
      syntax: snapshot.syntax,
      diagnostics: snapshot.diagnostics,
      last_accepted,
      edits,
    }) {
    Accept(model) => Accepted({ model, snapshot, })
    Reject(reason) => Rejected(reason~, snapshot~, last_accepted~)
  }
}

///|
/// The reactive outcome of analyzing the parser's latest committed snapshot
/// (or, once detached, the frozen last state before detaching).
///
/// Calling this inside an `@incr.Derived` on the parser's runtime registers a
/// dependency so the derived cell recomputes on every edit. Aborts if called
/// inside another `@incr.Runtime`'s compute; use `snapshot()` for non-reactive
/// or cross-runtime reads.
pub fn[Model, Reason] LastGood::state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  self.published_state.get()
}

///|
/// The most recent accepted model, tracked reactively (or, once detached, the
/// frozen last accepted model before detaching).
///
/// Unlike `state()`, this only invalidates downstream `@incr.Derived` cells
/// when the analyzer returns `Accept`, so repeated `Reject` edits do not cause
/// downstream recomputation even when `Model` does not implement `Eq`. Aborts
/// if called inside another `@incr.Runtime`'s compute; use `snapshot()` for
/// non-reactive or cross-runtime reads.
pub fn[Model, Reason] LastGood::last_accepted(
  self : LastGood[Model, Reason],
) -> AcceptedModel[Model]? {
  self.published_accepted.get()
}

///|
/// A non-reactive point-in-time read of the settled `ModelState` (or, once
/// detached, the frozen last state before detaching).
///
/// Does not record an `@incr` dependency and is safe to call from inside
/// another `@incr.Runtime`'s compute.
pub fn[Model, Reason] LastGood::snapshot(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  self.settled_state
}

///|
/// Evaluate a `Preview` against this handle's current baseline without
/// mutating committed parser state, `state()`, `last_accepted`, edit history,
/// or reactive observers.
///
/// Multiple `LastGood` handles attached to the same `ReactiveParser` can
/// evaluate the same `Preview` without re-parsing.
///
/// Aborts if this handle has been detached, if `preview` belongs to a
/// different parser, if the parser has advanced since `preview` was created,
/// or while the parser is updating.
pub fn[Model, Reason] LastGood::evaluate(
  self : LastGood[Model, Reason],
  preview : Preview,
) -> Verdict[Model, Reason] {
  guard self.parser is Some(parser) else {
    abort("LastGood::evaluate was called after LastGood::detach")
  }
  guard physical_equal(parser, preview.parser) else {
    abort(
      "LastGood::evaluate received a Preview from a different ReactiveParser",
    )
  }
  parser.with_update_guard("LastGood::evaluate", () => {
    let committed = parser.parser.snapshot()
    guard committed.revision == preview.parse.base_revision else {
      abort(
        "LastGood::evaluate received a stale Preview (base revision \{preview.parse.base_revision}, current revision \{committed.revision})",
      )
    }
    let last_accepted = self.settled_state.last_accepted()
    let edits = match last_accepted {
      Some(accepted) =>
        parser.edit_log.between_with_pending(
          from=accepted.snapshot.revision,
          to=committed.revision,
          preview.changes,
        )
      None => Recorded([])
    }
    (self.analyze)({
      source_id: preview.parse.source_id,
      source: preview.parse.source,
      syntax: preview.parse.syntax,
      diagnostics: preview.parse.diagnostics,
      last_accepted,
      edits,
    })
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
/// Settle every attached handle against `next`, then publish all updated
/// handles and `next` to the reactive cells in one batch. Analysis for all
/// handles completes before any handle's state changes, and all states are
/// current before reactive listeners run.
fn ReactiveParser::settle_and_publish(
  self : ReactiveParser,
  next : @loom.ParseSnapshot,
) -> Unit {
  let settlements = self.handles.map(handle => (handle.prepare)(self, next))
  for settlement in settlements {
    (settlement.commit_settled)()
  }
  self.rt.batch(() => {
    for settlement in settlements {
      (settlement.publish_reactive)()
    }
    self.snapshot_input.set(next)
  })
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
