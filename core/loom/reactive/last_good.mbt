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
/// A value tagged with a monotonic version counter so `@incr.Derived` can
/// cache and backdate arbitrary `Model` / `Reason` values in O(1) without
/// requiring `T : Eq`.
priv struct Versioned[T] {
  version : Int32
  value : T
}

///|
impl[T] Eq for Versioned[T] with fn equal(self, other) {
  self.version == other.version
}

///|
/// Keeps the last model that `analyze` accepted while the source passes
/// through states it rejects. The parser settles it on every edit and exposes
/// its batch-committed state to the parser's `@incr` runtime via lazy,
/// GC-eligible `Derived[Versioned[...]]` cells, so detached handles with no
/// live subscribers are reclaimed by `Runtime::gc()`.
struct LastGood[Model, Reason] {
  /// The parser this handle is attached to (or still waiting on for an
  /// uncommitted outer batch to commit after `detach()`); `None` once detached
  /// and settled through the latest committed snapshot.
  mut parser : ReactiveParser?
  /// True once `detach()` has been called.
  mut detached : Bool
  token : Int32
  analyze : Analyzer[Model, Reason]
  /// Synchronously settled state; updated on every edit before reactive
  /// publication and frozen on `detach()`.
  mut settled_state : ModelState[Model, Reason]
  /// Parser revision of `settled_state`'s snapshot.
  mut settled_snapshot_revision : Int32
  /// Monotonic counter bumped on every settled edit.
  mut settled_state_version : Int32
  /// Monotonic counter bumped only on `Accept`.
  mut settled_accepted_version : Int32
  /// Last batch-committed reactive state; stays at the pre-batch revision
  /// until `parser.snapshot_input` commits `settled_snapshot_revision`.
  mut published_state : Versioned[ModelState[Model, Reason]]
  /// Last batch-committed reactive accepted model.
  mut published_accepted : Versioned[AcceptedModel[Model]?]
  /// Lazy GC-eligible `@incr.Derived` cell publishing `published_state`.
  /// Recreated if collected by `Runtime::gc()`.
  mut state_cell : @cells.Derived[Versioned[ModelState[Model, Reason]]]?
  /// Lazy GC-eligible `@incr.Derived` cell publishing `published_accepted`.
  /// Recreated if collected by `Runtime::gc()`.
  mut accepted_cell : @cells.Derived[Versioned[AcceptedModel[Model]?]]?
}

///|
/// A type-erased attached handle. `prepare` analyzes a new snapshot and returns
/// the step that commits the settled state, so every handle is analyzed before
/// any of them changes its visible state.
priv struct HandleRegistration {
  token : Int32
  prepare : (ReactiveParser, @loom.ParseSnapshot) -> () -> Unit
}

///|
/// Keep the last model `analyze` accepts for this parser's source.
///
/// `analyze` runs immediately on the current snapshot and then once for every
/// `apply_changes` or `replace_source`, in attachment order, before the new
/// snapshot is published to reactive cells in one batch. Attaching the first
/// handle starts recording edit history; one bounded history is shared by all
/// handles. Aborts when called while this parser is updating.
pub fn[Model, Reason] ReactiveParser::keep_last_good(
  self : ReactiveParser,
  analyze : Analyzer[Model, Reason],
) -> LastGood[Model, Reason] {
  let (initial, initial_revision) = self.with_update_guard(
    "ReactiveParser::keep_last_good",
    () => {
      let snapshot = self.parser.snapshot()
      if self.handles.is_empty() {
        self.edit_log.start_recording(after_revision=snapshot.revision)
      }
      (
        judge(analyze, snapshot, last_accepted=None, edits=Recorded([])),
        snapshot.revision,
      )
    },
  )
  let token = self.next_handle_token
  self.next_handle_token += 1
  let handle = {
    parser: Some(self),
    detached: false,
    token,
    analyze,
    settled_state: initial,
    settled_snapshot_revision: initial_revision,
    settled_state_version: 0,
    settled_accepted_version: 0,
    published_state: { version: 0, value: initial, },
    published_accepted: { version: 0, value: initial.last_accepted(), },
    state_cell: None,
    accepted_cell: None,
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
      () => {
        // Capture any previously committed edit before overwriting
        // `settled_state`, so an unread edit outside a batch is not lost
        // if the next edit happens inside an outer `Runtime::batch`.
        handle.sync_published(parser.snapshot_input.peek().revision)
        handle.settled_state = next
        handle.settled_snapshot_revision = snapshot.revision
        handle.settled_state_version += 1
        if next is Accepted(_) {
          handle.settled_accepted_version += 1
        }
      }
    },
  })
  handle
}

///|
/// Promote `settled_state` to `published_state` / `published_accepted` once
/// `parser.snapshot_input` has committed the settled snapshot revision.
/// Inside an uncommitted outer `Runtime::batch`, `committed_snapshot_revision`
/// stays at the pre-batch revision, so both cached and freshly created
/// `Derived` cells observe the same pre-batch state as `parser.snapshot()`.
fn[Model, Reason] LastGood::sync_published(
  self : LastGood[Model, Reason],
  committed_snapshot_revision : Int32,
) -> Unit {
  if committed_snapshot_revision >= self.settled_snapshot_revision {
    if self.published_state.version != self.settled_state_version {
      self.published_state = {
        version: self.settled_state_version,
        value: self.settled_state,
      }
      if self.published_accepted.version != self.settled_accepted_version {
        self.published_accepted = {
          version: self.settled_accepted_version,
          value: self.settled_state.last_accepted(),
        }
      }
    }
    if self.detached {
      self.parser = None
      self.state_cell = None
      self.accepted_cell = None
    }
  }
}

///|
fn[Model, Reason] LastGood::ensure_state_cell(
  self : LastGood[Model, Reason],
  parser : ReactiveParser,
) -> @cells.Derived[Versioned[ModelState[Model, Reason]]] {
  match self.state_cell {
    Some(cell) if !cell.is_disposed() => cell
    _ => {
      let snapshot_input = parser.snapshot_input
      let cell = @incr.Derived(
        parser.rt,
        () => {
          let committed = snapshot_input.get()
          self.sync_published(committed.revision)
          self.published_state
        },
        label="loom_last_good_state",
      )
      self.state_cell = Some(cell)
      cell
    }
  }
}

///|
fn[Model, Reason] LastGood::ensure_accepted_cell(
  self : LastGood[Model, Reason],
  parser : ReactiveParser,
) -> @cells.Derived[Versioned[AcceptedModel[Model]?]] {
  match self.accepted_cell {
    Some(cell) if !cell.is_disposed() => cell
    _ => {
      let snapshot_input = parser.snapshot_input
      let cell = @incr.Derived(
        parser.rt,
        () => {
          let committed = snapshot_input.get()
          self.sync_published(committed.revision)
          self.published_accepted
        },
        label="loom_last_good_accepted",
      )
      self.accepted_cell = Some(cell)
      cell
    }
  }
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
/// dependency so the derived cell recomputes on every edit, and stays atomic
/// with `parser.snapshot()` inside a caller-owned outer `Runtime::batch`.
/// Aborts if called inside another `@incr.Runtime`'s compute while attached;
/// use `snapshot()` for non-reactive or cross-runtime reads.
pub fn[Model, Reason] LastGood::state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  if self.detached && self.parser is Some(parser) {
    self.sync_published(parser.snapshot_input.peek().revision)
  }
  match self.parser {
    Some(parser) => self.ensure_state_cell(parser).read_or_abort().value
    None => self.settled_state
  }
}

///|
/// The most recent accepted model, tracked reactively (or, once detached, the
/// frozen last accepted model before detaching).
///
/// Unlike `state()`, this only invalidates downstream `@incr.Derived` cells
/// when the analyzer returns `Accept`, so repeated `Reject` edits do not cause
/// downstream `Derived` recomputation even when `Model` does not implement
/// `Eq`. Stays atomic with `parser.snapshot()` inside a caller-owned outer
/// `Runtime::batch`. Aborts if called inside another `@incr.Runtime`'s compute
/// while attached; use `snapshot()` for non-reactive or cross-runtime reads.
pub fn[Model, Reason] LastGood::last_accepted(
  self : LastGood[Model, Reason],
) -> AcceptedModel[Model]? {
  if self.detached && self.parser is Some(parser) {
    self.sync_published(parser.snapshot_input.peek().revision)
  }
  match self.parser {
    Some(parser) => self.ensure_accepted_cell(parser).read_or_abort().value
    None => self.settled_state.last_accepted()
  }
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
  guard !self.detached && self.parser is Some(parser) else {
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
  guard !self.detached && self.parser is Some(parser) else { return }
  parser.abort_if_updating("LastGood::detach")
  parser.handles = parser.handles.filter(handle => handle.token != self.token)
  if parser.handles.is_empty() {
    parser.edit_log.stop()
  }
  self.detached = true
  // If no uncommitted outer batch is pending, release the parser and cell
  // references immediately; otherwise defer release until the outer batch
  // commits so cached and fresh Deriveds stay consistent mid-batch and
  // references are still cleared eagerly on commit even without a re-read.
  self.sync_published(parser.snapshot_input.peek().revision)
  if self.parser is Some(pending_parser) {
    let listener_id : Ref[@incr.ListenerId?] = Ref(None)
    let id = pending_parser.rt.add_on_change_listener(() => {
      self.sync_published(pending_parser.snapshot_input.peek().revision)
      if self.parser is None {
        if listener_id.val is Some(lid) {
          listener_id.val = None
          pending_parser.rt.remove_on_change_listener(lid)
        }
      }
    })
    listener_id.val = Some(id)
  }
}

///|
/// Settle every attached handle against `next`, then publish `next` to the
/// reactive snapshot input in one batch. Analysis for all handles completes
/// before any handle's state changes, and all states are current before
/// reactive listeners run.
fn ReactiveParser::settle_and_publish(
  self : ReactiveParser,
  next : @loom.ParseSnapshot,
) -> Unit {
  let commit_steps = self.handles.map(handle => (handle.prepare)(self, next))
  for commit in commit_steps {
    commit()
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
