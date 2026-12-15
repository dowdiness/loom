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
fn project_offset(
  offset : Int32,
  changes : @text_change.ChangeSet,
  bias_end : Bool,
) -> Int32 {
  let mut delta = 0
  changes.each(ch => {
    match ch {
      ReplaceRange(start~, delete_len~, inserted~) => {
        let old_end = start + delete_len
        let ins_len = inserted.length()
        if old_end < offset || (old_end == offset && !bias_end) {
          delta += ins_len - delete_len
        } else if start < offset ||
          (start == offset && bias_end && delete_len == 0) {
          if bias_end {
            delta += start + ins_len - offset
          } else {
            delta += start - offset
          }
        }
      }
      ReplaceAll(_) => abort("unreachable: ChangeSet rejects ReplaceAll")
    }
  })
  offset + delta
}

///|
fn project_range(
  range : @diagnostic.TextRange,
  changes : @text_change.ChangeSet,
  new_len : Int32,
) -> @diagnostic.TextRange {
  let ps = project_offset(range.start().value(), changes, false)
  let pe = project_offset(range.end().value(), changes, true)
  if ps < 0 || pe < ps || pe > new_len {
    abort("internal invariant violated: projected range out of bounds")
  }
  @diagnostic.TextRange::from_offsets(ps, pe) catch {
    _ => abort("unreachable: validated projected range")
  }
}

///|
fn ranges_overlap(a : @diagnostic.TextRange, b : @diagnostic.TextRange) -> Bool {
  let a_start = a.start().value()
  let a_end = a.end().value()
  let b_start = b.start().value()
  let b_end = b.end().value()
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
  { key, start: range.start().value(), end: range.end().value(), }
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
  let s = a.start().value().compare(b.start().value())
  if s != 0 {
    s
  } else {
    a.end().value().compare(b.end().value())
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
/// Pass 1: exact projected range + key match in O(old_n + new_n).
/// Old indices are pushed in reverse so `pop()` consumes matches in ascending
/// index order.
fn[Id] RealignState::match_exact_leaves(self : RealignState[Id]) -> Unit {
  let buckets : @hashmap.HashMap[ExactLeafKey, Array[Int32]] = @hashmap.HashMap([],
  )
  for i = self.old_leaves.length() - 1; i >= 0; i = i - 1 {
    buckets
    .get_or_init(ExactLeafKey(self.old_leaves[i].key, self.projected[i]), () => {
      []
    })
    .push(i)
  }
  for j, leaf in self.new_leaves {
    if buckets.get(ExactLeafKey(leaf.key, leaf.range)) is Some(bucket) &&
      bucket.pop() is Some(i) {
      self.used[i] = true
      self.matched[j] = Some(self.old_leaves[i].id)
    }
  }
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
      let e = self.projected[i].end().value()
      if e > cur_max {
        cur_max = e
      }
      prefix_max_end.push(cur_max)
    }
    let mut left = 0
    for j in news {
      let new_range = self.new_leaves[j].range
      let b_start = new_range.start().value()
      let b_end = new_range.end().value()
      while left < olds.length() && prefix_max_end[left] < b_start {
        left += 1
      }
      for k in left..<olds.length() {
        let old_idx = olds[k]
        let old_range = self.projected[old_idx]
        if old_range.start().value() > b_end {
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
pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]] {
  let old_n = self.leaves.length()
  let new_n = leaves.length()
  let new_len = changes.result_length()
  let state : RealignState[Id] = {
    old_leaves: self.leaves,
    projected: Array::makei(old_n, i => {
      project_range(self.leaves[i].range, changes, new_len)
    }),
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
/// Collision-free string ID allocator seeded from an optional existing baseline.
pub struct StringIdPool {
  priv format : (String, Int32) -> String
  priv counters : @hashmap.HashMap[String, Int32]
  priv used : @hashset.HashSet[String]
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
