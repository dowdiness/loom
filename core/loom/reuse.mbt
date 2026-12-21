///|
/// Shared empty child list for leaf `ReuseMeta` nodes with no reusable children.
let empty_reuse_children : ReadOnlyArray[ReuseMeta?] = []

///|
/// Persistent, offset-independent reuse metadata aligned 1-to-1 by child index
/// with `CstNode::children()`.
///
/// Entries for tokens and subtrees below `reuse_threshold` are `None` (with
/// trailing `None`s omitted), so reused subtrees share their `ReuseMeta` in
/// O(1) without duplicating CST geometry (`offset`, `text_len`, `kind`).
priv struct ReuseMeta {
  scope : ReuseScope?
  lookahead_len : Int32
  token_count : Int32
  has_diagnostics : Bool
  children : ReadOnlyArray[ReuseMeta?]
}

///|
#alias("_[_]")
fn ReuseMeta::get(self : ReuseMeta, index : Int32) -> ReuseMeta? {
  if index >= 0 && index < self.children.length() {
    self.children[index]
  } else {
    None
  }
}

///|
fn ReuseMeta::effective_span_len(self : ReuseMeta, node_len : Int32) -> Int32 {
  if self.lookahead_len > node_len {
    self.lookahead_len
  } else {
    node_len
  }
}

///|
/// A validated subtree candidate matched from the previous revision.
priv struct ReusedSubtree {
  node : @seam.CstNode
  meta : ReuseMeta
  lookahead_end : Int32
}

///|
/// Stack-based builder that constructs a `ReuseMeta` tree in lockstep with CST
/// event lowering, using a single shared child pool instead of per-node arrays.
priv struct ReuseMetaBuilder {
  min_reusable_len : Int32
  child_pool : Array[ReuseMeta?]
  frame_starts : Array[Int32]
  frame_byte_lens : Array[Int32]
}

///|
fn ReuseMetaBuilder::ReuseMetaBuilder(
  reuse_threshold : Int32,
) -> ReuseMetaBuilder {
  let min_reusable_len = if reuse_threshold > 1 { reuse_threshold } else { 1 }
  { min_reusable_len, child_pool: [], frame_starts: [0], frame_byte_lens: [0], }
}

///|
fn ReuseMetaBuilder::open_node(self : ReuseMetaBuilder) -> Unit {
  self.frame_starts.push(self.child_pool.length())
  self.frame_byte_lens.push(0)
}

///|
fn ReuseMetaBuilder::record_token(
  self : ReuseMetaBuilder,
  byte_len : Int32,
) -> Unit {
  self.child_pool.push(None)
  self.add_bytes_to_current_frame(byte_len)
}

///|
fn ReuseMetaBuilder::record_reused_node(
  self : ReuseMetaBuilder,
  meta : ReuseMeta,
  byte_len : Int32,
) -> Unit {
  self.child_pool.push(Some(meta))
  self.add_bytes_to_current_frame(byte_len)
}

///|
fn ReuseMetaBuilder::close_node(
  self : ReuseMetaBuilder,
  scope~ : ReuseScope?,
  lookahead_len~ : Int32,
  token_count~ : Int32,
  has_diagnostics~ : Bool,
) -> Unit {
  guard self.frame_starts.pop() is Some(frame_start) &&
    self.frame_byte_lens.pop() is Some(node_byte_len) else {
    abort("internal invariant violated: ReuseMetaBuilder stack underflow")
  }
  let entry : ReuseMeta? = if node_byte_len >= self.min_reusable_len {
    Some({
      scope,
      lookahead_len,
      token_count,
      has_diagnostics,
      children: self.snapshot_trimmed_children(frame_start),
    })
  } else {
    None
  }
  self.child_pool.truncate(frame_start)
  self.child_pool.push(entry)
  self.add_bytes_to_current_frame(node_byte_len)
}

///|
fn ReuseMetaBuilder::finish_root(
  self : ReuseMetaBuilder,
  total_token_count : Int32,
) -> ReuseMeta {
  {
    scope: None,
    lookahead_len: self.frame_byte_lens[0],
    token_count: total_token_count,
    has_diagnostics: false,
    children: self.snapshot_trimmed_children(0),
  }
}

///|
fn ReuseMetaBuilder::add_bytes_to_current_frame(
  self : ReuseMetaBuilder,
  byte_len : Int32,
) -> Unit {
  if byte_len > 0 {
    let top = self.frame_byte_lens.length() - 1
    self.frame_byte_lens[top] += byte_len
  }
}

///|
fn ReuseMetaBuilder::snapshot_trimmed_children(
  self : ReuseMetaBuilder,
  frame_start : Int32,
) -> ReadOnlyArray[ReuseMeta?] {
  let mut end = self.child_pool.length()
  while end > frame_start && self.child_pool[end - 1] is None {
    end -= 1
  }
  let len = end - frame_start
  if len == 0 {
    empty_reuse_children
  } else {
    ReadOnlyArray::makei(len, fn(offset) {
      self.child_pool[frame_start + offset]
    })
  }
}

///|
/// O(1)-constructed top-down cursor over the previous CST and reuse metadata.
/// Lookups descend along the path to the mapped old offset in O(depth * log B)
/// via a single `@seam.CstNode::child_at` per level and O(1) indexed
/// lookup into `ReuseMeta`.
priv struct ReuseCursor {
  old_root : @seam.CstNode
  old_meta : ReuseMeta
  damage : DamageRange
  mut root_hint_index : Int32
  mut root_hint_offset : Int32
}

///|
fn ReuseCursor::ReuseCursor(
  old_root : @seam.CstNode,
  old_meta : ReuseMeta,
  damage : DamageRange,
) -> ReuseCursor {
  { old_root, old_meta, damage, root_hint_index: 0, root_hint_offset: 0, }
}

///|
/// Locate the root child containing `target_old_start` in O(1) when advancing
/// sequentially across siblings, falling back to `CstNode::child_at`.
fn ReuseCursor::locate_root_child(
  self : ReuseCursor,
  target_old_start : Int32,
) -> @seam.LocatedChild? {
  let children = self.old_root.elements()
  let len = children.length()
  if target_old_start >= self.root_hint_offset && self.root_hint_index < len {
    let mut idx = self.root_hint_index
    let mut off = self.root_hint_offset
    // Check current hinted child and immediate next sibling (skipping zero-width).
    for _ in 0..<2 {
      while idx < len && children[idx].text_len() == 0 {
        idx += 1
      }
      if idx >= len {
        break
      }
      let elem = children[idx]
      let next_off = off + elem.text_len()
      if target_old_start < next_off {
        self.root_hint_index = idx
        self.root_hint_offset = off
        return Some({ element: elem, index: idx, offset: off, })
      }
      idx += 1
      off = next_off
    }
  }
  match self.old_root.child_at(target_old_start) {
    Some(located) => {
      self.root_hint_index = located.index
      self.root_hint_offset = located.offset
      Some(located)
    }
    None => None
  }
}

///|
fn ReuseCursor::match_candidate(
  self : ReuseCursor,
  candidate_node : @seam.CstNode,
  candidate_meta : ReuseMeta,
  candidate_old_start : Int32,
  target_old_start : Int32,
  expected_kind : @seam.RawKind,
  expected_scope : ReuseScope?,
) -> ReusedSubtree? {
  guard candidate_old_start == target_old_start &&
    candidate_node.kind() == expected_kind &&
    !candidate_node.contains_error() &&
    !candidate_meta.has_diagnostics &&
    candidate_meta.scope == expected_scope else {
    return None
  }
  let effective_old_end = candidate_old_start +
    candidate_meta.effective_span_len(candidate_node.text_len())
  guard self.damage.is_old_span_clean(candidate_old_start, effective_old_end) else {
    return None
  }
  Some({
    node: candidate_node,
    meta: candidate_meta,
    lookahead_end: self.damage.shift_clean_old_offset(effective_old_end),
  })
}

///|
fn ReuseCursor::find_reusable(
  self : ReuseCursor,
  new_start : Int32,
  expected_kind : @seam.RawKind,
  expected_scope : ReuseScope?,
) -> ReusedSubtree? {
  guard self.damage.map_new_to_old(new_start) is Some(target_old_start) else {
    return None
  }
  guard self.locate_root_child(target_old_start)
    is Some({ element: Node(root_child), index: root_idx, offset: root_off, }) else {
    return None
  }
  guard self.old_meta[root_idx] is Some(root_child_meta) else { return None }
  for current_node = root_child, current_meta = root_child_meta, current_offset = root_off {
    if self.match_candidate(
        current_node, current_meta, current_offset, target_old_start, expected_kind,
        expected_scope,
      )
      is Some(reused) {
      break Some(reused)
    }
    guard current_node.child_at(target_old_start - current_offset)
      is Some({ element: Node(child_node), index, offset, }) else {
      break None
    }
    guard current_meta[index] is Some(child_meta) else { break None }
    continue child_node, child_meta, current_offset + offset
  }
}
