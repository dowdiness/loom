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
  for element in self.elements() {
    match element {
      Node(node) => node.walk(visitor)
      Token(token) => V::visit_token(visitor, token)
    }
  }
  V::exit_node(visitor, self)
}
