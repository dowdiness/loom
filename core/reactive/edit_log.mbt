///|
/// Default `recent` window retained for `ReactiveParser::edits_between` by
/// `EditHistoryLimit::default()`.
const DEFAULT_RECENT_EDITS : Int32 = 256

///|
/// Minimum dead prefix length before `drop_oldest` allocates a fresh backing
/// array so evicted `ChangeSet`s become eligible for garbage collection.
const COMPACT_HEAD_THRESHOLD : Int32 = 64

///|
/// How `ReactiveParser` bounds recorded edit history while at least one
/// `LastGood` handle is attached.
#derive(Eq, @debug.Debug)
pub(all) enum EditHistoryLimit {
  /// Retain every edit since the oldest attached `LastGood` handle's last
  /// accepted revision, plus at least `recent` recent edits for
  /// `ReactiveParser::edits_between` (`recent >= 0`).
  ///
  /// Older edits are reclaimed automatically once all attached handles advance
  /// or detach: pass `recent=0` to reclaim accepted edits immediately, or a
  /// positive `recent` (default `256`) to keep a sliding `edits_between`
  /// window alongside `LastGood` continuity.
  KeepWhileNeeded(recent~ : Int32)
  /// Hard cap: keep at most `n` recent edits (`n >= 1`); older edits are
  /// forgotten and reported as `EditHistory::Lost` even if an attached
  /// `LastGood` handle has not yet accepted a newer revision.
  KeepRecent(Int32)
}

///|
pub impl Default for EditHistoryLimit with fn default() {
  KeepWhileNeeded(recent=DEFAULT_RECENT_EDITS)
}

///|
/// Ordered `ChangeSet`s applied to one parser, kept only while someone needs
/// them. Active edits occupy `edits[head:]`, where `edits[head + i]` moves the
/// source from revision `first_revision + i` to `first_revision + i + 1`.
///
/// The backing `Array` is append-only: existing indices are never overwritten
/// in place, and clearing or prefix compaction swaps in a fresh `Array`. That
/// lets `between` return an O(1) zero-copy `ArrayView` without risking mutation
/// of previously observed slices across later edits or compaction.
priv struct EditLog {
  limit : EditHistoryLimit
  mut recording : Bool
  /// Revision where the current continuous recording epoch started (reset by
  /// `start_recording` and `restart`, i.e. `replace_source`). Pins older than
  /// `epoch_revision` can only yield `Lost` and must not retain newer edits.
  mut epoch_revision : Int32
  mut first_revision : Int32
  mut head : Int32
  mut edits : Array[@text_change.ChangeSet]
}

///|
fn EditLog::EditLog(limit~ : EditHistoryLimit) -> EditLog {
  match limit {
    KeepWhileNeeded(recent~) if recent < 0 =>
      abort(
        "ReactiveParser edit_history KeepWhileNeeded recent window must be non-negative, got \{recent}",
      )
    KeepRecent(max_edits) if max_edits <= 0 =>
      abort(
        "ReactiveParser edit_history KeepRecent limit must be at least 1, got \{max_edits}",
      )
    _ => ()
  }
  {
    limit,
    recording: false,
    epoch_revision: 0,
    first_revision: 0,
    head: 0,
    edits: [],
  }
}

///|
fn EditLog::active_length(self : EditLog) -> Int32 {
  self.edits.length() - self.head
}

///|
fn EditLog::is_empty(self : EditLog) -> Bool {
  self.head == self.edits.length()
}

///|
/// Drop the oldest `count` active edits (`0 <= count <= active_length`),
/// swapping in a fresh backing array once empty or once the dead prefix grows
/// to at least half of the backing array above `COMPACT_HEAD_THRESHOLD`.
fn EditLog::drop_oldest(self : EditLog, count : Int32) -> Unit {
  guard count > 0 else { return }
  self.head += count
  self.first_revision += count
  if self.is_empty() {
    self.edits = []
    self.head = 0
  } else if self.head >= COMPACT_HEAD_THRESHOLD &&
    self.head * 2 >= self.edits.length() {
    let remaining = self.active_length()
    let base = self.head
    self.edits = Array::makei(remaining, i => self.edits[base + i])
    self.head = 0
  }
}

///|
/// Whether appending one more edit will evict the oldest retained edit before
/// handles are analyzed.
fn EditLog::will_evict_oldest_on_record(self : EditLog) -> Bool {
  match self.limit {
    KeepWhileNeeded(..) => false
    KeepRecent(max_edits) => self.active_length() >= max_edits
  }
}

///|
/// Begin recording edits made after `after_revision`; no-op if already recording.
fn EditLog::start_recording(self : EditLog, after_revision~ : Int32) -> Unit {
  if !self.recording {
    self.recording = true
    self.restart(after_revision~)
  }
}

///|
/// Stop recording and forget every recorded edit.
fn EditLog::stop(self : EditLog) -> Unit {
  self.recording = false
  self.edits = []
  self.head = 0
}

///|
/// Forget every recorded edit; the next edit starts a fresh epoch at
/// `after_revision`.
fn EditLog::restart(self : EditLog, after_revision~ : Int32) -> Unit {
  self.edits = []
  self.head = 0
  self.epoch_revision = after_revision
  self.first_revision = after_revision
}

///|
/// Under `KeepWhileNeeded(recent~)`, reclaim edits strictly older than both
/// the recent `edits_between` window (`current_revision - recent`) and every
/// active pin within the current recording epoch (`>= epoch_revision`).
///
/// Pins predating `epoch_revision` (for example a `LastGood` handle whose last
/// accepted snapshot came before a rejected `replace_source`) can only produce
/// `Lost` until the handle accepts again, so they are ignored.
fn EditLog::compact(
  self : EditLog,
  current_revision~ : Int32,
  pinned_revisions~ : Iter[Int32],
) -> Unit {
  guard self.limit is KeepWhileNeeded(recent~) else { return }
  let recent_floor = current_revision - recent
  let oldest_valid_pin = pinned_revisions
    .filter(rev => rev >= self.epoch_revision)
    .minimum()
  let keep_from = oldest_valid_pin.map_or(recent_floor, rev => {
    recent_floor.min(rev)
  })
  let droppable = keep_from - self.first_revision
  if droppable > 0 {
    self.drop_oldest(droppable.min(self.active_length()))
  }
}

///|
/// Record the edit that moved the source from `from_revision` to the next
/// revision. Does nothing while not recording.
fn EditLog::record(
  self : EditLog,
  edit : @text_change.ChangeSet,
  from_revision~ : Int32,
) -> Unit {
  guard self.recording else { return }
  if self.is_empty() {
    self.first_revision = from_revision
  } else if self.will_evict_oldest_on_record() {
    self.drop_oldest(1)
  }
  self.edits.push(edit)
}

///|
/// The recorded edits leading from revision `from` to revision `to`, in order,
/// or `Lost` when any of them was never recorded or has been forgotten.
///
/// Returns an O(1) zero-copy `ArrayView` into the append-only backing array.
fn EditLog::between(self : EditLog, from~ : Int32, to~ : Int32) -> EditHistory {
  if from == to {
    return Recorded([])
  }
  let first = from - self.first_revision
  let end = to - self.first_revision
  guard first >= 0 && end > first && end <= self.active_length() else {
    return Lost
  }
  Recorded(self.edits[self.head + first:self.head + end])
}

///|
/// The recorded edits that would lead from revision `from` across `pending`
/// applied at revision `to`, matching `record` + `between` (including eviction
/// under `self.limit`) without mutating the log.
fn EditLog::between_with_pending(
  self : EditLog,
  from~ : Int32,
  to~ : Int32,
  pending : @text_change.ChangeSet,
) -> EditHistory {
  guard self.recording else { return Lost }
  let existing = to - from
  guard existing >= 0 else { return Lost }
  if existing == 0 {
    return Recorded([pending][:])
  }
  let effective_first = if self.will_evict_oldest_on_record() {
    self.first_revision + 1
  } else {
    self.first_revision
  }
  let first = from - self.first_revision
  let end = to - self.first_revision
  guard from >= effective_first && end > first && end <= self.active_length() else {
    return Lost
  }
  let count = end - first
  let base = self.head + first
  Recorded(
    Array::makei(count + 1, i => {
      if i < count {
        self.edits[base + i]
      } else {
        pending
      }
    })[:],
  )
}
