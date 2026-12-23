// syntax_visitor.mbt — Positioned traversal over SyntaxNode.

///|
/// Control flow returned by `SyntaxVisitor::enter_node`.
///
/// - `Continue`: descend into this node's children and call `exit_node`
///   afterward.
/// - `SkipChildren`: skip this node's subtree and suppress `exit_node`, then
///   continue with following siblings.
/// - `Stop`: terminate the entire walk immediately without visiting remaining
///   children, siblings, or pending `exit_node` callbacks.
#derive(Eq, Debug)
pub(all) enum WalkControl {
  Continue
  SkipChildren
  Stop
}

///|
/// Mutable visitor for positioned syntax trees.
///
/// Traversal is source-order over the direct children of each node, matching
/// `SyntaxNode::elements`, so callbacks receive `SyntaxNode` and
/// `SyntaxToken` values in source order.
///
/// `enter_node` and `visit_token` return a `WalkControl` directive
/// (`Continue`, `SkipChildren`, or `Stop`). On leaf tokens, `SkipChildren`
/// behaves like `Continue`.
/// All three hooks provide no-op defaults (`Continue`) so
/// visitors only need to implement the callbacks they care about.
pub(open) trait SyntaxVisitor {
  fn enter_node(Self, SyntaxNode) -> WalkControl = _
  fn exit_node(Self, SyntaxNode) -> Unit = _
  fn visit_token(Self, SyntaxToken) -> WalkControl = _
}

///|
impl SyntaxVisitor with fn enter_node(_self, _node) {
  WalkControl::Continue
}

///|
impl SyntaxVisitor with fn exit_node(_self, _node) {
  ()
}

///|
impl SyntaxVisitor with fn visit_token(_self, _token) {
  WalkControl::Continue
}

///|
/// Walk `self` with a mutable positioned visitor, optionally pruned to the
/// half-open UTF-16 range `[start, end)`.
///
/// Subtrees outside `[start, end)` are skipped in `O(log B)` per level via
/// `CstNode::child_reaching` without allocating child `SyntaxNode` views.
///
/// - Omitting `start` or `end` leaves that side unbounded; omitting both walks
///   the entire subtree.
/// - Empty or inverted ranges (`start >= end`) invoke no callbacks.
/// - Non-empty elements intersect when `elem.end() > start` and
///   `elem.start() < end` (boundary-touching elements are excluded).
/// - Zero-length elements (`start == end == p`) intersect when `start <= p < end`.
pub fn[V : SyntaxVisitor] SyntaxNode::walk(
  self : SyntaxNode,
  visitor : V,
  start? : Int32,
  end? : Int32,
) -> Unit {
  guard !is_empty_range(start, end) &&
    may_contain_range(self.cst, self.offset, start, end) else {
    return
  }
  ignore(walk_node(self, visitor, start, end))
}

///|
/// Returns `true` to keep walking, `false` once `WalkControl::Stop` is returned.
fn[V : SyntaxVisitor] walk_node(
  node : SyntaxNode,
  visitor : V,
  start : Int32?,
  end : Int32?,
) -> Bool {
  let visit_self = span_intersects_range(node.start(), node.end(), start, end)
  if visit_self {
    match V::enter_node(visitor, node) {
      WalkControl::SkipChildren => return true
      WalkControl::Stop => return false
      WalkControl::Continue => ()
    }
  }
  match first_child_in_range(node.cst, node.offset, start) {
    Some((first_idx, first_offset)) => {
      let children = node.cst.children
      let mut pos = first_offset
      for i = first_idx; i < children.length(); i = i + 1 {
        match end {
          Some(e) if pos >= e => break
          _ => ()
        }
        let elem = children[i]
        let elem_end = pos + elem.text_len()
        match elem {
          CstElement::Node(child) =>
            if may_contain_range(child, pos, start, end) &&
              !walk_node(
                SyntaxNode::with_parent(child, Some(node), pos),
                visitor,
                start,
                end,
              ) {
              return false
            }
          CstElement::Token(t) =>
            if span_intersects_range(pos, elem_end, start, end) &&
              V::visit_token(visitor, SyntaxToken(t, pos)) is WalkControl::Stop {
              return false
            }
        }
        pos = elem_end
      }
    }
    None => ()
  }
  if visit_self {
    V::exit_node(visitor, node)
  }
  true
}
