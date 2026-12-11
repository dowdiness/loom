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
  let out : Array[IdentifiedLeaf[Id]] = Array(capacity=leaves.length())
  for leaf in leaves {
    out.push(IdentifiedLeaf(range=leaf.range, key=leaf.key, id=allocate(leaf)))
  }
  { leaves: ReadOnlyArray::from_array(out), }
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
pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]] {
  let old_n = self.leaves.length()
  let new_n = leaves.length()
  let new_len = changes.result_length()
  let projected : Array[@diagnostic.TextRange] = Array(capacity=old_n)
  for old in self.leaves {
    projected.push(project_range(old.range, changes, new_len))
  }
  let used : Array[Bool] = Array::make(old_n, false)
  let matched : Array[Id?] = Array::make(new_n, None)

  // Pass 1: exact projected range + key match in O(old_n + new_n).
  // Push old indices in reverse so pop() consumes matches in ascending index order.
  let exact_buckets : @hashmap.HashMap[ExactLeafKey, Array[Int32]] = @hashmap.HashMap([],
  )
  for i = old_n - 1; i >= 0; i = i - 1 {
    let r = projected[i]
    let k : ExactLeafKey = {
      key: self.leaves[i].key,
      start: r.start().value(),
      end: r.end().value(),
    }
    match exact_buckets.get(k) {
      Some(bucket) => bucket.push(i)
      None => exact_buckets.set(k, [i])
    }
  }
  for j = 0; j < new_n; j = j + 1 {
    let leaf = leaves[j]
    let k : ExactLeafKey = {
      key: leaf.key,
      start: leaf.range.start().value(),
      end: leaf.range.end().value(),
    }
    match exact_buckets.get(k) {
      Some(bucket) =>
        match bucket.pop() {
          Some(i) => {
            used[i] = true
            matched[j] = Some(self.leaves[i].id)
          }
          None => ()
        }
      None => ()
    }
  }

  // Pass 2: unique 1-to-1 same-key overlapping projected range via per-key sweep.
  // Ambiguous overlaps (such as reordered or duplicated same-key siblings) reallocate.
  let old_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for i = 0; i < old_n; i = i + 1 {
    if !used[i] {
      let key = self.leaves[i].key
      match old_by_key.get(key) {
        Some(arr) => arr.push(i)
        None => old_by_key.set(key, [i])
      }
    }
  }
  let new_by_key : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  for j = 0; j < new_n; j = j + 1 {
    if matched[j] is None {
      let key = leaves[j].key
      if old_by_key.contains(key) {
        match new_by_key.get(key) {
          Some(arr) => arr.push(j)
          None => new_by_key.set(key, [j])
        }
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
      compare_range_bounds(leaves[a].range, leaves[b].range)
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
      let new_range = leaves[j].range
      let b_start = new_range.start().value()
      let b_end = new_range.end().value()
      while left < olds.length() && prefix_max_end[left] < b_start {
        left += 1
      }
      let mut k = left
      while k < olds.length() {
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
        k += 1
      }
    }
  })
  for j = 0; j < new_n; j = j + 1 {
    if matched[j] is None && new_cand_count[j] == 1 {
      let i = new_cand_old[j]
      if !used[i] && old_cand_count[i] == 1 {
        used[i] = true
        matched[j] = Some(self.leaves[i].id)
      }
    }
  }

  // Pass 3: allocate fresh IDs for truly new leaves.
  let out : Array[IdentifiedLeaf[Id]] = Array(capacity=new_n)
  for j = 0; j < new_n; j = j + 1 {
    let leaf = leaves[j]
    let id = match matched[j] {
      Some(existing) => existing
      None => allocate(leaf)
    }
    out.push(IdentifiedLeaf(range=leaf.range, key=leaf.key, id~))
  }
  ReadOnlyArray::from_array(out)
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
  let leaves : Array[LeafSpan] = Array(capacity=items.length())
  for item in items {
    leaves.push(to_leaf(item))
  }
  let identified = self.realign(leaves[:], changes, allocate~)
  let out : Array[StableItem] = Array(capacity=items.length())
  for i = 0; i < items.length(); i = i + 1 {
    out.push(attach_id(items[i], identified[i].id))
  }
  ReadOnlyArray::from_array(out)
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
  priv used : @hashmap.HashMap[String, Bool]
}

///|
pub fn StringIdPool::StringIdPool(
  format~ : (String, Int32) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool {
  let counters : @hashmap.HashMap[String, Int32] = @hashmap.HashMap([])
  let used : @hashmap.HashMap[String, Bool] = @hashmap.HashMap([])
  match baseline {
    Some(base) =>
      for leaf in base.leaves {
        used.set(leaf.id, true)
        let prev = counters.get(leaf.key).unwrap_or(0)
        counters.set(leaf.key, prev + 1)
      }
    None => ()
  }
  { format, counters, used, }
}

///|
pub fn StringIdPool::allocate(self : StringIdPool, leaf : LeafSpan) -> String {
  let mut next = self.counters.get(leaf.key).unwrap_or(0)
  while true {
    let candidate = (self.format)(leaf.key, next)
    next += 1
    if !self.used.contains(candidate) {
      self.counters.set(leaf.key, next)
      self.used.set(candidate, true)
      return candidate
    }
  }
  abort("unreachable")
}
