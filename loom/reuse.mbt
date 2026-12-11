#derive(Eq, Hash)
priv struct NodeLookupKey {
  start : Int
  kind : @seam.RawKind
}

/// Automatically recorded reuse metadata for a parsed node.
priv struct NodeReuseMeta {
  scope : ReuseScope?
  lookahead_end : Int
}

/// Index of candidate reusable subtrees from the previous parse revision.
priv struct ReuseIndex {
  nodes : @hashmap.HashMap[NodeLookupKey, @seam.CstNode]
  meta : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta]
  damage : DamageRange
  reuse_threshold : Int
  old_source : String
  new_source : String
}

fn ReuseIndex::build(
  old_root : @seam.CstNode,
  old_meta : @hashmap.HashMap[NodeLookupKey, NodeReuseMeta],
  damage : DamageRange,
  reuse_threshold : Int,
  old_source : String,
  new_source : String,
) -> ReuseIndex {
  let nodes : @hashmap.HashMap[NodeLookupKey, @seam.CstNode] = @hashmap.HashMap(
    [],
  )
  fn index_node(node : @seam.CstNode, offset : Int) -> Unit {
    let len = node.text_len()
    let end = offset + len
    if len >= reuse_threshold &&
      !node.has_any_error() &&
      damage.is_old_span_clean(offset, end) {
      let key : NodeLookupKey = { start: offset, kind: node.kind() }
      if !nodes.contains(key) {
        nodes.set(key, node)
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
  { nodes, meta: old_meta, damage, reuse_threshold, old_source, new_source }
}

fn ReuseIndex::try_find(
  self : ReuseIndex,
  new_start : Int,
  kind : @seam.RawKind,
  current_scope : ReuseScope?,
) -> (@seam.CstNode, Int)? {
  let old_start = match self.damage.map_new_to_old(new_start) {
    Some(pos) => pos
    None => return None
  }
  let key : NodeLookupKey = { start: old_start, kind }
  let candidate = match self.nodes.get(key) {
    Some(n) => n
    None => return None
  }
  let len = candidate.text_len()
  if len < self.reuse_threshold {
    return None
  }
  let (old_scope, old_lookahead_end) = match self.meta.get(key) {
    Some(m) => (m.scope, m.lookahead_end)
    None => (None, old_start + len)
  }
  let effective_end = if old_lookahead_end > old_start + len {
    old_lookahead_end
  } else {
    old_start + len
  }
  // Both the node span and any lookahead observed while parsing it must be clean.
  if !self.damage.is_old_span_clean(old_start, effective_end) {
    return None
  }
  match (old_scope, current_scope) {
    (None, None) => ()
    (Some(os), Some(cs)) =>
      if os != cs {
        return None
      }
    _ => return None
  }
  if new_start + len > self.new_source.length() ||
    old_start + len > self.old_source.length() {
    return None
  }
  if self.new_source[new_start:new_start + len] !=
    self.old_source[old_start:old_start + len] {
    return None
  }
  let new_lookahead_end = if new_start < self.damage.new_start {
    effective_end
  } else {
    effective_end + self.damage.delta
  }
  Some((candidate, new_lookahead_end))
}
