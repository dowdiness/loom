#derive(Eq, Hash)
priv struct NodeLookupKey {
  start : Int
  kind : @seam.RawKind
}

/// Automatically recorded reuse metadata for a parsed node.
priv struct NodeReuseMeta {
  scope : ReuseScope?
  lookahead_end : Int
  token_count : Int
}

/// Pre-validated reusable subtree entry from the previous parse revision.
priv struct ReusableNode {
  node : @seam.CstNode
  scope : ReuseScope?
  effective_end : Int
  token_count : Int
}

/// O(1) index of pre-validated reusable subtrees from the previous parse revision.
priv struct ReuseIndex {
  entries : @hashmap.HashMap[NodeLookupKey, ReusableNode]
  old_meta : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta]
  damage : DamageRange
}

fn ReuseIndex::build(
  old_root : @seam.CstNode,
  old_meta : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta],
  damage : DamageRange,
  reuse_threshold : Int,
) -> ReuseIndex {
  let entries : @hashmap.HashMap[NodeLookupKey, ReusableNode] = @hashmap.HashMap(
    [],
  )
  fn index_node(node : @seam.CstNode, offset : Int) -> Unit {
    let len = node.text_len()
    let end = offset + len
    if len >= reuse_threshold && !node.has_any_error() {
      let key : NodeLookupKey = { start: offset, kind: node.kind() }
      match old_meta.get(key) {
        Some(meta) => {
          let effective_end = if meta.lookahead_end > end {
            meta.lookahead_end
          } else {
            end
          }
          if damage.is_old_span_clean(offset, effective_end) &&
            !entries.contains(key) {
            entries.set(key, { node, scope: meta.scope, effective_end, token_count: meta.token_count })
          }
        }
        None => ()
      }
    }
    let mut child_offset = offset
    for elem in node.children() {
      match elem {
        Node(child) => {
          index_node(child, child_offset)
          child_offset += child.text_len()
        }
        Token(tok) => child_offset += tok.text_len()
      }
    }
  }
  let mut child_offset = 0
  for elem in old_root.children() {
    match elem {
      Node(child) => {
        index_node(child, child_offset)
        child_offset += child.text_len()
      }
      Token(tok) => child_offset += tok.text_len()
    }
  }
  { entries, old_meta, damage }
}

fn ReuseIndex::try_find(
  self : ReuseIndex,
  new_start : Int,
  kind : @seam.RawKind,
  current_scope : ReuseScope?,
) -> (@seam.CstNode, Int, Int, Int)? {
  let old_start = match self.damage.map_new_to_old(new_start) {
    Some(pos) => pos
    None => return None
  }
  let entry = match self.entries.get({ start: old_start, kind }) {
    Some(e) => e
    None => return None
  }
  match (entry.scope, current_scope) {
    (None, None) => ()
    (Some(os), Some(cs)) =>
      if os != cs {
        return None
      }
    _ => return None
  }
  let new_lookahead_end = if new_start < self.damage.new_start {
    entry.effective_end
  } else {
    entry.effective_end + self.damage.delta
  }
  Some((entry.node, old_start, new_lookahead_end, entry.token_count))
}

/// Propagates shifted reuse metadata for descendants of a reused subtree so
/// future edits inside this subtree retain accurate scopes and lookahead bounds.
fn ReuseIndex::copy_descendant_meta(
  self : ReuseIndex,
  node : @seam.CstNode,
  old_start : Int,
  new_start : Int,
  target : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta],
) -> Unit {
  let shift = new_start - old_start
  fn walk(n : @seam.CstNode, old_offset : Int) -> Unit {
    let mut child_old = old_offset
    for elem in n.children() {
      match elem {
        Node(child) => {
          let old_key : NodeLookupKey = { start: child_old, kind: child.kind() }
          match self.old_meta.get(old_key) {
            Some(meta) =>
              target.set(
                { start: child_old + shift, kind: child.kind() },
                {
                  scope: meta.scope,
                  lookahead_end: meta.lookahead_end + shift,
                  token_count: meta.token_count,
                },
              )
            None => ()
          }
          walk(child, child_old)
          child_old += child.text_len()
        }
        Token(tok) => child_old += tok.text_len()
      }
    }
  }
  walk(node, old_start)
}
