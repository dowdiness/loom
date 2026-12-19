// cst_traverse.mbt — Traversal methods for CstElement.
//
// Three orthogonal operations:
//   - `iter`: lazy depth-first pre-order stream for inspection, search, and early exit
//   - `transform`: bottom-up structural reduction (`CstElement -> R`)
//   - `map`: bottom-up structure-preserving rewrite (`CstElement -> CstElement`)

///|
/// Bottom-up structure-preserving transformation.
///
/// Leaves are mapped by `on_token`; interior nodes by `on_node` which
/// receives the node's kind and an `Array[R]` of already-transformed children.
pub fn[R] CstElement::transform(
  self : CstElement,
  on_token~ : (CstToken) -> R raise?,
  on_node~ : (RawKind, Array[R]) -> R raise?,
) -> R raise? {
  match self {
    Token(token) => on_token(token)
    Node(node) => {
      let results = Array(capacity=node.children.length())
      for child in node.children {
        results.push(child.transform(on_token~, on_node~))
      }
      on_node(node.kind, results)
    }
  }
}

///|
fn push_children_reversed(
  stack : Array[CstElement],
  children : Array[CstElement],
) -> Unit {
  let mut i = children.length() - 1
  while i >= 0 {
    stack.push(children[i])
    i = i - 1
  }
}

///|
/// Depth-first pre-order iterator over all elements in the tree.
///
/// Uses an explicit stack. Suitable for stdlib composition
/// (`.filter`, `.find_first`, `.take`, etc.) and `for` loops with early exit.
pub fn CstElement::iter(self : CstElement) -> Iter[CstElement] {
  let stack : Array[CstElement] = [self]
  Iter(() => {
    if stack.is_empty() {
      return None
    }
    // Safety: is_empty() check above guarantees stack is non-empty.
    let current = stack.unsafe_pop()
    match current {
      Node(node) => push_children_reversed(stack, node.children)
      Token(_) => ()
    }
    Some(current)
  })
}

///|
/// Bottom-up structure-preserving map: transforms a `CstElement` into
/// another `CstElement`.
///
/// Children are recursively mapped first, then `f` is applied to the
/// reconstructed element. Node reconstruction preserves the receiver's
/// metadata policy. Returning a node from another metadata domain raises
/// `SyntaxPolicyError::PolicyMismatch`, including when the callback replaces
/// the mapped root.
pub fn CstElement::rewrite(
  self : CstElement,
  f : (CstElement) -> CstElement,
) -> CstElement raise SyntaxPolicyError {
  match self {
    Token(_) => f(self)
    Node(node) => {
      let new_children = Array(capacity=node.children.length())
      for child in node.children {
        new_children.push(child.rewrite(f))
      }
      let mapped = f(
        CstElement::Node(
          CstNode::new_owned(node.kind, new_children, policy=node.policy),
        ),
      )
      match mapped {
        Node(mapped_node) if !policy_equal(mapped_node.policy, node.policy) =>
          raise SyntaxPolicyError::PolicyMismatch
        _ => mapped
      }
    }
  }
}
