///|
/// Non-empty bounding damaged UTF-16 interval between an old source and an edited source.
priv struct DamageRange {
  old_start : Int32
  old_end : Int32
  new_start : Int32
  new_end : Int32
  delta : Int32
  /// The part of the old source that the language's lexer read again. Outside of
  /// it, not only the tokens are the same, but also the modes in which the lexer
  /// stood at them, and its diagnostics.
  lexed_start : Int32
  lexed_end : Int32
}

///|
/// Damage before the first offset, for parsing an unchanged source again.
fn DamageRange::none() -> DamageRange {
  {
    old_start: -1,
    old_end: -1,
    new_start: -1,
    new_end: -1,
    delta: 0,
    lexed_start: -1,
    lexed_end: -1,
  }
}

///|
fn DamageRange::from_change_set(
  changes : @text_change.ChangeSet,
) -> DamageRange? {
  let iter = changes.iter()
  guard iter.next() is Some(first) else { return None }
  let max_old_end = for edit in iter; end = first.end {
    continue edit.end
  } nobreak {
    end
  }
  let delta = changes.new_length - changes.old_length
  Some({
    old_start: first.start,
    old_end: max_old_end,
    new_start: first.start,
    new_end: max_old_end + delta,
    delta,
    lexed_start: first.start,
    lexed_end: max_old_end,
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
/// Whether the language's lexer left an old span alone.
fn DamageRange::is_lexed_as_before(
  self : DamageRange,
  old_start : Int32,
  old_end : Int32,
) -> Bool {
  old_end < self.lexed_start || old_start > self.lexed_end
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
