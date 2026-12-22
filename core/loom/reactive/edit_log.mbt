///|
/// How many consecutive edits the log keeps. Older edits are forgotten, and a
/// range that reaches past them is reported as unrecorded.
const MAX_RECORDED_EDITS : Int32 = 256

///|
/// Ordered `ChangeSet`s applied to one parser, kept only while someone needs
/// them. Edit `i` of `edits` moves the source from revision
/// `first_revision + i` to `first_revision + i + 1`.
priv struct EditLog {
  mut recording : Bool
  mut first_revision : Int32
  edits : @deque.Deque[@text_change.ChangeSet]
}

///|
fn EditLog::EditLog() -> EditLog {
  { recording: false, first_revision: 0, edits: @deque.Deque([]), }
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
  self.edits.clear()
}

///|
/// Forget every recorded edit; the next edit starts from `after_revision`.
fn EditLog::restart(self : EditLog, after_revision~ : Int32) -> Unit {
  self.edits.clear()
  self.first_revision = after_revision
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
  if self.edits.is_empty() {
    self.first_revision = from_revision
  } else if self.edits.length() >= MAX_RECORDED_EDITS {
    ignore(self.edits.pop_front())
    self.first_revision += 1
  }
  self.edits.push_back(edit)
}

///|
/// The recorded edits leading from revision `from` to revision `to`, in order,
/// or `Lost` when any of them was never recorded or has been forgotten.
fn EditLog::between(self : EditLog, from~ : Int32, to~ : Int32) -> EditHistory {
  if from == to {
    return Recorded([])
  }
  let first = from - self.first_revision
  let end = to - self.first_revision
  guard first >= 0 && end > first && end <= self.edits.length() else {
    return Lost
  }
  Recorded(Array::makei(end - first, i => self.edits[first + i])[:])
}

///|
/// The recorded edits that would lead from revision `from` across `pending`
/// applied at revision `to`, matching `record` + `between` (including eviction
/// at `MAX_RECORDED_EDITS`) without mutating the log.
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
  let effective_first = if self.edits.length() >= MAX_RECORDED_EDITS {
    self.first_revision + 1
  } else {
    self.first_revision
  }
  let first = from - self.first_revision
  let end = to - self.first_revision
  guard from >= effective_first && end > first && end <= self.edits.length() else {
    return Lost
  }
  let count = end - first
  Recorded(
    Array::makei(count + 1, i => {
      if i < count {
        self.edits[first + i]
      } else {
        pending
      }
    })[:],
  )
}
