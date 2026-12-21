///|
/// Validated source range and semantic key of a projected leaf element.
#derive(Eq, @debug.Debug)
pub struct LeafSpan {
  range : @diagnostic.TextRange
  key : String
}

///|
pub fn LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : String,
) -> LeafSpan {
  { range, key, }
}

///|
/// Projected leaf paired with its stable identifier.
#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Id] {
  range : @diagnostic.TextRange
  key : String
  id : Id
}

///|
pub fn[Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : String,
  id~ : Id,
) -> IdentifiedLeaf[Id] {
  { range, key, id, }
}

///|
/// Accepted baseline of identified leaves for a source revision.
#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Id]]
}

///|
pub fn[Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Id]],
) -> IdentityBaseline[Id] {
  { leaves: ReadOnlyArray::from_iter(leaves.iter()), }
}

///|
pub fn[Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  let out = ReadOnlyArray::makei(leaves.length(), i => {
    let leaf = leaves[i]
    IdentifiedLeaf(range=leaf.range, key=leaf.key, id=allocate(leaf))
  })
  { leaves: out, }
}

///|
fn project_range(
  range : @diagnostic.TextRange,
  changes : @text_change.ChangeSet,
) -> @diagnostic.TextRange {
  let s = range.start.value
  let e = range.end.value
  let (ps, pe) = try! changes.project_range(s, e)
  // When a non-empty range falls inside a normalized replacement and collapses
  // under the default inward bias, re-project outward so Pass 2 can still
  // recover a unique same-key leaf whose whole text one step rewrote (e.g.
  // replacing "alpha" with "omega" in a single edit).
  let (ps, pe) = if ps == pe && s < e {
    try! changes.project_range(s, e, start_bias=Before, end_bias=After)
  } else {
    (ps, pe)
  }
  try! @diagnostic.TextRange::from_offsets(ps, pe)
}

///|
fn project_range_steps(
  range : @diagnostic.TextRange,
  steps : ArrayView[@text_change.ChangeSet],
) -> @diagnostic.TextRange {
  let mut cur = range
  for step in steps {
    if !step.is_empty() {
      cur = project_range(cur, step)
    }
  }
  cur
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
priv struct ExactLeafKey {
  key : String
  start : Int32
  end : Int32
}

///|
fn ExactLeafKey::ExactLeafKey(
  key : String,
  range : @diagnostic.TextRange,
) -> ExactLeafKey {
  { key, start: range.start.value, end: range.end.value, }
}

///|
/// Overlap-matching state for a leaf during Pass 2, making sentinel indices
/// and inconsistent count/index pairs unrepresentable.
priv enum MatchCandidate {
  Unmatched
  Unique(Int32)
  Ambiguous
}

///|
fn MatchCandidate::record(
  self : MatchCandidate,
  index : Int32,
) -> MatchCandidate {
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
  let s = a.start.value.compare(b.start.value)
  if s != 0 {
    s
  } else {
    a.end.value.compare(b.end.value)
  }
}

///|
priv struct RealignState[Id] {
  old_leaves : ReadOnlyArray[IdentifiedLeaf[Id]]
  projected : Array[@diagnostic.TextRange]
  new_leaves : ArrayView[LeafSpan]
  used : Array[Bool]
  matched : Array[Id?]
}

///|
/// Pass 1: unique 1-to-1 exact projected range + key match in O(old_n + new_n).
/// Ambiguous collisions (multiple old or new leaves sharing the same key and
/// projected range, such as collapsed replacements) are left unmatched so
/// Pass 2 rejects them and Pass 3 allocates fresh IDs instead of silently
/// transferring a deleted leaf's ID.
fn[Id] RealignState::match_exact_leaves(self : RealignState[Id]) -> Unit {
  let old_by_key : @hashmap.HashMap[ExactLeafKey, MatchCandidate] = @hashmap.HashMap([],
  )
  for i, leaf in self.old_leaves {
    let key = ExactLeafKey(leaf.key, self.projected[i])
    let next = old_by_key.get(key).unwrap_or(Unmatched).record(i)
    old_by_key.set(key, next)
  }
  let new_by_key : @hashmap.HashMap[ExactLeafKey, MatchCandidate] = @hashmap.HashMap([],
  )
  for j, leaf in self.new_leaves {
    let key = ExactLeafKey(leaf.key, leaf.range)
    if old_by_key.contains(key) {
      let next = new_by_key.get(key).unwrap_or(Unmatched).record(j)
      new_by_key.set(key, next)
    }
  }
  new_by_key.each((key, new_cand) => {
    if new_cand is Unique(j) && old_by_key.get(key) is Some(Unique(i)) {
      self.used[i] = true
      self.matched[j] = Some(self.old_leaves[i].id)
    }
  })
}

///|
/// Pass 2: unique 1-to-1 same-key overlapping projected range via per-key sweep.
/// Ambiguous overlaps (such as reordered or duplicated same-key siblings) are
/// left unmatched so Pass 3 allocates fresh IDs.
fn[Id] RealignState::match_unique_overlaps(self : RealignState[Id]) -> Unit {
  let old_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for i, leaf in self.old_leaves {
    if !self.used[i] {
      old_by_key.get_or_init(leaf.key, () => []).push(i)
    }
  }
  let new_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for j, leaf in self.new_leaves {
    if self.matched[j] is None && old_by_key.contains(leaf.key) {
      new_by_key.get_or_init(leaf.key, () => []).push(j)
    }
  }
  let old_cands : Array[MatchCandidate] = Array::make(
    self.old_leaves.length(),
    Unmatched,
  )
  let new_cands : Array[MatchCandidate] = Array::make(
    self.new_leaves.length(),
    Unmatched,
  )
  new_by_key.each((key, news) => {
    guard old_by_key.get(key) is Some(olds) else { return }
    olds.sort_by((a, b) => {
      compare_range_bounds(self.projected[a], self.projected[b])
    })
    news.sort_by((a, b) => {
      compare_range_bounds(self.new_leaves[a].range, self.new_leaves[b].range)
    })
    let prefix_max_end : Array[Int32] = Array(capacity=olds.length())
    let mut cur_max = -1
    for i in olds {
      let e = self.projected[i].end.value
      if e > cur_max {
        cur_max = e
      }
      prefix_max_end.push(cur_max)
    }
    let mut left = 0
    for j in news {
      let new_range = self.new_leaves[j].range
      let b_start = new_range.start.value
      let b_end = new_range.end.value
      while left < olds.length() && prefix_max_end[left] < b_start {
        left += 1
      }
      for k in left..<olds.length() {
        let old_idx = olds[k]
        let old_range = self.projected[old_idx]
        if old_range.start.value > b_end {
          break
        }
        if ranges_overlap(old_range, new_range) {
          old_cands[old_idx] = old_cands[old_idx].record(j)
          new_cands[j] = new_cands[j].record(old_idx)
        }
      }
    }
  })
  for j, cand in new_cands {
    if cand is Unique(i) && old_cands[i] is Unique(_) {
      self.used[i] = true
      self.matched[j] = Some(self.old_leaves[i].id)
    }
  }
}

///|
/// Realign against an ordered sequence of `ChangeSet` transitions, projecting
/// each leaf range step-by-step so intermediate positions lost by `compose()`
/// remain distinguishable.
pub fn[Id] IdentityBaseline::realign_steps(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  steps : ArrayView[@text_change.ChangeSet],
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]] {
  let old_n = self.leaves.length()
  let new_n = leaves.length()
  let projected = if steps.is_empty() {
    Array::makei(old_n, i => self.leaves[i].range)
  } else {
    Array::makei(old_n, i => project_range_steps(self.leaves[i].range, steps))
  }
  let state : RealignState[Id] = {
    old_leaves: self.leaves,
    projected,
    new_leaves: leaves,
    used: Array::make(old_n, false),
    matched: Array::make(new_n, None),
  }
  state.match_exact_leaves()
  state.match_unique_overlaps()
  // Pass 3: allocate fresh IDs for truly new leaves.
  ReadOnlyArray::makei(new_n, j => {
    let leaf = leaves[j]
    let id = state.matched[j].unwrap_or_else(() => allocate(leaf))
    IdentifiedLeaf(range=leaf.range, key=leaf.key, id~)
  })
}

///|
pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]] {
  if changes.is_empty() {
    self.realign_steps(leaves, [], allocate~)
  } else {
    self.realign_steps(leaves, [changes][:], allocate~)
  }
}

///|
pub fn[Item, Id, StableItem] IdentityBaseline::realign_items(
  self : IdentityBaseline[Id],
  items : ArrayView[Item],
  changes : @text_change.ChangeSet,
  to_leaf~ : (Item) -> LeafSpan,
  attach_id~ : (Item, Id) -> StableItem,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[StableItem] {
  let leaves = Array::makei(items.length(), i => to_leaf(items[i]))
  let identified = self.realign(leaves[:], changes, allocate~)
  ReadOnlyArray::makei(items.length(), i => {
    attach_id(items[i], identified[i].id)
  })
}

///|
/// Advance the baseline by projecting each leaf range step-by-step across an
/// ordered sequence of `ChangeSet` transitions.
pub fn[Id] IdentityBaseline::advance_steps(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  steps : ArrayView[@text_change.ChangeSet],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  { leaves: self.realign_steps(leaves, steps, allocate~), }
}

///|
pub fn[Id] IdentityBaseline::advance(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  let next_leaves = self.realign(leaves, changes, allocate~)
  { leaves: next_leaves, }
}

///|
/// Advance the baseline when no transition history relates it to `leaves`
/// (for example across a wholesale source replacement).
///
/// Without ordered `ChangeSet` steps, positions in the baseline say nothing
/// about positions in the new source, so ranges are ignored entirely. A new
/// leaf keeps a prior ID only when its `key` occurs exactly once in the
/// baseline and exactly once in `leaves`; every other leaf receives a fresh ID
/// from `allocate`, in source order. Repeated keys are ambiguous and never
/// transfer an ID, so a deleted leaf's ID is not inherited by another leaf
/// that shares its key or its old position. A key unique on both sides is
/// treated as the same element, which is only sound when `key` names a
/// semantic identity (such as a setting or binding name); keys that merely
/// classify leaves should use fresh IDs instead.
pub fn[Id] IdentityBaseline::advance_by_unique_key(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  let old_by_key : @hashmap.HashMap[String, MatchCandidate] = @hashmap.HashMap([])
  for i, leaf in self.leaves {
    old_by_key.set(
      leaf.key,
      old_by_key.get(leaf.key).unwrap_or(Unmatched).record(i),
    )
  }
  let new_by_key : @hashmap.HashMap[String, MatchCandidate] = @hashmap.HashMap([])
  for j, leaf in leaves {
    new_by_key.set(
      leaf.key,
      new_by_key.get(leaf.key).unwrap_or(Unmatched).record(j),
    )
  }
  let next_leaves = ReadOnlyArray::makei(leaves.length(), j => {
    let leaf = leaves[j]
    let id = if new_by_key.get(leaf.key) is Some(Unique(_)) &&
      old_by_key.get(leaf.key) is Some(Unique(i)) {
      self.leaves[i].id
    } else {
      allocate(leaf)
    }
    IdentifiedLeaf(range=leaf.range, key=leaf.key, id~)
  })
  { leaves: next_leaves, }
}

///|
/// Collision-free string ID allocator seeded from an optional existing baseline.
struct StringIdPool {
  format : (String, Int32) -> String
  counters : @hashmap.HashMap[String, Int32]
  used : @hashset.HashSet[String]
}

///|
pub fn StringIdPool::StringIdPool(
  format~ : (String, Int32) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool {
  let counters : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([])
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
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String {
  for next = self.counters.get(leaf.key).unwrap_or(0) {
    let candidate = (self.format)(leaf.key, next)
    if self.used.insert_and_check(candidate) {
      self.counters.set(leaf.key, next + 1)
      break candidate
    }
    continue next + 1
  }
}
