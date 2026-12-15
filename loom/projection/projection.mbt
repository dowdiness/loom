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
  let out = ReadOnlyArray::makei(leaves.length(), fn(i) {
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
  changes.each(fn(ch) {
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
fn exact_leaf_key(key : String, range : @diagnostic.TextRange) -> ExactLeafKey {
  { key, start: range.start().value(), end: range.end().value(), }
}

///|
fn[K : Eq + Hash, V] push_bucket(
  map : @hashmap.HashMap[K, Array[V]],
  key : K,
  value : V,
) -> Unit {
  match map.get(key) {
    Some(bucket) => bucket.push(value)
    None => map.set(key, [value])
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
/// Pass 1: exact projected range + key match in O(old_n + new_n).
/// Old indices are pushed in reverse so `pop()` consumes matches in ascending
/// index order.
fn[Id] match_exact_leaves(
  old_leaves : ReadOnlyArray[IdentifiedLeaf[Id]],
  projected : Array[@diagnostic.TextRange],
  new_leaves : ArrayView[LeafSpan],
  used : Array[Bool],
  matched : Array[Id?],
) -> Unit {
  let buckets : @hashmap.HashMap[ExactLeafKey, Array[Int32]] = @hashmap.HashMap([],
  )
  for i = old_leaves.length() - 1; i >= 0; i = i - 1 {
    push_bucket(buckets, exact_leaf_key(old_leaves[i].key, projected[i]), i)
  }
  for j = 0; j < new_leaves.length(); j = j + 1 {
    let leaf = new_leaves[j]
    if buckets.get(exact_leaf_key(leaf.key, leaf.range)) is Some(bucket) &&
      bucket.pop() is Some(i) {
      used[i] = true
      matched[j] = Some(old_leaves[i].id)
    }
  }
}

///|
/// Pass 2: unique 1-to-1 same-key overlapping projected range via per-key sweep.
/// Ambiguous overlaps (such as reordered or duplicated same-key siblings) are
/// left unmatched so Pass 3 allocates fresh IDs.
fn[Id] match_unique_overlaps(
  old_leaves : ReadOnlyArray[IdentifiedLeaf[Id]],
  projected : Array[@diagnostic.TextRange],
  new_leaves : ArrayView[LeafSpan],
  used : Array[Bool],
  matched : Array[Id?],
) -> Unit {
  let old_n = old_leaves.length()
  let new_n = new_leaves.length()
  let old_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for i = 0; i < old_n; i = i + 1 {
    if !used[i] {
      push_bucket(old_by_key, old_leaves[i].key, i)
    }
  }
  let new_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for j = 0; j < new_n; j = j + 1 {
    if matched[j] is None {
      let key = new_leaves[j].key
      if old_by_key.contains(key) {
        push_bucket(new_by_key, key, j)
      }
    }
  }
  let old_cand_count : Array[Int32] = Array::make(old_n, 0)
  let new_cand_count : Array[Int32] = Array::make(new_n, 0)
  let new_cand_old : Array[Int32] = Array::make(new_n, -1)
  new_by_key.each(fn(key, news) {
    guard old_by_key.get(key) is Some(olds) else { return }
    olds.sort_by(fn(a, b) { compare_range_bounds(projected[a], projected[b]) })
    news.sort_by(fn(a, b) {
      compare_range_bounds(new_leaves[a].range, new_leaves[b].range)
    })
    let prefix_max_end : Array[Int32] = Array(capacity=olds.length())
    let mut cur_max = -1
    for i in olds {
      let e = projected[i].end().value()
      if e > cur_max {
        cur_max = e
      }
      prefix_max_end.push(cur_max)
    }
    let mut left = 0
    for j in news {
      let new_range = new_leaves[j].range
      let b_start = new_range.start().value()
      let b_end = new_range.end().value()
      while left < olds.length() && prefix_max_end[left] < b_start {
        left += 1
      }
      for k = left; k < olds.length(); k = k + 1 {
        let old_idx = olds[k]
        let old_range = projected[old_idx]
        if old_range.start().value() > b_end {
          break
        }
        if ranges_overlap(old_range, new_range) {
          old_cand_count[old_idx] += 1
          new_cand_count[j] += 1
          new_cand_old[j] = old_idx
        }
      }
    }
  })
  for j = 0; j < new_n; j = j + 1 {
    if matched[j] is None && new_cand_count[j] == 1 {
      let i = new_cand_old[j]
      if !used[i] && old_cand_count[i] == 1 {
        used[i] = true
        matched[j] = Some(old_leaves[i].id)
      }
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
  let projected = Array::makei(old_n, fn(i) {
    project_range(self.leaves[i].range, changes, new_len)
  })
  let used : Array[Bool] = Array::make(old_n, false)
  let matched : Array[Id?] = Array::make(new_n, None)
  match_exact_leaves(self.leaves, projected, leaves, used, matched)
  match_unique_overlaps(self.leaves, projected, leaves, used, matched)
  // Pass 3: allocate fresh IDs for truly new leaves.
  ReadOnlyArray::makei(new_n, fn(j) {
    let leaf = leaves[j]
    let id = match matched[j] {
      Some(existing) => existing
      None => allocate(leaf)
    }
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
  let leaves = Array::makei(items.length(), fn(i) { to_leaf(items[i]) })
  let identified = self.realign(leaves[:], changes, allocate~)
  ReadOnlyArray::makei(items.length(), fn(i) {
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
      let prev = counters.get(leaf.key).unwrap_or(0)
      counters.set(leaf.key, prev + 1)
    }
  }
  { format, counters, used, }
}

///|
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String {
  for next = self.counters.get(leaf.key).unwrap_or(0) {
    let candidate = (self.format)(leaf.key, next)
    if !self.used.contains(candidate) {
      self.counters.set(leaf.key, next + 1)
      self.used.insert(candidate)
      break candidate
    }
    continue next + 1
  }
}
