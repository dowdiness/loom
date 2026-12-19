// cst_traverse.mbt — Traversal methods for CstElement.
//
// Two tiers (see docs/performance/2026-03-30-cst-traversal-tiers.md):
//   1. Closure methods: transform, fold, transform_fold, each, iter, map (~1.0–1.35x)
//   2. Hand-written: parameterized queries like token_count (~1.0x always)

///|
/// Bottom-up structure-preserving transformation.
///
/// Leaves are mapped by `on_token`; interior nodes by `on_node` which
/// receives the node's kind and an `Array[R]` of already-transformed children.
pub fn[R] CstElement::transform(
  self : CstElement,
  on_token : (CstToken) -> R raise?,
  on_node : (RawKind, Array[R]) -> R raise?,
) -> R raise? {
  match self {
    Token(token) => on_token(token)
    Node(node) => {
      let results = Array(capacity=node.children.length())
      for child in node.children {
        results.push(child.transform(on_token, on_node))
      }
      on_node(node.kind, results)
    }
  }
}

///|
/// Monoid catamorphism — folds leaf results with `combine` without
/// allocating an intermediate `Array[R]`.
///
/// **Warning:** `empty` is shared by reference. Use only value-type
/// accumulators (Int, String). For Array collection, use `transform` instead.
///
/// **Performance:** Closures that capture outer variables (e.g., a
/// `trivia_kinds` for filtering) incur ~2x overhead from upvalue access.
/// For parameterized hot-path folds, prefer hand-written methods like
/// `CstElement::token_count`.
pub fn[R] CstElement::fold(
  self : CstElement,
  on_token : (CstToken) -> R raise?,
  combine : (R, R) -> R raise?,
  empty : R,
) -> R raise? {
  match self {
    Token(token) => on_token(token)
    Node(node) =>
      for child in node.children; acc = empty {
        continue combine(acc, child.fold(on_token, combine, empty))
      } nobreak {
        acc
      }
  }
}

///|
/// Fused transform+fold: avoids `Array[R]` allocation.
///
/// Like `transform`, processes children bottom-up. Instead of collecting
/// into an Array, folds inline: `on_child(kind, accumulator, child_result)`.
pub fn[R] CstElement::transform_fold(
  self : CstElement,
  on_token : (CstToken) -> R raise?,
  init : (RawKind) -> R raise?,
  on_child : (RawKind, R, R) -> R raise?,
) -> R raise? {
  match self {
    Token(token) => on_token(token)
    Node(node) =>
      for child in node.children; acc = init(node.kind) {
        continue on_child(
            node.kind,
            acc,
            child.transform_fold(on_token, init, on_child),
          )
      } nobreak {
        acc
      }
  }
}

///|
/// Callback-based depth-first pre-order traversal.
///
/// Equivalent to consuming `self.iter()`. Calls `f` for every element in the
/// tree. Returns `true` if traversal completed, or `false` if `f` returned
/// `false` to request early termination.
pub fn CstElement::each(
  self : CstElement,
  f : (CstElement) -> Bool raise?,
) -> Bool raise? {
  for elem in self.iter() {
    if !f(elem) {
      return false
    }
  }
  true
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
/// (`.filter`, `.find_first`, `.take`, etc.).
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
/// `CstMetadataError::PolicyMismatch`, including when the callback replaces
/// the mapped root.
pub fn CstElement::map(
  self : CstElement,
  f : (CstElement) -> CstElement,
) -> CstElement raise CstMetadataError {
  match self {
    Token(_) => f(self)
    Node(node) => {
      let new_children = Array(capacity=node.children.length())
      for child in node.children {
        new_children.push(child.map(f))
      }
      let mapped = f(
        CstElement::Node(
          CstNode::new_owned(node.kind, new_children, policy=node.policy),
        ),
      )
      match mapped {
        Node(mapped_node) if !policy_equal(mapped_node.policy, node.policy) =>
          raise CstMetadataError::PolicyMismatch
        _ => mapped
      }
    }
  }
}

// ── Hand-written parameterized queries ────────────────────────────────
// Parameterized folds (needing runtime arguments like trivia_kind) incur
// ~2x overhead from captured upvalues in closure fold. Hand-written
// recursion avoids that overhead.

///|
/// Count non-trivia leaf tokens in the subtree.
///
/// Use this when the tree wasn't built with `trivia_kinds` (otherwise
/// prefer the cached `CstNode.token_count` field which is O(1)).
pub fn CstElement::token_count(
  self : CstElement,
  trivia_kinds : ArrayView[RawKind],
) -> Int32 {
  match self {
    Token(t) => if trivia_kinds.contains(t.kind) { 0 } else { 1 }
    Node({ children, .. }) =>
      for child in children; acc = 0 {
        continue acc + child.token_count(trivia_kinds)
      } nobreak {
        acc
      }
  }
}
