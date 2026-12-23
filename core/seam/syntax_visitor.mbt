// syntax_visitor.mbt — Positioned traversal over SyntaxNode.

///|
/// Mutable visitor for positioned syntax trees.
///
/// Traversal is source-order over the direct children of each node, matching
/// `SyntaxNode::elements`, so callbacks receive `SyntaxNode` and
/// `SyntaxToken` values in source order.
///
/// `enter_node` runs before visible children. Return `false` to skip that
/// node's subtree; skipped nodes do not receive `exit_node`.
/// All three hooks provide no-op defaults (`enter_node` returns `true`) so
/// visitors only need to implement the callbacks they care about.
pub(open) trait SyntaxVisitor {
  fn enter_node(Self, SyntaxNode) -> Bool = _
  fn exit_node(Self, SyntaxNode) -> Unit = _
  fn visit_token(Self, SyntaxToken) -> Unit = _
}

///|
impl SyntaxVisitor with fn enter_node(_self, _node) {
  true
}

///|
impl SyntaxVisitor with fn exit_node(_self, _node) {
  ()
}

///|
impl SyntaxVisitor with fn visit_token(_self, _token) {
  ()
}

///|
/// Walk `self` with a mutable positioned visitor.
///
/// The root node is visited first, then direct children in source order.
/// Interior children recurse depth-first; direct tokens call `visit_token`,
/// matching `SyntaxNode::children`, `SyntaxNode::elements`, and related
/// accessors.
pub fn[V : SyntaxVisitor] SyntaxNode::walk(
  self : SyntaxNode,
  visitor : V,
) -> Unit {
  if !V::enter_node(visitor, self) {
    return
  }
  for elem in self.elements() {
    match elem {
      Node(n) => n.walk(visitor)
      Token(t) => V::visit_token(visitor, t)
    }
  }
  V::exit_node(visitor, self)
}

///|
/// Walk nodes and tokens in `self` that intersect the half-open UTF-16 range
/// `[start, end)` with a mutable positioned visitor.
///
/// Subtrees outside `[start, end)` are skipped in O(log B) per level without
/// allocating child `SyntaxNode` views. `enter_node` returning `false` skips
/// that node's subtree and suppresses `exit_node`, matching `SyntaxNode::walk`.
///
/// - Empty or inverted ranges (`start >= end`) invoke no callbacks.
/// - Non-empty elements intersect when `elem.start() < end && elem.end() > start`
///   (boundary-touching elements are excluded).
/// - Zero-length elements (`elem.start() == elem.end() == p`) intersect when
///   `start <= p && p < end`.
pub fn[V : SyntaxVisitor] SyntaxNode::walk_range(
  self : SyntaxNode,
  start~ : Int32,
  end~ : Int32,
  visitor : V,
) -> Unit {
  guard start < end &&
    span_intersects_range(self.start(), self.end(), start, end) else {
    return
  }
  walk_node_in_range(self, start, end, visitor)
}

///|
fn[V : SyntaxVisitor] walk_node_in_range(
  node : SyntaxNode,
  start : Int32,
  end : Int32,
  visitor : V,
) -> Unit {
  if !V::enter_node(visitor, node) {
    return
  }
  let local_start = if start <= node.offset { 0 } else { start - node.offset }
  match node.cst.child_reaching(local_start) {
    Some((first_idx, rel_offset)) => {
      let children = node.cst.children
      let mut pos = node.offset + rel_offset
      for i = first_idx; i < children.length() && pos < end; i = i + 1 {
        let elem = children[i]
        let elem_end = pos + elem.text_len()
        match elem {
          CstElement::Node(child) if span_intersects_range(
              pos, elem_end, start, end,
            ) =>
            walk_node_in_range(
              SyntaxNode::with_parent(child, Some(node), pos),
              start,
              end,
              visitor,
            )
          CstElement::Token(t) if span_intersects_range(
              pos, elem_end, start, end,
            ) => V::visit_token(visitor, SyntaxToken(t, pos))
          _ => ()
        }
        pos = elem_end
      }
    }
    None => ()
  }
  V::exit_node(visitor, node)
}
