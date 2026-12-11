/// Validated source range and semantic key of a projected leaf element.
#derive(Eq, @debug.Debug)
pub struct LeafSpan {
  range : @diagnostic.TextRange
  key : String
}

pub fn LeafSpan::LeafSpan(
  range~ : @diagnostic.TextRange,
  key~ : String,
) -> LeafSpan {
  { range, key }
}

/// Projected leaf paired with its stable identifier.
#derive(Eq, @debug.Debug)
pub struct IdentifiedLeaf[Id] {
  range : @diagnostic.TextRange
  key : String
  id : Id
}

pub fn[Id] IdentifiedLeaf::IdentifiedLeaf(
  range~ : @diagnostic.TextRange,
  key~ : String,
  id~ : Id,
) -> IdentifiedLeaf[Id] {
  { range, key, id }
}

/// Accepted baseline of identified leaves for a source revision.
#derive(Eq, @debug.Debug)
pub struct IdentityBaseline[Id] {
  leaves : ReadOnlyArray[IdentifiedLeaf[Id]]
}

pub fn[Id] IdentityBaseline::IdentityBaseline(
  leaves : ArrayView[IdentifiedLeaf[Id]],
) -> IdentityBaseline[Id] {
  { leaves: ReadOnlyArray::from_iter(leaves.iter()) }
}

pub fn[Id] IdentityBaseline::from_leaves(
  leaves : ArrayView[LeafSpan],
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  let out : Array[IdentifiedLeaf[Id]] = Array(capacity=leaves.length())
  for leaf in leaves {
    out.push(
      IdentifiedLeaf(range=leaf.range, key=leaf.key, id=allocate(leaf)),
    )
  }
  { leaves: ReadOnlyArray::from_array(out) }
}

fn target_source_length(changes : @text_change.ChangeSet) -> Int {
  let mut total = changes.source_length()
  changes.each(fn(ch) {
    match ch {
      ReplaceRange(delete_len~, inserted~, ..) =>
        total += inserted.length() - delete_len
      ReplaceAll(_) => abort("unreachable: ChangeSet rejects ReplaceAll")
    }
  })
  total
}

priv struct ProjectedSpan {
  range : @diagnostic.TextRange
  touched : Bool
}

fn project_offset(
  offset : Int,
  changes : @text_change.ChangeSet,
  bias_end : Bool,
) -> (Int, Bool) {
  let mut delta = 0
  let mut touched = false
  changes.each(fn(ch) {
    match ch {
      ReplaceRange(start~, delete_len~, inserted~) => {
        let old_end = start + delete_len
        let ins_len = inserted.length()
        if old_end < offset || (old_end == offset && !bias_end) {
          delta += ins_len - delete_len
        } else if start < offset ||
          (start == offset && bias_end && delete_len == 0) {
          touched = true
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
  (offset + delta, touched)
}

fn project_range(
  range : @diagnostic.TextRange,
  changes : @text_change.ChangeSet,
  new_len : Int,
) -> ProjectedSpan {
  let (ps, t1) = project_offset(range.start().value(), changes, false)
  let (pe, t2) = project_offset(range.end().value(), changes, true)
  let cs = if ps < 0 { 0 } else if ps > new_len { new_len } else { ps }
  let ce = if pe < cs { cs } else if pe > new_len { new_len } else { pe }
  let projected_range = @diagnostic.TextRange::from_offsets(cs, ce) catch {
    _ => abort("unreachable: ordered non-negative projected range")
  }
  { range: projected_range, touched: t1 || t2 }
}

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

fn abs_int(n : Int) -> Int {
  if n < 0 { -n } else { n }
}

pub fn[Id] IdentityBaseline::realign(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> ReadOnlyArray[IdentifiedLeaf[Id]] {
  let old_n = self.leaves.length()
  let new_n = leaves.length()
  let new_len = target_source_length(changes)
  let projected : Array[ProjectedSpan] = Array(capacity=old_n)
  for old in self.leaves {
    projected.push(project_range(old.range, changes, new_len))
  }
  let used : Array[Bool] = Array::make(old_n, false)
  let matched : Array[Id?] = Array::make(new_n, None)

  // Pass 1: exact projected range + key match.
  for j = 0; j < new_n; j = j + 1 {
    let leaf = leaves[j]
    for i = 0; i < old_n; i = i + 1 {
      if !used[i] &&
        self.leaves[i].key == leaf.key &&
        projected[i].range == leaf.range {
        used[i] = true
        matched[j] = Some(self.leaves[i].id)
        break
      }
    }
  }

  // Pass 2: same-key overlapping projected range (e.g., edited in place).
  for j = 0; j < new_n; j = j + 1 {
    if matched[j] is Some(_) {
      continue
    }
    let leaf = leaves[j]
    let mut best_idx : Int? = None
    let mut best_dist = 0
    for i = 0; i < old_n; i = i + 1 {
      if !used[i] &&
        self.leaves[i].key == leaf.key &&
        (ranges_overlap(projected[i].range, leaf.range) || projected[i].touched) {
        let dist = abs_int(
            projected[i].range.start().value() - leaf.range.start().value(),
          ) +
          abs_int(projected[i].range.end().value() - leaf.range.end().value())
        match best_idx {
          None => {
            best_idx = Some(i)
            best_dist = dist
          }
          Some(_) =>
            if dist < best_dist {
              best_idx = Some(i)
              best_dist = dist
            }
        }
      }
    }
    match best_idx {
      Some(i) => {
        used[i] = true
        matched[j] = Some(self.leaves[i].id)
      }
      None => ()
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

pub fn[Id] IdentityBaseline::advance(
  self : IdentityBaseline[Id],
  leaves : ArrayView[LeafSpan],
  changes : @text_change.ChangeSet,
  allocate~ : (LeafSpan) -> Id,
) -> IdentityBaseline[Id] {
  let next_leaves = self.realign(leaves, changes, allocate~)
  { leaves: next_leaves }
}

/// Collision-free string ID allocator seeded from an optional existing baseline.
pub struct StringIdPool {
  priv format : (String, Int) -> String
  priv counters : @hashmap.HashMap[String, Int]
  priv used : @hashmap.HashMap[String, Bool]
}

pub fn StringIdPool::StringIdPool(
  format~ : (String, Int) -> String,
  baseline? : IdentityBaseline[String],
) -> StringIdPool {
  let counters : @hashmap.HashMap[String, Int] = @hashmap.HashMap([])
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
  { format, counters, used }
}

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
