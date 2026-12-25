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
///   or when the parser is configured with `EditHistoryLimit::KeepRecent(n)`
///   and the edits since the last acceptance exceed `n` (counting the current
///   edit). Positions in the last accepted snapshot then say nothing about the
///   candidate's source.
#derive(Eq, @debug.Debug)
pub(all) enum EditHistory {
  Recorded(ArrayView[@text_change.ChangeSet])
  Lost
}

///|
/// Everything an analyzer needs to judge one parsed source (committed or
/// drafted) without depending on parser revisions or reuse telemetry.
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
/// `LastGood::evaluate` drafts cannot affect future commits), and do not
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
/// Bridges synchronous settlement and batch-committed reactive publication.
///
/// `settled_state` advances immediately on every parser edit; `published_state`
/// and `published_accepted` advance only once `parser.snapshot_input` commits
/// `settled_snapshot_revision`, keeping cached and fresh `Derived` cells atomic
/// with `parser.state()` inside an uncommitted outer `Runtime::batch`.
priv struct PublicationBuffer[Model, Reason] {
  mut settled_state : ModelState[Model, Reason]
  mut settled_snapshot_revision : Int32
  mut settled_state_version : Int32
  mut settled_accepted_version : Int32
  mut published_state : Versioned[ModelState[Model, Reason]]
  mut published_accepted : Versioned[AcceptedModel[Model]?]
}

///|
fn[Model, Reason] PublicationBuffer::PublicationBuffer(
  initial : ModelState[Model, Reason],
  snapshot_revision~ : Int32,
) -> PublicationBuffer[Model, Reason] {
  {
    settled_state: initial,
    settled_snapshot_revision: snapshot_revision,
    settled_state_version: 0,
    settled_accepted_version: 0,
    published_state: { version: 0, value: initial, },
    published_accepted: { version: 0, value: initial.last_accepted(), },
  }
}

///|
/// Promote `settled_state` to `published_state` / `published_accepted` once
/// `committed_revision` catches up to `settled_snapshot_revision`. Returns
/// `true` when `published` is caught up with `settled`.
fn[Model, Reason] PublicationBuffer::sync_committed(
  self : PublicationBuffer[Model, Reason],
  committed_revision~ : Int32,
) -> Bool {
  if committed_revision < self.settled_snapshot_revision {
    return false
  }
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
  true
}

///|
/// Record a newly settled edit, promoting any previously committed unread edit
/// first so it is not lost if this edit runs inside an outer `Runtime::batch`.
fn[Model, Reason] PublicationBuffer::record_edit(
  self : PublicationBuffer[Model, Reason],
  next : ModelState[Model, Reason],
  snapshot_revision~ : Int32,
  committed_revision~ : Int32,
) -> Unit {
  ignore(self.sync_committed(committed_revision~))
  self.settled_state = next
  self.settled_snapshot_revision = snapshot_revision
  self.settled_state_version += 1
  if next is Accepted(_) {
    self.settled_accepted_version += 1
  }
}

///|
/// Live reactive channel shared by `Attached` and `Detaching` handles.
/// Holds lazy, GC-eligible `@incr.Derived` cells that are recreated if
/// collected by `Runtime::gc()`.
priv struct ReactiveChannel[Model, Reason] {
  parser : Parser
  publication : PublicationBuffer[Model, Reason]
  mut state_cell : @cells.Derived[Versioned[ModelState[Model, Reason]]]?
  mut accepted_cell : @cells.Derived[Versioned[AcceptedModel[Model]?]]?
}

///|
fn[Model, Reason] ReactiveChannel::sync_committed(
  self : ReactiveChannel[Model, Reason],
) -> Bool {
  self.publication.sync_committed(
    committed_revision=self.parser.snapshot_input.peek().revision,
  )
}

///|
fn[Model, Reason] ReactiveChannel::read_state(
  self : ReactiveChannel[Model, Reason],
) -> ModelState[Model, Reason] {
  let cell = match self.state_cell {
    Some(cell) if !cell.is_disposed() => cell
    _ => {
      let snapshot_input = self.parser.snapshot_input
      let publication = self.publication
      let cell = @incr.Derived(
        self.parser.rt,
        () => {
          let committed = snapshot_input.get()
          ignore(
            publication.sync_committed(committed_revision=committed.revision),
          )
          publication.published_state
        },
        label="loom_last_good_state",
      )
      self.state_cell = Some(cell)
      cell
    }
  }
  cell.read_or_abort().value
}

///|
fn[Model, Reason] ReactiveChannel::read_last_accepted(
  self : ReactiveChannel[Model, Reason],
) -> AcceptedModel[Model]? {
  let cell = match self.accepted_cell {
    Some(cell) if !cell.is_disposed() => cell
    _ => {
      let snapshot_input = self.parser.snapshot_input
      let publication = self.publication
      let cell = @incr.Derived(
        self.parser.rt,
        () => {
          let committed = snapshot_input.get()
          ignore(
            publication.sync_committed(committed_revision=committed.revision),
          )
          publication.published_accepted
        },
        label="loom_last_good_accepted",
      )
      self.accepted_cell = Some(cell)
      cell
    }
  }
  cell.read_or_abort().value
}

///|
priv struct AttachedHandle[Model, Reason] {
  token : Int32
  analyze : Analyzer[Model, Reason]
  channel : ReactiveChannel[Model, Reason]
}

///|
/// The three mutually exclusive lifecycle states of a `LastGood` handle:
/// - `Attached`: actively settled on every parser edit.
/// - `Detaching`: `detach()` was called inside an uncommitted outer batch;
///   drops `analyze` and `token` immediately and transitions to `Frozen` as
///   soon as the outer batch commits.
/// - `Frozen`: detached and fully committed; retains only the frozen
///   `ModelState` with no references to the parser, analyzer, or `@incr` cells.
priv enum LastGoodLifecycle[Model, Reason] {
  Attached(AttachedHandle[Model, Reason])
  Detaching(ReactiveChannel[Model, Reason])
  Frozen(ModelState[Model, Reason])
}

///|
/// Keeps the last model that `analyze` accepted while the source passes
/// through states it rejects. The parser settles it on every edit and exposes
/// its batch-committed state to the parser's `@incr` runtime via lazy,
/// GC-eligible `Derived[Versioned[...]]` cells, so detached handles with no
/// live subscribers are reclaimed by `Runtime::gc()`.
struct LastGood[Model, Reason] {
  mut lifecycle : LastGoodLifecycle[Model, Reason]
}

///|
/// A type-erased attached handle. `prepare` analyzes a new snapshot and returns
/// the step that commits the settled state, so every handle is analyzed before
/// any of them changes its visible state. `last_accepted_revision` reports the
/// oldest snapshot revision this handle still depends on for edit compaction.
priv struct HandleRegistration {
  token : Int32
  prepare : (Parser, @loom.ParseSnapshot) -> () -> Unit
  last_accepted_revision : () -> Int32?
}

///|
/// Keep the last model `analyze` accepts for this parser's source.
///
/// `analyze` runs immediately on the current snapshot and then once for every
/// `apply_changes`, `Draft::commit`, `apply_if_accepted`, or `replace_source`,
/// in attachment order, before the new snapshot is published to reactive cells
/// in one batch. Attaching the first handle starts recording edit history
/// according to the parser's `EditHistoryLimit`, shared by all attached
/// handles. Aborts when called while this parser is updating.
pub fn[Model, Reason] Parser::keep_last_good(
  self : Parser,
  analyze : Analyzer[Model, Reason],
) -> LastGood[Model, Reason] {
  let (initial, initial_revision) = self.with_update_guard(
    "Parser::keep_last_good",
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
  let publication = PublicationBuffer(
    initial,
    snapshot_revision=initial_revision,
  )
  let channel : ReactiveChannel[Model, Reason] = {
    parser: self,
    publication,
    state_cell: None,
    accepted_cell: None,
  }
  let active : AttachedHandle[Model, Reason] = { token, analyze, channel, }
  let handle : LastGood[Model, Reason] = {
    lifecycle: LastGoodLifecycle::Attached(active),
  }
  self.handles.push({
    token,
    prepare: (parser, snapshot) => {
      let last_accepted = publication.settled_state.last_accepted()
      let edits = match last_accepted {
        Some(accepted) =>
          parser.edits_between(from=accepted.snapshot, to=snapshot)
        None => Recorded([])
      }
      let next = judge(analyze, snapshot, last_accepted~, edits~)
      () => {
        publication.record_edit(
          next,
          snapshot_revision=snapshot.revision,
          committed_revision=parser.snapshot_input.peek().revision,
        )
      }
    },
    last_accepted_revision: () => {
      publication.settled_state
      .last_accepted()
      .map(accepted => accepted.snapshot.revision)
    },
  })
  handle
}

///|
fn[Model, Reason] LastGood::try_freeze_detaching(
  self : LastGood[Model, Reason],
) -> Bool {
  match self.lifecycle {
    Detaching(channel) =>
      if channel.sync_committed() {
        self.lifecycle = Frozen(channel.publication.settled_state)
        true
      } else {
        false
      }
    Frozen(_) => true
    Attached(_) => false
  }
}

///|
fn[Model, Reason] verdict_to_state(
  verdict : Verdict[Model, Reason],
  snapshot : @loom.ParseSnapshot,
  last_accepted~ : AcceptedModel[Model]?,
) -> ModelState[Model, Reason] {
  match verdict {
    Accept(model) => Accepted({ model, snapshot, })
    Reject(reason) => Rejected(reason~, snapshot~, last_accepted~)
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
  let verdict = analyze({
    source_id: snapshot.source_id,
    source: snapshot.source,
    syntax: snapshot.syntax,
    diagnostics: snapshot.diagnostics,
    last_accepted,
    edits,
  })
  verdict_to_state(verdict, snapshot, last_accepted~)
}

///|
/// Evaluate an isolated `ParsePreview` against a handle's current baseline.
fn[Model, Reason] evaluate_parse(
  analyze : Analyzer[Model, Reason],
  parser : Parser,
  parse : @loom.ParsePreview,
  changes : @text_change.ChangeSet,
  committed_revision~ : Int32,
  last_accepted~ : AcceptedModel[Model]?,
) -> Verdict[Model, Reason] {
  let edits = match last_accepted {
    Some(accepted) =>
      parser.edit_log.between_with_pending(
        from=accepted.snapshot.revision,
        to=committed_revision,
        changes,
      )
    None => Recorded([])
  }
  analyze({
    source_id: parse.source_id,
    source: parse.source,
    syntax: parse.syntax,
    diagnostics: parse.diagnostics,
    last_accepted,
    edits,
  })
}

///|
/// The reactive outcome of analyzing the parser's latest committed snapshot
/// (or, once detached, the frozen last state before detaching).
///
/// Calling this inside an `@incr.Derived` on the parser's runtime registers a
/// dependency so the derived cell recomputes on every edit, and stays atomic
/// with `parser.state()` inside a caller-owned outer `Runtime::batch`.
/// Aborts if called inside another `@incr.Runtime`'s compute while attached;
/// use `snapshot()` for non-reactive or cross-runtime reads.
pub fn[Model, Reason] LastGood::state(
  self : LastGood[Model, Reason],
) -> ModelState[Model, Reason] {
  match self.lifecycle {
    Attached(active) => active.channel.read_state()
    Detaching(channel) =>
      if self.try_freeze_detaching() {
        channel.publication.settled_state
      } else {
        channel.read_state()
      }
    Frozen(state) => state
  }
}

///|
/// The most recent accepted model, tracked reactively (or, once detached, the
/// frozen last accepted model before detaching).
///
/// Unlike `state()`, this only invalidates downstream `@incr.Derived` cells
/// when the analyzer returns `Accept`, so repeated `Reject` edits do not cause
/// downstream `Derived` recomputation even when `Model` does not implement
/// `Eq`. Stays atomic with `parser.state()` inside a caller-owned outer
/// `Runtime::batch`. Aborts if called inside another `@incr.Runtime`'s compute
/// while attached; use `snapshot()` for non-reactive or cross-runtime reads.
pub fn[Model, Reason] LastGood::last_accepted(
  self : LastGood[Model, Reason],
) -> AcceptedModel[Model]? {
  match self.lifecycle {
    Attached(active) => active.channel.read_last_accepted()
    Detaching(channel) =>
      if self.try_freeze_detaching() {
        channel.publication.settled_state.last_accepted()
      } else {
        channel.read_last_accepted()
      }
    Frozen(state) => state.last_accepted()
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
  match self.lifecycle {
    Attached(active) => active.channel.publication.settled_state
    Detaching(channel) => channel.publication.settled_state
    Frozen(state) => state
  }
}

///|
/// Evaluate a `Draft` against this handle's current baseline without mutating
/// committed parser state, `state()`, `last_accepted`, edit history, or
/// reactive observers.
///
/// Multiple `LastGood` handles attached to the same `Parser` can evaluate the
/// same `Draft` without re-parsing, and their verdicts are memoized on the
/// `Draft` so `Draft::commit` does not re-run their analyzers.
///
/// Raises `StaleDraft` if the parser has advanced since `draft` was created.
/// Aborts if this handle has been detached, if `draft` belongs to a different
/// parser, or while the parser is updating.
pub fn[Model, Reason] LastGood::evaluate(
  self : LastGood[Model, Reason],
  draft : Draft,
) -> Verdict[Model, Reason] raise StaleDraft {
  guard self.lifecycle is Attached(active) else {
    abort("LastGood::evaluate was called after LastGood::detach")
  }
  let parser = active.channel.parser
  guard physical_equal(parser, draft.parser) else {
    abort("LastGood::evaluate received a Draft from a different Parser")
  }
  parser.with_update_guard("LastGood::evaluate", () => {
    let committed = parser.parser.snapshot()
    guard committed.revision == draft.parse.base_revision else {
      raise StaleDraft(
        base_revision=draft.parse.base_revision,
        current_revision=committed.revision,
      )
    }
    let last_accepted = active.channel.publication.settled_state.last_accepted()
    let verdict = evaluate_parse(
      active.analyze,
      parser,
      draft.parse,
      draft.changes,
      committed_revision=committed.revision,
      last_accepted~,
    )
    draft.evaluated.set(
      active.token,
      make_cached_step(active, verdict, last_accepted~),
    )
    verdict
  })
}

///|
/// Synchronously evaluate `changes` against this handle and commit atomically
/// only if `self`'s analyzer returns `Accept`.
///
/// Gating is solely on `self`: on `Accept`, commits the edit and settles all
/// attached `LastGood` handles in attachment order in one reactive batch
/// without re-running `self`'s analyzer (other handles that reject the new
/// revision transition to `Rejected` and retain their own `last_accepted`).
/// On `Reject`, leaves committed source, edit history, reactive cells, and all
/// handles untouched.
///
/// Raises `@loom.SourceMismatch` when `changes` does not match the current
/// source. Aborts if this handle has been detached or while the parser is
/// updating.
pub fn[Model, Reason] LastGood::apply_if_accepted(
  self : LastGood[Model, Reason],
  changes : @text_change.ChangeSet,
) -> Verdict[AcceptedModel[Model], Reason] raise @loom.SourceMismatch {
  guard self.lifecycle is Attached(active) else {
    abort("LastGood::apply_if_accepted was called after LastGood::detach")
  }
  let parser = active.channel.parser
  parser.with_update_guard("LastGood::apply_if_accepted", () => {
    let committed = parser.parser.snapshot()
    let parse = parser.parser.preview_changes(changes)
    let last_accepted = active.channel.publication.settled_state.last_accepted()
    match
      evaluate_parse(
        active.analyze,
        parser,
        parse,
        changes,
        committed_revision=committed.revision,
        last_accepted~,
      ) {
      Reject(reason) => Reject(reason)
      Accept(model) => {
        let cached : Map[Int32, (@loom.ParseSnapshot) -> () -> Unit] = Map([])
        cached.set(
          active.token,
          make_cached_step(active, Accept(model), last_accepted~),
        )
        let next = parser.commit_staged(
          changes,
          from_revision=committed.revision,
          cached~,
        )
        Accept({ model, snapshot: next, })
      }
    }
  })
}

///|
/// Stop settling this handle and freeze its state. Detaching the last handle
/// stops edit-history recording. Detaching twice is harmless; detaching while
/// the parser is updating aborts.
pub fn[Model, Reason] LastGood::detach(self : LastGood[Model, Reason]) -> Unit {
  guard self.lifecycle is Attached(active) else { return }
  let parser = active.channel.parser
  parser.abort_if_updating("LastGood::detach")
  parser.handles = parser.handles.filter(handle => handle.token != active.token)
  if parser.handles.is_empty() {
    parser.edit_log.stop()
  } else {
    parser.compact_edit_log()
  }
  let channel = active.channel
  if channel.sync_committed() {
    self.lifecycle = Frozen(channel.publication.settled_state)
  } else {
    self.lifecycle = Detaching(channel)
    let listener_id : Ref[@incr.ListenerId?] = Ref(None)
    let id = parser.rt.add_on_change_listener(() => {
      if self.try_freeze_detaching() {
        if listener_id.val is Some(lid) {
          listener_id.val = None
          parser.rt.remove_on_change_listener(lid)
        }
      }
    })
    listener_id.val = Some(id)
  }
}

///|
/// Reclaim recorded edits no longer needed by any attached `LastGood` handle
/// or the recent `edits_between` window.
fn Parser::compact_edit_log(self : Parser) -> Unit {
  let pinned_revisions = self.handles
    .iter()
    .filter_map(handle => (handle.last_accepted_revision)())
  self.edit_log.compact(
    current_revision=self.parser.snapshot().revision,
    pinned_revisions~,
  )
}

///|
/// Build a cached commit step for an already-evaluated handle verdict so
/// `Draft::commit` and `LastGood::apply_if_accepted` do not re-run `analyze`.
fn[Model, Reason] make_cached_step(
  active : AttachedHandle[Model, Reason],
  verdict : Verdict[Model, Reason],
  last_accepted~ : AcceptedModel[Model]?,
) -> (@loom.ParseSnapshot) -> () -> Unit {
  let parser = active.channel.parser
  snapshot => {
    let next = verdict_to_state(verdict, snapshot, last_accepted~)
    () => {
      active.channel.publication.record_edit(
        next,
        snapshot_revision=snapshot.revision,
        committed_revision=parser.snapshot_input.peek().revision,
      )
    }
  }
}

///|
/// Commit already-validated `changes` from `from_revision`, recording edit
/// history, settling all attached handles (reusing any cached verdicts in
/// `cached`), and publishing the new snapshot in one batch.
fn Parser::commit_staged(
  self : Parser,
  changes : @text_change.ChangeSet,
  from_revision~ : Int32,
  cached~ : Map[Int32, (@loom.ParseSnapshot) -> () -> Unit],
) -> @loom.ParseSnapshot {
  let next = try! self.parser.apply_changes(changes)
  self.edit_log.record(changes, from_revision~)
  self.settle_and_publish(next, cached~)
  next
}

///|
/// Settle every attached handle against `next`, reclaim no-longer-needed edit
/// history, then publish `next` to the reactive snapshot input in one batch.
/// Analysis for all handles completes before any handle's state changes, and
/// all states are current before reactive listeners run.
fn Parser::settle_and_publish(
  self : Parser,
  next : @loom.ParseSnapshot,
  cached? : Map[Int32, (@loom.ParseSnapshot) -> () -> Unit],
) -> Unit {
  let commit_steps = self.handles.map(handle => {
    match cached {
      Some(map) =>
        match map.get(handle.token) {
          Some(prepare_cached) => prepare_cached(next)
          None => (handle.prepare)(self, next)
        }
      None => (handle.prepare)(self, next)
    }
  })
  for commit in commit_steps {
    commit()
  }
  self.compact_edit_log()
  self.rt.batch(() => self.snapshot_input.set(next))
}

///|
/// Run `body` while marking the parser as updating for `operation`, aborting on
/// re-entry and releasing the flag on every normal or raising exit path.
fn[T] Parser::with_update_guard(
  self : Parser,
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
fn Parser::abort_if_updating(self : Parser, operation : String) -> Unit {
  if self.updating {
    abort(
      "\{operation} was called while the parser is updating; lexers, grammars, analyzers and reactive listeners must not edit, attach to or detach from the parser they belong to",
    )
  }
}
