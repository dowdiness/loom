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
pub(open) trait SyntaxMutVisitor {
  fn enter_node(Self, SyntaxNode) -> Bool = _
  fn exit_node(Self, SyntaxNode) -> Unit = _
  fn visit_token(Self, SyntaxToken) -> Unit = _
}

///|
impl SyntaxMutVisitor with fn enter_node(_self, _node) {
  true
}

///|
impl SyntaxMutVisitor with fn exit_node(_self, _node) {
  ()
}

///|
impl SyntaxMutVisitor with fn visit_token(_self, _token) {
  ()
}

///|
/// Walk `self` with a mutable positioned visitor.
///
/// The root node is visited first, then direct children in source order.
/// Interior children recurse depth-first; direct tokens call `visit_token`,
/// matching `SyntaxNode::children`, `SyntaxNode::elements`, and related
/// accessors.
pub fn[V : SyntaxMutVisitor] SyntaxNode::accept_visitor(
  self : SyntaxNode,
  visitor : V,
) -> Unit {
  if !V::enter_node(visitor, self) {
    return
  }
  for elem in self.elements() {
    match elem {
      Node(n) => n.accept_visitor(visitor)
      Token(t) => V::visit_token(visitor, t)
    }
  }
  V::exit_node(visitor, self)
}
