///|
/// Non-empty bounding damaged UTF-16 interval between an old source and an edited source.
priv struct DamageRange {
  old_start : Int32
  old_end : Int32
  new_start : Int32
  new_end : Int32
  delta : Int32
}

///|
fn DamageRange::from_change_set(
  changes : @text_change.ChangeSet,
) -> DamageRange? {
  if changes.is_empty() {
    return None
  }
  let mut first = true
  let mut min_old_start = 0
  let mut max_old_end = 0
  changes.each(fn(ch) {
    match ch {
      ReplaceRange(start~, delete_len~, ..) => {
        if first {
          first = false
          min_old_start = start
        }
        max_old_end = start + delete_len
      }
      ReplaceAll(_) => abort("unreachable: ChangeSet rejects ReplaceAll")
    }
  })
  let delta = changes.result_length() - changes.source_length()
  Some({
    old_start: min_old_start,
    old_end: max_old_end,
    new_start: min_old_start,
    new_end: max_old_end + delta,
    delta,
  })
}

///|
fn DamageRange::map_new_to_old(self : DamageRange, new_pos : Int32) -> Int32? {
  if new_pos < self.new_start {
    Some(new_pos)
  } else if new_pos > self.new_end {
    Some(new_pos - self.delta)
  } else {
    None
  }
}

///|
fn DamageRange::is_old_span_clean(
  self : DamageRange,
  old_start : Int32,
  old_end : Int32,
) -> Bool {
  // Strictly disjoint from the damaged interval so boundary edits
  // (e.g. extending an identifier or operator) never trigger false reuse.
  old_end < self.old_start || old_start > self.old_end
}

///|
/// Map an old-source offset belonging to a clean (damage-disjoint) span into
/// new-source coordinates.
fn DamageRange::shift_clean_old_offset(
  self : DamageRange,
  old_offset : Int32,
) -> Int32 {
  if old_offset < self.old_start {
    old_offset
  } else {
    old_offset + self.delta
  }
}
