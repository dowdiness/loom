///|
/// Child pointer inside a persistent reuse metadata tree.
/// Offsets and lengths are relative to the parent node, so reused
/// subtrees share their `MetaNode` in O(1) with zero descendant copying.
priv struct MetaChild {
  rel_offset : Int32
  text_len : Int32
  kind : @seam.RawKind
  meta : MetaNode
}

///|
/// Persistent, offset-independent reuse metadata mirroring the CST node structure.
priv struct MetaNode {
  scope : ReuseScope?
  lookahead_len : Int32
  token_count : Int32
  children : ReadOnlyArray[MetaChild]
}

///|
fn MetaNode::empty() -> MetaNode {
  { scope: None, lookahead_len: 0, token_count: 0, children: [], }
}

///|
/// O(1)-constructed top-down cursor over the previous CST and metadata tree.
/// Lookups descend along the path to `old_start` in O(depth * log(branching))
/// via `MetaNode` binary search and `@seam.CstNode::child_node_at_offset`.
priv struct ReuseCursor {
  old_root : @seam.CstNode
  old_meta : MetaNode
  damage : DamageRange
  reuse_threshold : Int32
}

///|
fn ReuseCursor::new(
  old_root : @seam.CstNode,
  old_meta : MetaNode,
  damage : DamageRange,
  reuse_threshold : Int32,
) -> ReuseCursor {
  { old_root, old_meta, damage, reuse_threshold, }
}

///|
/// Returns the largest index `i` in `children` with `children[i].rel_offset <= target`,
/// or `None` if all children start strictly after `target`.
fn find_child_index(
  children : ReadOnlyArray[MetaChild],
  target : Int32,
) -> Int32? {
  let len = children.length()
  if len == 0 || children[0].rel_offset > target {
    return None
  }
  let mut lo = 0
  let mut hi = len
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if children[mid].rel_offset <= target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  Some(lo - 1)
}

///|
fn ReuseCursor::try_find(
  self : ReuseCursor,
  new_start : Int32,
  kind : @seam.RawKind,
  current_scope : ReuseScope?,
) -> (@seam.CstNode, MetaNode, Int32)? {
  let old_start = match self.damage.map_new_to_old(new_start) {
    Some(pos) => pos
    None => return None
  }
  let mut cur_cst = self.old_root
  let mut cur_meta = self.old_meta
  let mut cur_offset = 0
  while true {
    let local_target = old_start - cur_offset
    let idx = match find_child_index(cur_meta.children, local_target) {
      Some(i) => i
      None => return None
    }
    let child = cur_meta.children[idx]
    let child_start = cur_offset + child.rel_offset
    let child_len = child.text_len
    let child_end = child_start + child_len
    if child_len == 0 || old_start >= child_end {
      return None
    }
    let child_cst = match cur_cst.child_node_at_offset(child.rel_offset) {
      Some((n, found_rel)) if found_rel == child.rel_offset &&
        n.text_len() == child_len &&
        n.kind() == child.kind => n
      _ => return None
    }
    if child_start == old_start &&
      child.kind == kind &&
      child_len >= self.reuse_threshold &&
      !child_cst.has_any_error() &&
      child.meta.scope == current_scope {
      let eff_len = if child.meta.lookahead_len > child_len {
        child.meta.lookahead_len
      } else {
        child_len
      }
      let effective_end = child_start + eff_len
      if self.damage.is_old_span_clean(child_start, effective_end) {
        let new_lookahead_end = if new_start < self.damage.new_start {
          effective_end
        } else {
          effective_end + self.damage.delta
        }
        return Some((child_cst, child.meta, new_lookahead_end))
      }
    }
    cur_cst = child_cst
    cur_meta = child.meta
    cur_offset = child_start
  }
  None
}
