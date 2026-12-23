///|
/// Validated source range and domain key of a projected leaf element.
#derive(Eq, @debug.Debug)
pub struct LeafSpan[Key] {
  range : @diagnostic.TextRange
  key : Key
}

///|
pub fn[Key] LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : Key,
) -> LeafSpan[Key] {
  { range, key, }
}

///|
/// Projected leaf paired with its stable identifier.
#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Key, Id] {
  range : @diagnostic.TextRange
  key : Key
  id : Id
}

///|
pub fn[Key, Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : Key,
  id~ : Id,
) -> IdentifiedLeaf[Key, Id] {
  { range, key, id, }
}

///|
/// Accepted baseline of identified leaves for a source revision.
#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Key, Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Key, Id]]
}

///|
pub fn[Key, Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Key, Id]],
) -> IdentityBaseline[Key, Id] {
  { leaves: ReadOnlyArray::from_array(leaves), }
}

///|
pub fn[Key, Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise? {
  let out = ReadOnlyArray::makei(leaves.length(), i => {
    let leaf = leaves[i]
    IdentifiedLeaf(range=leaf.range, key=leaf.key, id=allocate(leaf))
  })
  { leaves: out, }
}

///|
/// How an edit at the outer boundary of a leaf range (a pure insertion or
/// adjacent replacement right at `start` or `end`) affects a strict leaf ID.
#derive(Eq, Hash, @debug.Debug)
pub(all) enum EdgeEdit {
  /// Keep the ID when an edit only touches the outer edge (`ChangeSet::overlaps`).
  /// If the edit merges into the token and changes its lexical extent, exact
  /// range matching still retires the ID.
  KeepId
  /// Retire the ID as soon as any edit touches the outer edge (`ChangeSet::touches`).
  RetireId
}

///|
pub impl Default for EdgeEdit with fn default() {
  KeepId
}

///|
fn range_from_projected_offsets(
  start : Int32,
  end : Int32,
) -> @diagnostic.TextRange {
  @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("ChangeSet::project_range returned invalid offsets")
  }
}

///|
/// Where `range` lies after `edit` under heuristic overlap rescue.
fn project_edit_with_overlap_rescue(
  range : @diagnostic.TextRange,
  edit : @text_change.ChangeSet,
) -> @diagnostic.TextRange raise @text_change.ChangeError {
  let start = range.start.value
  let end = range.end.value
  let (new_start, new_end) = edit.project_range(start, end)
  // When a non-empty range falls inside a normalized replacement and collapses
  // under the default inward bias, re-project outward so the overlap rule can
  // still recover a unique same-key leaf whose whole text one edit rewrote
  // (e.g. replacing "alpha" with "omega" in a single edit).
  let (new_start, new_end) = if new_start == new_end && start < end {
    edit.project_range(start, end, start_bias=Before, end_bias=After)
  } else {
    (new_start, new_end)
  }
  range_from_projected_offsets(new_start, new_end)
}

///|
/// Where `range` lies after each of `edits` in turn under heuristic overlap rescue.
fn project_with_overlap_rescue(
  range : @diagnostic.TextRange,
  edits : ArrayView[@text_change.ChangeSet],
) -> @diagnostic.TextRange raise @text_change.ChangeError {
  for edit in edits; current = range {
    continue project_edit_with_overlap_rescue(current, edit)
  } nobreak {
    current
  }
}

///|
/// Follow `range` across `edits` one by one only while it stays untouched.
///
/// Returns `None` on the first edit that intersects `range`: strictly inside
/// `[start, end)` when `on_edge` is `KeepId` (`ChangeSet::overlaps`), or
/// anywhere on `[start, end]` including pure edge insertions and adjacent
/// replacements when `on_edge` is `RetireId` (`ChangeSet::touches`). Once
/// retired by an intermediate edit, later edits never resurrect the range.
///
/// Raises `@text_change.ChangeError` if `range` falls outside an edit's
/// `old_length`.
pub fn follow_untouched_range(
  range : @diagnostic.TextRange,
  edits : ArrayView[@text_change.ChangeSet],
  on_edge~ : EdgeEdit = KeepId,
) -> @diagnostic.TextRange? raise @text_change.ChangeError {
  for edit in edits; current = range {
    let start = current.start.value
    let end = current.end.value
    let hit = match on_edge {
      KeepId => edit.overlaps(start, end)
      RetireId => edit.touches(start, end)
    }
    if hit {
      break None
    }
    if edit.is_empty() {
      continue current
    }
    let (new_start, new_end) = edit.project_range(start, end)
    continue range_from_projected_offsets(new_start, new_end)
  } nobreak {
    Some(current)
  }
}

///|
fn ranges_overlap(a : @diagnostic.TextRange, b : @diagnostic.TextRange) -> Bool {
  let a_start = a.start.value
  let a_end = a.end.value
  let b_start = b.start.value
  let b_end = b.end.value
  if a_start == a_end && b_start == b_end {
    a_start == b_start
  } else {
    a_start < b_end && b_start < a_end
  }
}

///|
#derive(Eq, Hash)
priv struct ExactLeafKey[Key] {
  key : Key
  start : Int32
  end : Int32
}

///|
fn[Key] ExactLeafKey::ExactLeafKey(
  key : Key,
  range : @diagnostic.TextRange,
) -> ExactLeafKey[Key] {
  { key, start: range.start.value, end: range.end.value, }
}

///|
/// Presence in a key map already distinguishes matched vs. absent keys, so a
/// recorded entry is either unique or ambiguous.
priv enum UniqueIndex {
  Unique(Int32)
  Ambiguous
}

///|
/// Dense candidate slot used by the interval-overlap sweep, where every leaf
/// starts unmatched before any overlaps are observed.
priv enum OverlapCandidate {
  Unmatched
  Unique(Int32)
  Ambiguous
}

///|
fn OverlapCandidate::record(
  self : OverlapCandidate,
  index : Int32,
) -> OverlapCandidate {
  match self {
    Unmatched => Unique(index)
    Unique(_) | Ambiguous => Ambiguous
  }
}

///|
fn compare_range_bounds(
  a : @diagnostic.TextRange,
  b : @diagnostic.TextRange,
) -> Int32 {
  let start_cmp = a.start.value.compare(b.start.value)
  if start_cmp != 0 {
    start_cmp
  } else {
    a.end.value.compare(b.end.value)
  }
}

///|
/// Match unique 1-to-1 keys between `old_count` prior items and `new_count`
/// candidate items in O(old + new). Keys that appear more than once on either
/// side become `Ambiguous` and are left unmatched so deleted leaves never
/// silently transfer their IDs.
fn[K : Eq + Hash] match_unique_by(
  old_count : Int32,
  old_key : (Int32) -> K,
  new_count : Int32,
  new_key : (Int32) -> K,
  on_match : (Int32, Int32) -> Unit,
) -> Unit {
  let old_by_key : @hashmap.HashMap[K, UniqueIndex] = @hashmap.HashMap([])
  for i in 0..<old_count {
    old_by_key.update_or_default(old_key(i), Unique(i), _ => Ambiguous)
  }
  let new_by_key : @hashmap.HashMap[K, UniqueIndex] = @hashmap.HashMap([])
  for j in 0..<new_count {
    let key = new_key(j)
    if old_by_key.contains(key) {
      new_by_key.update_or_default(key, Unique(j), _ => Ambiguous)
    }
  }
  new_by_key.each((key, new_entry) => {
    if new_entry is Unique(j) && old_by_key.get(key) is Some(Unique(i)) {
      on_match(i, j)
    }
  })
}

///|
/// Build the next baseline from `new_leaves`, using each matched prior ID and
/// allocating fresh IDs in source order for every unmatched leaf.
fn[Key, Id] materialize_baseline(
  new_leaves : ArrayView[LeafSpan[Key]],
  matched : Array[Id?],
  allocate : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise? {
  let leaves = ReadOnlyArray::makei(new_leaves.length(), j => {
    let leaf = new_leaves[j]
    let id = matched[j].unwrap_or_else(() => allocate(leaf))
    IdentifiedLeaf(range=leaf.range, key=leaf.key, id~)
  })
  { leaves, }
}

///|
/// Second matching rule for `follow_or_rescue`: unique 1-to-1 same-key
/// overlapping projected range, via a per-key interval sweep. Ambiguous overlaps
/// (such as reordered or duplicated same-key siblings) are left unmatched so
/// fresh IDs are allocated.
fn[Key : Eq + Hash, Id] match_unique_overlaps(
  old_leaves : ReadOnlyArray[IdentifiedLeaf[Key, Id]],
  projected : ReadOnlyArray[@diagnostic.TextRange],
  new_leaves : ArrayView[LeafSpan[Key]],
  old_matched : Array[Bool],
  new_matched : Array[Id?],
) -> Unit {
  let old_by_key : @hashmap.HashMap[Key, Array[Int32]] = @hashmap.HashMap([])
  for i, leaf in old_leaves {
    if !old_matched[i] {
      old_by_key.get_or_init(leaf.key, () => []).push(i)
    }
  }
  let new_by_key : @hashmap.HashMap[Key, Array[Int32]] = @hashmap.HashMap([])
  for j, leaf in new_leaves {
    if new_matched[j] is None && old_by_key.contains(leaf.key) {
      new_by_key.get_or_init(leaf.key, () => []).push(j)
    }
  }
  let old_candidates : Array[OverlapCandidate] = Array::make(
    old_leaves.length(),
    Unmatched,
  )
  let new_candidates : Array[OverlapCandidate] = Array::make(
    new_leaves.length(),
    Unmatched,
  )
  new_by_key.each((key, new_indices) => {
    guard old_by_key.get(key) is Some(old_indices) else { return }
    old_indices.sort_by((a, b) => {
      compare_range_bounds(projected[a], projected[b])
    })
    new_indices.sort_by((a, b) => {
      compare_range_bounds(new_leaves[a].range, new_leaves[b].range)
    })
    let prefix_max_end : Array[Int32] = Array(capacity=old_indices.length())
    for old_index in old_indices; running_max = -1 {
      let next_max = running_max.max(projected[old_index].end.value)
      prefix_max_end.push(next_max)
      continue next_max
    }
    let mut left = 0
    for new_index in new_indices {
      let new_range = new_leaves[new_index].range
      let new_start = new_range.start.value
      let new_end = new_range.end.value
      while left < old_indices.length() && prefix_max_end[left] < new_start {
        left += 1
      }
      for cursor in left..<old_indices.length() {
        let old_index = old_indices[cursor]
        let old_range = projected[old_index]
        if old_range.start.value > new_end {
          break
        }
        if ranges_overlap(old_range, new_range) {
          old_candidates[old_index] = old_candidates[old_index].record(
            new_index,
          )
          new_candidates[new_index] = new_candidates[new_index].record(
            old_index,
          )
        }
      }
    }
  })
  for new_index, candidate in new_candidates {
    if candidate is Unique(old_index) && old_candidates[old_index] is Unique(_) {
      new_matched[new_index] = Some(old_leaves[old_index].id)
    }
  }
}

///|
/// Retain only the prior leaves that stay untouched across `edits`, with each
/// surviving leaf's range shifted to the resulting source revision.
///
/// Any leaf intersected by an edit — or touched at an outer edge when
/// `on_edge(leaf.key)` returns `RetireId` — is retired and omitted. Because
/// retired leaves never resurrect, stepping through edits one by one with
/// `surviving_after` produces the same surviving leaves and ranges as passing
/// all edits at once, letting strict consumers advance identity state per edit
/// across arbitrarily long invalid stretches in O(surviving leaves) memory.
///
/// Raises `@text_change.ChangeError` if any leaf range falls outside an edit's
/// `old_length`.
pub fn[Key, Id] IdentityBaseline::surviving_after(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  on_edge~ : (Key) -> EdgeEdit = _ => KeepId,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError {
  let leaves = self.leaves.filter_map(leaf => {
    follow_untouched_range(leaf.range, edits, on_edge=on_edge(leaf.key)).map(range => {
      IdentifiedLeaf(range~, key=leaf.key, id=leaf.id)
    })
  })
  { leaves, }
}

///|
/// Reconcile an already-aligned baseline (for example the output of
/// `surviving_after`) against `to` by unique 1-to-1 exact `(key, range)`
/// matching only, allocating fresh IDs in source order for every other leaf.
pub fn[Key : Eq + Hash, Id] IdentityBaseline::reconcile_exact(
  self : IdentityBaseline[Key, Id],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise? {
  let matched : Array[Id?] = Array::make(to.length(), None)
  match_unique_by(
    self.leaves.length(),
    i => ExactLeafKey(self.leaves[i].key, self.leaves[i].range),
    to.length(),
    j => ExactLeafKey(to[j].key, to[j].range),
    (i, j) => matched[j] = Some(self.leaves[i].id),
  )
  materialize_baseline(to, matched, allocate)
}

///|
/// Strict causal identity tracking across ordered `edits`: retire any leaf
/// intersected by an edit (or touched at an outer edge when `on_edge(key)`
/// returns `RetireId`), then match surviving leaves to `to` by unique exact
/// `(key, range)` only — with no overlap rescue and no resurrection.
///
/// Equivalent to `self.surviving_after(edits, on_edge~).reconcile_exact(to~, allocate~)`.
/// For fallible allocators (`raise`), call `surviving_after` followed by
/// `reconcile_exact` directly. Raises `@text_change.ChangeError` if any prior
/// leaf range falls outside an edit's `old_length`.
pub fn[Key : Eq + Hash, Id] IdentityBaseline::follow_untouched(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id,
  on_edge~ : (Key) -> EdgeEdit = _ => KeepId,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError {
  self.surviving_after(edits, on_edge~).reconcile_exact(to~, allocate~)
}

///|
/// Heuristic identity tracking across ordered `edits` (with overlap rescue):
/// the next baseline for `to`, carrying IDs over through the ordered
/// `ChangeSet`s that turned the baseline's source into the one `to` was
/// extracted from, each relative to the previous one's result.
///
/// Each prior leaf range is projected through the edits one by one, so a
/// deleted leaf and a survivor that a composed `ChangeSet` would map onto the
/// same range stay apart. A new leaf keeps a prior ID when it has the same key
/// and either exactly the projected range or the only overlap with it, both
/// sides being unique; ambiguous and genuinely new leaves receive a fresh ID
/// from `allocate`, in source order. For strict causal survival with no overlap
/// rescue, use `follow_untouched` (or `surviving_after` + `reconcile_exact`).
///
/// Raises `@text_change.ChangeError` if any prior leaf range falls outside an
/// edit's `old_length`.
pub fn[Key : Eq + Hash, Id] IdentityBaseline::follow_or_rescue(
  self : IdentityBaseline[Key, Id],
  edits : ArrayView[@text_change.ChangeSet],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id,
) -> IdentityBaseline[Key, Id] raise @text_change.ChangeError {
  let projected = self.leaves.map(leaf => {
    project_with_overlap_rescue(leaf.range, edits)
  })
  let old_matched = Array::make(self.leaves.length(), false)
  let new_matched : Array[Id?] = Array::make(to.length(), None)
  match_unique_by(
    self.leaves.length(),
    i => ExactLeafKey(self.leaves[i].key, projected[i]),
    to.length(),
    j => ExactLeafKey(to[j].key, to[j].range),
    (i, j) => {
      old_matched[i] = true
      new_matched[j] = Some(self.leaves[i].id)
    },
  )
  match_unique_overlaps(self.leaves, projected, to, old_matched, new_matched)
  materialize_baseline(to, new_matched, allocate)
}

///|
/// The next baseline for `to` when no recorded edits relate it to this baseline
/// (for example across a wholesale source replacement).
///
/// Without ordered `ChangeSet` steps, positions in the baseline say nothing
/// about positions in the new source, so ranges are ignored entirely. A new
/// leaf keeps a prior ID only when its `key` occurs exactly once in the
/// baseline and exactly once in `to`; every other leaf receives a fresh ID
/// from `allocate`, in source order. Repeated keys are ambiguous and never
/// transfer an ID, so a deleted leaf's ID is not inherited by another leaf
/// that shares its key or its old position. A key unique on both sides is
/// treated as the same element, which is only sound when `key` names a
/// semantic identity (such as a setting or binding name); keys that merely
/// classify leaves should use fresh IDs instead.
pub fn[Key : Eq + Hash, Id] IdentityBaseline::rematch_by_unique_key(
  self : IdentityBaseline[Key, Id],
  to~ : ArrayView[LeafSpan[Key]],
  allocate~ : (LeafSpan[Key]) -> Id raise?,
) -> IdentityBaseline[Key, Id] raise? {
  let matched : Array[Id?] = Array::make(to.length(), None)
  match_unique_by(
    self.leaves.length(),
    i => self.leaves[i].key,
    to.length(),
    j => to[j].key,
    (i, j) => matched[j] = Some(self.leaves[i].id),
  )
  materialize_baseline(to, matched, allocate)
}

///|
/// Collision-free string ID allocator seeded from an optional existing baseline.
struct StringIdPool[Key] {
  format : (Key, Int32) -> String
  counters : @hashmap.HashMap[Key, Int32]
  used : @hashset.HashSet[String]
}

///|
pub fn[Key : Eq + Hash] StringIdPool::StringIdPool(
  format~ : (Key, Int32) -> String,
  baseline? : IdentityBaseline[Key, String],
) -> StringIdPool[Key] {
  let counters : @hashmap.HashMap[Key, Int32] = @hashmap.HashMap([])
  let used : @hashset.HashSet[String] = @hashset.HashSet([])
  if baseline is Some(base) {
    for leaf in base.leaves {
      used.insert(leaf.id)
      counters.update_or_default(leaf.key, 1, n => n + 1)
    }
  }
  { format, counters, used, }
}

///|
pub fn[Key : Eq + Hash] StringIdPool::allocate(
  self : StringIdPool[Key],
  leaf : LeafSpan[Key],
) -> String {
  for next = self.counters.get(leaf.key).unwrap_or(0) {
    let candidate = (self.format)(leaf.key, next)
    if self.used.insert_and_check(candidate) {
      self.counters.set(leaf.key, next + 1)
      break candidate
    }
    continue next + 1
  }
}
