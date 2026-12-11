/// Bounding damaged UTF-16 interval between an old source and an edited source.
priv struct DamageRange {
  old_start : Int
  old_end : Int
  new_start : Int
  new_end : Int
  delta : Int
}

fn DamageRange::from_change_set(changes : @text_change.ChangeSet) -> DamageRange {
  let mut has_any = false
  let mut min_old_start = 0
  let mut max_old_end = 0
  let mut total_delta = 0
  changes.each(fn(ch) {
    match ch {
      ReplaceRange(start~, delete_len~, inserted~) => {
        let old_end = start + delete_len
        if !has_any {
          has_any = true
          min_old_start = start
          max_old_end = old_end
        } else {
          if start < min_old_start {
            min_old_start = start
          }
          if old_end > max_old_end {
            max_old_end = old_end
          }
        }
        total_delta += inserted.length() - delete_len
      }
      ReplaceAll(inserted) => {
        has_any = true
        min_old_start = 0
        max_old_end = changes.source_length()
        total_delta = inserted.length() - changes.source_length()
      }
    }
  })
  if !has_any {
    { old_start: 0, old_end: 0, new_start: 0, new_end: 0, delta: 0 }
  } else {
    {
      old_start: min_old_start,
      old_end: max_old_end,
      new_start: min_old_start,
      new_end: max_old_end + total_delta,
      delta: total_delta,
    }
  }
}

fn DamageRange::map_new_to_old(self : DamageRange, new_pos : Int) -> Int? {
  if new_pos < self.new_start {
    Some(new_pos)
  } else if new_pos > self.new_end {
    Some(new_pos - self.delta)
  } else {
    None
  }
}

fn DamageRange::is_old_span_clean(
  self : DamageRange,
  old_start : Int,
  old_end : Int,
) -> Bool {
  // Strictly disjoint from the damaged interval so boundary edits
  // (e.g. extending an identifier or operator) never trigger false reuse.
  old_end < self.old_start || old_start > self.old_end
}
