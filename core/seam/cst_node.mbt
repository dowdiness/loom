///|
/// An interior node in the CST.
///
/// ## Invariants
///
/// - `children` is frozen after construction. Mutating it externally
///   invalidates the cached `text_len`, `hash`, and `token_count` fields,
///   which are all computed once in `CstNode::new` and never recomputed.
///   Treat `children` as a read-only sequence.
///
/// - `hash` is a private cached collection hash derived from the metadata
///   policy, `kind`, error state, and every child. Its numeric value is not a
///   persistent fingerprint. The `Eq` impl uses it only as a fast rejection
///   path.
///
/// - `text_len` is the total UTF-16 code-unit length of all leaf token text
///   under this node, computed as the sum of `child.text_len()` at construction time.
///
/// - `token_count` is the non-trivia leaf token count (see field doc below).

///|
/// Minimum direct child count above which `CstNode` caches a cumulative
/// child-end offset array for O(log B) binary-search lookup.
/// Nodes with at most this many direct children use linear scan with zero
/// extra heap allocation.
const CHILD_OFFSET_INDEX_THRESHOLD : Int32 = 8

///|
#derive(Debug(ignore=[SyntaxPolicy]))
struct CstNode {
  kind : RawKind
  children : Array[CstElement]
  text_len : Int32
  hash : Int32
  /// Non-trivia leaf token count. Equals the number of leaf tokens whose kind
  /// is not classified as trivia by this node's metadata policy.
  /// Used by the incremental parser to advance `position` (whitespace-free
  /// token index) without an O(subtree) traversal on every reuse.
  token_count : Int32
  /// True if this node or any descendant has an error or incomplete kind.
  /// Computed at construction time from the policy's role-distinct error and
  /// incomplete kinds.
  /// Used by the incremental parser to skip O(subtree) error span collection
  /// for healthy reused nodes.
  contains_error : Bool
  policy : SyntaxPolicy
  /// Cumulative exclusive end offsets for `children`, populated only when
  /// `children.length() > CHILD_OFFSET_INDEX_THRESHOLD`.
  /// `child_ends[i]` equals the sum of `children[0..=i].text_len()`.
  child_ends : FixedArray[Int32]?
  /// True when every descendant token is detached from larger source buffers
  /// (synthetic zero-width or backed by an exact-length canonical string),
  /// allowing O(1) structural-sharing reuse without retaining old documents.
  detached : Bool
}

///|
/// Create a CstNode.
///
/// The child array is copied before it is retained. Every node child must use
/// an equivalent metadata policy. Defaults to `SyntaxPolicy()`
/// when `policy` is omitted.
pub fn[K : ToRawKind] CstNode::CstNode(
  kind : K,
  children : ArrayView[CstElement],
  policy~ : SyntaxPolicy = SyntaxPolicy(),
) -> CstNode raise SyntaxPolicyError {
  CstNode::from_children(kind.to_raw(), children.to_owned(), policy~)
}

///|
/// Build a `CstNode` from a package-owned child array whose child nodes are
/// already proven to share `policy`.
fn CstNode::from_trusted_children(
  kind : RawKind,
  children : Array[CstElement],
  policy~ : SyntaxPolicy,
) -> CstNode {
  let RawKind(raw_kind) = kind
  let is_empty_policy = physical_equal(policy, empty_policy)
  let child_count = children.length()
  let child_ends : FixedArray[Int32]? = if child_count >
    CHILD_OFFSET_INDEX_THRESHOLD {
    Some(FixedArray::make(child_count, 0))
  } else {
    None
  }
  let mut text_len = 0
  let mut hash = combine_hash(policy.semantic_hash, raw_kind)
  let mut token_count = 0
  let mut detached = true
  let mut contains_error = if is_empty_policy {
    false
  } else {
    policy.is_error_or_incomplete(kind)
  }
  for i, child in children {
    text_len = text_len + child.text_len()
    match child_ends {
      Some(ends) => ends[i] = text_len
      None => ()
    }
    hash = combine_hash(hash, element_hash(child))
    match child {
      Token(token) => {
        if detached && !token.is_detached() {
          detached = false
        }
        if is_empty_policy || !policy.is_trivia(token.kind) {
          token_count = token_count + 1
        }
        if !is_empty_policy &&
          !contains_error &&
          policy.is_error_or_incomplete(token.kind) {
          contains_error = true
        }
      }
      Node(node) => {
        if detached && !node.detached {
          detached = false
        }
        token_count = token_count + node.token_count
        if !contains_error && node.contains_error {
          contains_error = true
        }
      }
    }
  }
  let final_hash = if contains_error { combine_hash(hash, 1) } else { hash }
  {
    kind,
    children,
    text_len,
    hash: final_hash,
    token_count,
    contains_error,
    policy,
    child_ends,
    detached,
  }
}

///|
/// Construct from a package-owned child array, validating that every child
/// node uses an equivalent metadata policy.
fn CstNode::from_children(
  kind : RawKind,
  children : Array[CstElement],
  policy~ : SyntaxPolicy,
) -> CstNode raise SyntaxPolicyError {
  for child in children {
    match child {
      Node(node) =>
        if node.policy != policy {
          raise SyntaxPolicyError::PolicyMismatch
        }
      Token(_) => ()
    }
  }
  CstNode::from_trusted_children(kind, children, policy~)
}

///|
/// Variant-tagged child hash, aligned with `CstElement::Hash`.
/// Reduces cross-variant collisions: a Token and Node with identical raw
/// hashes will not produce the same contribution to the parent's cached hash.
fn element_hash(element : CstElement) -> Int32 {
  match element {
    Token(token) => combine_hash(1, token.hash)
    Node(node) => combine_hash(2, node.hash)
  }
}

///|
/// Language-agnostic node kind.
pub fn CstNode::kind(self : CstNode) -> RawKind {
  self.kind
}

///|
/// Total UTF-16 code-unit length of this node's token text.
pub fn CstNode::text_len(self : CstNode) -> Int32 {
  self.text_len
}

///|
/// Number of non-trivia leaf tokens under this node.
pub fn CstNode::token_count(self : CstNode) -> Int32 {
  self.token_count
}

///|
/// Whether this node contains an error or incomplete signal.
pub fn CstNode::contains_error(self : CstNode) -> Bool {
  self.contains_error
}

///|
/// Return the metadata policy associated with this node.
pub fn CstNode::policy(self : CstNode) -> SyntaxPolicy {
  self.policy
}

///|
/// All direct elements (interior nodes and leaf tokens) in source order.
pub fn CstNode::elements(self : CstNode) -> ArrayView[CstElement] {
  self.children[:]
}

///|
/// Direct interior child nodes in source order (leaf tokens are skipped).
pub fn CstNode::children(self : CstNode) -> Iter[CstNode] {
  self.children
  .iter()
  .filter_map(fn(element) {
    match element {
      Node(node) => Some(node)
      Token(_) => None
    }
  })
}

///|
/// First direct interior child node, or `None` if this node has no child nodes.
pub fn CstNode::first_child(self : CstNode) -> CstNode? {
  self.nth_child(0)
}

///|
/// Return the `n`-th direct interior child node (0-indexed, leaf tokens skipped),
/// or `None` if `n < 0` or out of bounds.
pub fn CstNode::nth_child(self : CstNode, n : Int32) -> CstNode? {
  if n < 0 {
    return None
  }
  let mut child_index = 0
  for element in self.children {
    match element {
      Node(child) => {
        if child_index == n {
          return Some(child)
        }
        child_index += 1
      }
      Token(_) => ()
    }
  }
  None
}

///|
/// Direct leaf tokens in source order (child nodes are skipped).
pub fn CstNode::tokens(self : CstNode) -> Iter[CstToken] {
  self.children
  .iter()
  .filter_map(fn(element) {
    match element {
      Token(token) => Some(token)
      Node(_) => None
    }
  })
}

///|
/// First direct interior child node whose kind matches `kind`.
pub fn[K : ToRawKind] CstNode::child(self : CstNode, kind : K) -> CstNode? {
  let target_kind = kind.to_raw()
  for element in self.children {
    match element {
      Node(node) if node.kind == target_kind => return Some(node)
      _ => ()
    }
  }
  None
}

///|
/// Direct interior child nodes whose kind matches `kind`, in source order.
pub fn[K : ToRawKind] CstNode::children_of(
  self : CstNode,
  kind : K,
) -> Iter[CstNode] {
  let target_kind = kind.to_raw()
  self.children
  .iter()
  .filter_map(fn(element) {
    match element {
      Node(node) if node.kind == target_kind => Some(node)
      _ => None
    }
  })
}

///|
/// First direct leaf token whose kind matches `kind`.
pub fn[K : ToRawKind] CstNode::token(self : CstNode, kind : K) -> CstToken? {
  let target_kind = kind.to_raw()
  for element in self.children {
    match element {
      Token(token) if token.kind == target_kind => return Some(token)
      _ => ()
    }
  }
  None
}

///|
/// Direct leaf tokens whose kind matches `kind`, in source order.
pub fn[K : ToRawKind] CstNode::tokens_of(
  self : CstNode,
  kind : K,
) -> Iter[CstToken] {
  let target_kind = kind.to_raw()
  self.children
  .iter()
  .filter_map(fn(element) {
    match element {
      Token(token) if token.kind == target_kind => Some(token)
      _ => None
    }
  })
}

///|
/// Lazy iterator over every leaf token in this subtree, in source order
/// (trivia included).
pub fn CstNode::all_tokens(self : CstNode) -> Iter[CstToken] {
  let stack : Array[CstElement] = []
  for i = self.children.length() - 1; i >= 0; i = i - 1 {
    stack.push(self.children[i])
  }
  Iter(() => {
    for ;; {
      match stack.pop() {
        None => return None
        Some(CstElement::Token(token)) => return Some(token)
        Some(CstElement::Node(node)) =>
          for i = node.children.length() - 1; i >= 0; i = i - 1 {
            stack.push(node.children[i])
          }
      }
    }
  })
}

///|
/// Covered source text of this node: the concatenation of every leaf token's
/// text in this subtree, in source order (trivia included).
pub fn CstNode::text(self : CstNode) -> String {
  let buffer = StringBuilder()
  for token in self.all_tokens() {
    buffer.write_stringview(token.text())
  }
  buffer.to_string()
}

///|
/// Smallest index `i` in `ends` with `ends[i] >= target`, or `ends.length()`.
fn first_end_at_least(ends : FixedArray[Int32], target : Int32) -> Int32 {
  let mut low = 0
  let mut high = ends.length()
  while low < high {
    let mid = low + (high - low) / 2
    if ends[mid] < target {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
/// Return `(index, start_offset)` of the first direct child whose exclusive
/// end offset satisfies `end >= local_offset` (lower bound on `child_ends`).
/// Used by closed-span boundary queries such as `SyntaxNode::token_at`.
fn CstNode::child_reaching(
  self : CstNode,
  local_offset : Int32,
) -> (Int32, Int32)? {
  match self.child_ends {
    Some(ends) => {
      let index = first_end_at_least(ends, local_offset)
      if index < self.children.length() {
        let start = if index == 0 { 0 } else { ends[index - 1] }
        Some((index, start))
      } else {
        None
      }
    }
    None => {
      let mut child_offset = 0
      for index, child in self.children {
        let child_end = child_offset + child.text_len()
        if child_end >= local_offset {
          return Some((index, child_offset))
        }
        child_offset = child_end
      }
      None
    }
  }
}

///|
/// A direct child located within a `CstNode`, pairing the child element with
/// its position in `CstNode::children()` and its UTF-16 offset relative to the
/// parent node.
#valtype
#derive(Eq, Debug)
pub(all) struct LocatedChild {
  element : CstElement
  index : Int32
  offset : Int32
}

///|
/// Locate the direct child whose half-open relative span
/// `[child.offset, child.offset + child.element.text_len())` contains `offset`.
///
/// Returns `None` when `offset` is outside `[0, self.text_len())`.
/// Zero-width children have empty half-open spans and are skipped automatically.
///
/// Runs in `O(log B)` via `child_ends` binary search for nodes with more than
/// 8 children, and `O(1)` linear scan for smaller nodes.
pub fn CstNode::child_at(self : CstNode, offset : Int32) -> LocatedChild? {
  guard offset >= 0 && offset < self.text_len else { return None }
  match self.child_ends {
    Some(ends) => {
      // offset < self.text_len guarantees offset + 1 does not overflow,
      // and `ends[i] > offset` is equivalent to `ends[i] >= offset + 1`.
      let index = first_end_at_least(ends, offset + 1)
      if index < self.children.length() {
        let start = if index == 0 { 0 } else { ends[index - 1] }
        Some({ element: self.children[index], index, offset: start, })
      } else {
        None
      }
    }
    None => {
      let mut child_offset = 0
      for index, element in self.children {
        let child_end = child_offset + element.text_len()
        if child_end > offset {
          return Some({ element, index, offset: child_offset, })
        }
        child_offset = child_end
      }
      None
    }
  }
}

///|
/// Two `CstNode`s are equal iff they have semantically equivalent metadata
/// policies, the same `kind`, and pairwise-equal children. The cached hash is
/// compared first as a rejection path; a hash match never bypasses policy and
/// structural checks.
///
/// ## Why `physical_equal` comes first
///
/// `TreeBuilder(..., interning=Full(...))` constructs trees bottom-up: children are
/// interned via `NodeInterner` *before* their parent is built. When the
/// parent is then interned, its children are already canonical references
/// from the interner. The HashMap calls this `Eq` to confirm a hash-bucket
/// match. Without `physical_equal`, each child comparison recurses into its
/// own children, producing O(subtree) work per node.
///
/// For a right-recursive grammar (e.g. `let x = 0 in <body>`) with depth n,
/// the outermost node's equality walks all n levels. Summing over all nodes:
///   O(1) + O(2) + ... + O(n) = O(n²)
///
/// With `physical_equal`, interned children short-circuit in O(1), so each
/// node comparison costs O(children_count) — constant for fixed grammars.
/// Total cost drops from O(n²) to O(n).
///
/// Measured: 320-let chain initial parse went from 3.72ms to 662µs (5.6x).
/// See ADR `docs/decisions/2026-03-14-physical-equal-interner.md`.
pub impl Eq for CstNode with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  if self.hash != other.hash {
    return false
  }
  if self.policy != other.policy ||
    self.kind != other.kind ||
    self.contains_error != other.contains_error ||
    self.children.length() != other.children.length() {
    return false
  }
  for i = 0; i < self.children.length(); i = i + 1 {
    if self.children[i] != other.children[i] {
      return false
    }
  }
  true
}

///|
/// Supply the cached structural hash to collection implementations.
///
/// The numeric contribution is not a persistent fingerprint and may change
/// between Loom versions.
pub impl Hash for CstNode with fn hash_combine(self, hasher) {
  hasher.combine_int(self.hash)
}

///|
/// First token anywhere in this subtree (depth-first, left-to-right).
/// Returns None when the subtree contains no tokens.
pub fn CstNode::first_token(self : CstNode) -> CstToken? {
  for child in self.children {
    match child {
      CstElement::Token(token) => return Some(token)
      CstElement::Node(node) =>
        match node.first_token() {
          Some(_) as found => return found
          None => ()
        }
    }
  }
  None
}

///|
pub impl ToRawKind for RawKind with fn to_raw(self) {
  self
}

///|
pub impl Show for CstNode with fn output(self, logger) {
  logger.write_string("CstNode(")
  Show::output(self.kind, logger)
  logger.write_string(", len=")
  logger.write_string(self.text_len.to_string())
  logger.write_string(")")
}
