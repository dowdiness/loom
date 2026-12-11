///|
/// Child pointer inside a persistent reuse metadata tree.
/// Offsets and lengths are relative to the parent node, so reused
/// subtrees share their `MetaNode` in O(1) with zero descendant copying.
/// `cst_slot` is the direct index into the parent `CstNode::children()`
/// (either the child itself or the enclosing `@seam.repeat_group_kind` root),
/// and `slot_rel_offset` is that slot's offset relative to the parent.
priv struct MetaChild {
  rel_offset : Int32
  text_len : Int32
  kind : @seam.RawKind
  cst_slot : Int32
  slot_rel_offset : Int32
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
/// Lookups descend along the path to `old_start` in O(depth * log(branching)):
/// direct children resolve in O(1) via `cst_slot`, and children inside a
/// balanced `@seam.repeat_group_kind` subtree resolve in O(log_8(run_len)).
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
/// Descends through a balanced `@seam.repeat_group_kind` subtree (branching <= 8)
/// in O(log_8(run_len)) to locate the exact logical child node.
fn find_in_repeat_group(
  group : @seam.CstNode,
  group_rel_offset : Int32,
  target_rel_offset : Int32,
  target_len : Int32,
  target_kind : @seam.RawKind,
) -> @seam.CstNode? {
  let target_end = target_rel_offset + target_len
  let mut cur = group
  let mut cur_rel = group_rel_offset
  while true {
    let mut next_hop : (@seam.CstNode, Int32)? = None
    let mut off = cur_rel
    for elem in cur.children() {
      let elem_len = match elem {
        Node(n) => n.text_len()
        Token(t) => t.text_len()
      }
      let elem_end = off + elem_len
      match elem {
        Node(n) =>
          if n.kind() == @seam.repeat_group_kind {
            if off <= target_rel_offset && target_end <= elem_end {
              next_hop = Some((n, off))
              break
            }
          } else if off == target_rel_offset &&
            elem_len == target_len &&
            n.kind() == target_kind {
            return Some(n)
          }
        Token(_) => ()
      }
      off = elem_end
    }
    match next_hop {
      Some((next_node, next_off)) => {
        cur = next_node
        cur_rel = next_off
      }
      None => return None
    }
  }
  None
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
    if old_start >= child_end && !(child_len == 0 && child_start == old_start) {
      return None
    }
    let slot_children = cur_cst.children()
    if child.cst_slot < 0 || child.cst_slot >= slot_children.length() {
      return None
    }
    let child_cst = match slot_children[child.cst_slot] {
      Node(n) =>
        if n.kind() == @seam.repeat_group_kind {
          match
            find_in_repeat_group(
              n,
              child.slot_rel_offset,
              child.rel_offset,
              child_len,
              child.kind,
            ) {
            Some(found) => found
            None => return None
          }
        } else if child.slot_rel_offset == child.rel_offset &&
          n.text_len() == child_len &&
          n.kind() == child.kind {
          n
        } else {
          return None
        }
      Token(_) => return None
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
