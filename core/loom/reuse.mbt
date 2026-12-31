///|
/// Persistent, offset-independent reuse metadata aligned 1-to-1 by child index
/// with `CstNode::children()`.
///
/// Entries for tokens and subtrees below `reuse_threshold` are `None` (with
/// trailing `None`s omitted), so reused subtrees share their `ReuseMeta` in
/// O(1) without duplicating CST geometry (`offset`, `text_len`, `kind`).
priv struct ReuseMeta[S, N] {
  state : S
  node_key : N?
  lookahead_len : Int32
  /// Tokens of the language's lexer in this node, or `-1` if it starts or ends in
  /// tokens that were read again. Such a node is not reused.
  token_count : Int32
  /// Whether the parser had any of its text read again.
  relexed : Bool
  depth_check_reach : Int32
  has_diagnostics : Bool
  /// Names that this node or anything inside it asked for.
  asked : NameSet
  children : ReadOnlyArray[ReuseMeta[S, N]?]
}

///|
#alias("_[_]")
fn[S, N] ReuseMeta::get(
  self : ReuseMeta[S, N],
  index : Int32,
) -> ReuseMeta[S, N]? {
  if index >= 0 && index < self.children.length() {
    self.children[index]
  } else {
    None
  }
}

///|
fn[S, N] ReuseMeta::effective_span_len(
  self : ReuseMeta[S, N],
  node_len : Int32,
) -> Int32 {
  if self.lookahead_len > node_len {
    self.lookahead_len
  } else {
    node_len
  }
}

///|
/// A validated subtree candidate matched from the previous revision.
priv struct ReusedSubtree[S, N] {
  node : @seam.CstNode
  meta : ReuseMeta[S, N]
  lookahead_end : Int32
}

///|
/// Stack-based builder that constructs a `ReuseMeta` tree in lockstep with CST
/// event lowering, using a single shared child pool instead of per-node arrays.
priv struct ReuseMetaBuilder[S, N] {
  min_reusable_len : Int32
  child_pool : Array[ReuseMeta[S, N]?]
  frame_starts : Array[Int32]
  frame_byte_lens : Array[Int32]
}

///|
fn[S, N] ReuseMetaBuilder::ReuseMetaBuilder(
  reuse_threshold : Int32,
) -> ReuseMetaBuilder[S, N] {
  let min_reusable_len = if reuse_threshold > 1 { reuse_threshold } else { 1 }
  { min_reusable_len, child_pool: [], frame_starts: [0], frame_byte_lens: [0], }
}

///|
fn[S, N] ReuseMetaBuilder::open_node(self : ReuseMetaBuilder[S, N]) -> Unit {
  self.frame_starts.push(self.child_pool.length())
  self.frame_byte_lens.push(0)
}

///|
fn[S, N] ReuseMetaBuilder::record_token(
  self : ReuseMetaBuilder[S, N],
  byte_len : Int32,
) -> Unit {
  self.child_pool.push(None)
  self.add_bytes_to_current_frame(byte_len)
}

///|
fn[S, N] ReuseMetaBuilder::record_reused_node(
  self : ReuseMetaBuilder[S, N],
  meta : ReuseMeta[S, N],
  byte_len : Int32,
) -> Unit {
  self.child_pool.push(Some(meta))
  self.add_bytes_to_current_frame(byte_len)
}

///|
fn[S, N] ReuseMetaBuilder::close_node(
  self : ReuseMetaBuilder[S, N],
  state~ : S,
  node_key~ : N?,
  lookahead_len~ : Int32,
  token_count~ : Int32,
  relexed~ : Bool,
  depth_check_reach~ : Int32,
  has_diagnostics~ : Bool,
  asked~ : NameSet,
) -> Unit {
  guard self.frame_starts.pop() is Some(frame_start) &&
    self.frame_byte_lens.pop() is Some(node_byte_len) else {
    abort("internal invariant violated: ReuseMetaBuilder stack underflow")
  }
  let entry : ReuseMeta[S, N]? = if node_byte_len >= self.min_reusable_len {
    Some({
      state,
      node_key,
      lookahead_len,
      token_count,
      relexed,
      depth_check_reach,
      has_diagnostics,
      asked,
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
fn[S, N] ReuseMetaBuilder::finish_root(
  self : ReuseMetaBuilder[S, N],
  root_state : S,
  total_token_count : Int32,
) -> ReuseMeta[S, N] {
  {
    state: root_state,
    node_key: None,
    lookahead_len: self.frame_byte_lens[0],
    token_count: total_token_count,
    relexed: false,
    depth_check_reach: 0,
    has_diagnostics: false,
    asked: NameSet::empty(),
    children: self.snapshot_trimmed_children(0),
  }
}

///|
fn[S, N] ReuseMetaBuilder::add_bytes_to_current_frame(
  self : ReuseMetaBuilder[S, N],
  byte_len : Int32,
) -> Unit {
  if byte_len > 0 {
    let top = self.frame_byte_lens.length() - 1
    self.frame_byte_lens[top] += byte_len
  }
}

///|
fn[S, N] ReuseMetaBuilder::snapshot_trimmed_children(
  self : ReuseMetaBuilder[S, N],
  frame_start : Int32,
) -> ReadOnlyArray[ReuseMeta[S, N]?] {
  let mut end = self.child_pool.length()
  while end > frame_start && self.child_pool[end - 1] is None {
    end -= 1
  }
  let len = end - frame_start
  if len == 0 {
    []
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
priv struct ReuseCursor[S, N] {
  old_root : @seam.CstNode
  old_meta : ReuseMeta[S, N]
  damage : DamageRange
  /// Names whose definition appeared or went away since the previous parse.
  changed_names : NameSet
  mut root_hint_index : Int32
  mut root_hint_offset : Int32
}

///|
fn[S, N] ReuseCursor::ReuseCursor(
  old_root : @seam.CstNode,
  old_meta : ReuseMeta[S, N],
  damage : DamageRange,
  changed_names~ : NameSet = NameSet::empty(),
) -> ReuseCursor[S, N] {
  {
    old_root,
    old_meta,
    damage,
    changed_names,
    root_hint_index: 0,
    root_hint_offset: 0,
  }
}

///|
/// Locate the root child containing `target_old_start` in O(1) when advancing
/// sequentially across siblings, falling back to `CstNode::child_at`.
fn[S, N] ReuseCursor::locate_root_child(
  self : ReuseCursor[S, N],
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
fn[S : Eq, N : Eq] ReuseCursor::match_candidate(
  self : ReuseCursor[S, N],
  candidate_node : @seam.CstNode,
  candidate_meta : ReuseMeta[S, N],
  candidate_old_start : Int32,
  target_old_start : Int32,
  expected_kind : @seam.RawKind,
  expected_state : S,
  expected_key : N?,
  current_depth : Int32,
  max_depth : Int32?,
) -> ReusedSubtree[S, N]? {
  guard candidate_old_start == target_old_start &&
    candidate_node.kind() == expected_kind &&
    !candidate_node.contains_error() &&
    !candidate_meta.has_diagnostics &&
    candidate_meta.token_count >= 0 else {
    return None
  }
  if max_depth is Some(limit) &&
    candidate_meta.depth_check_reach > 0 &&
    current_depth + candidate_meta.depth_check_reach > limit {
    return None
  }
  let effective_old_end = candidate_old_start +
    candidate_meta.effective_span_len(candidate_node.text_len())
  guard self.damage.is_old_span_clean(candidate_old_start, effective_old_end) &&
    (
      !candidate_meta.relexed ||
      self.damage.is_lexed_as_before(candidate_old_start, effective_old_end)
    ) &&
    candidate_meta.node_key == expected_key &&
    candidate_meta.state == expected_state &&
    candidate_meta.asked.is_disjoint(self.changed_names) else {
    return None
  }
  Some({
    node: candidate_node,
    meta: candidate_meta,
    lookahead_end: self.damage.shift_clean_old_offset(effective_old_end),
  })
}

///|
fn[S : Eq, N : Eq] ReuseCursor::find_reusable(
  self : ReuseCursor[S, N],
  new_start : Int32,
  expected_kind : @seam.RawKind,
  expected_state : S,
  expected_key : N?,
  current_depth : Int32,
  max_depth : Int32?,
) -> ReusedSubtree[S, N]? {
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
        expected_state, expected_key, current_depth, max_depth,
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
