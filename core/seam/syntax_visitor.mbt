// syntax_visitor.mbt — Positioned traversal over SyntaxNode.

///|
/// Control flow returned by `SyntaxVisitor::enter_node` and
/// `SyntaxVisitor::visit_token`.
///
/// - `Continue`: keep walking (descend into children and call `exit_node`
///   afterward for nodes).
/// - `SkipChildren`: skip this node's subtree and suppress `exit_node`, then
///   continue with following siblings. On leaf tokens, behaves like `Continue`.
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
/// behaves like `Continue`. `exit_node` returns `Unit`.
/// All three hooks provide no-op defaults (`Continue`) so visitors only need
/// to implement the callbacks they care about.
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
/// `CstNode::child_reaching` without allocating out-of-range child `SyntaxNode`
/// views (right-boundary nodes that may hold trailing zero-length elements at
/// `start` are scanned iteratively, materializing parent links only when a
/// zero-length node is actually visited).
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
/// Frame describing trailing zero-length siblings at a right-edge boundary.
#valtype
priv struct TrailingZeroFrame {
  depth : Int32
  children : Array[CstElement]
  first_zero_idx : Int32
}

///|
/// Materialize the `SyntaxNode` chain for `spine[0..=depth]` lazily, only when
/// an in-range zero-length node is actually visited.
fn materialize_spine_node(
  root_parent : SyntaxNode,
  spine : Array[(CstNode, Int32)],
  depth : Int32,
) -> SyntaxNode {
  let mut parent = root_parent
  for i = 0; i <= depth; i = i + 1 {
    let (cst, offset) = spine[i]
    parent = SyntaxNode::with_parent(cst, Some(parent), offset)
  }
  parent
}

///|
/// Iteratively scan a right-boundary-touching subtree (`node_end == target`)
/// for trailing zero-length elements at `target` in source order, without
/// recursing or allocating `SyntaxNode` views for out-of-range ancestors.
///
/// Returns `true` to continue walking, or `false` on `WalkControl::Stop`.
fn[V : SyntaxVisitor] walk_trailing_zero_width(
  root_parent : SyntaxNode,
  start_cst : CstNode,
  start_offset : Int32,
  start : Int32?,
  end : Int32?,
  visitor : V,
) -> Bool {
  let target = start_offset + start_cst.text_len
  let spine : Array[(CstNode, Int32)] = []
  let pending : Array[TrailingZeroFrame] = []
  let mut cur_opt : (CstNode, Int32)? = Some((start_cst, start_offset))
  // Pending frames are popped strictly deepest-first, so walking up from the
  // cached deepest materialized ancestor allocates each spine node at most once.
  let mut cached_parent : SyntaxNode? = None
  let mut cached_depth : Int32 = -1
  for ;; {
    match cur_opt {
      Some((cst, offset)) => {
        let children = cst.children
        let mut first_zero = children.length()
        while first_zero > 0 && children[first_zero - 1].text_len() == 0 {
          first_zero = first_zero - 1
        }
        let depth = spine.length()
        spine.push((cst, offset))
        if first_zero < children.length() {
          pending.push({ depth, children, first_zero_idx: first_zero, })
        }
        cur_opt = if first_zero > 0 {
          match children[first_zero - 1] {
            CstElement::Node(prev) => Some((prev, target - prev.text_len))
            CstElement::Token(_) => None
          }
        } else {
          None
        }
      }
      None =>
        match pending.pop() {
          None => return true
          Some(frame) =>
            for i = frame.first_zero_idx; i < frame.children.length(); i = i + 1 {
              match frame.children[i] {
                CstElement::Token(t) =>
                  if V::visit_token(visitor, SyntaxToken(t, target))
                    is WalkControl::Stop {
                    return false
                  }
                CstElement::Node(zw_child) => {
                  let parent = match cached_parent {
                    Some(p) if cached_depth >= frame.depth => {
                      let mut cur = p
                      while cached_depth > frame.depth {
                        match cur.parent() {
                          Some(next) => cur = next
                          None => break
                        }
                        cached_depth = cached_depth - 1
                      }
                      cached_parent = Some(cur)
                      cur
                    }
                    _ => {
                      let p = materialize_spine_node(
                        root_parent,
                        spine,
                        frame.depth,
                      )
                      cached_parent = Some(p)
                      cached_depth = frame.depth
                      p
                    }
                  }
                  if !walk_node(
                      SyntaxNode::with_parent(zw_child, Some(parent), target),
                      visitor,
                      start,
                      end,
                    ) {
                    return false
                  }
                }
              }
            }
        }
    }
  }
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
            if span_intersects_range(pos, elem_end, start, end) {
              if !walk_node(
                  SyntaxNode::with_parent(child, Some(node), pos),
                  visitor,
                  start,
                  end,
                ) {
                return false
              }
            } else if may_contain_range(child, pos, start, end) {
              if !walk_trailing_zero_width(
                  node, child, pos, start, end, visitor,
                ) {
                return false
              }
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
