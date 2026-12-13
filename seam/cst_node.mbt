///|
/// Language-independent node kind (equivalent to rowan's RawSyntaxKind).
/// Each language defines its own enum and converts to/from RawKind via to_raw()/from_raw().
#derive(Eq, Hash, Compare, Debug)
pub(all) struct RawKind(Int32)

///|
pub impl Show for RawKind with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
/// A leaf token in the CST.
///
/// ## Invariants
///
/// - `source`, `start`, and `end` identify this token's text as a span into a
///   source string. The constructor records the incoming `StringView` directly,
///   so lexing can build tokens without copying substrings.
/// - `source_backed` distinguishes lexer/source tokens from parser-synthetic
///   placeholders. Token equality and hashing include this provenance so node
///   interning cannot collapse parser placeholders with lexer tokens.
/// - `hash` is a stable structural hash computed from `kind` and `text()`
///   at construction time by `CstToken::CstToken`. It is used as the fast-path
///   for `Eq` and as the `Hash` trait output (see stability guarantees on
///   the `Eq` and `Hash` impls below).
/// - `hash`, `kind`, `source`, `start`, `end`, and `source_backed` are frozen
///   after construction. Package internals must never mutate these fields after
///   construction; doing so invalidates the equality and hash semantics.
#derive(Debug(ignore=[String]))
pub struct CstToken {
  kind : RawKind
  priv source : String
  priv start : Int32
  priv end : Int32
  priv hash : Int32
  priv source_backed : Bool
}

///|
/// Create a CstToken. Hash is computed from kind and text.
#alias(new, deprecated="Use CstToken::CstToken(kind, text) instead")
pub fn CstToken::CstToken(kind : RawKind, text : StringView) -> CstToken {
  let RawKind(k) = kind
  let h = combine_hash(combine_hash(k, string_hash(text)), 1)
  let start = text.start_offset()
  {
    kind,
    source: text.data(),
    start,
    end: start + text.length(),
    hash: h,
    source_backed: true,
  }
}

///|
fn CstToken::synthetic_zero_width(kind : RawKind) -> CstToken {
  let text = ""
  let RawKind(k) = kind
  let h = combine_hash(combine_hash(k, string_hash(text)), 0)
  { kind, source: text, start: 0, end: 0, hash: h, source_backed: false, }
}

///|
/// Return true when this token came from a source-backed lexer span rather
/// than a parser-synthetic placeholder.
///
/// STABLE TOKEN-PROVENANCE API (#226): this is the supported way to distinguish
/// lexer/source tokens from parser-inserted zero-width recovery placeholders.
/// The predicate does not expose backing-source ownership; use `text()` for
/// token content, and use structural `SyntaxToken` offsets when you need a
/// token's position in a tree.
pub fn CstToken::is_source_backed(self : CstToken) -> Bool {
  self.source_backed
}

///|
/// True when this token does not retain any characters outside its own span
/// (either a synthetic zero-width token or backed by an exact-length string).
fn CstToken::is_detached(self : CstToken) -> Bool {
  !self.source_backed || (self.start == 0 && self.end == self.source.length())
}

///|
/// Return this token's text as a zero-copy view into `source`.
pub fn CstToken::text(self : CstToken) -> StringView {
  self.source.legacy_view(start=self.start, end=self.end)
}

///|
/// Return the backing source string that owns this token's text span.
///
/// UNSTABLE/UNSAFE API (#186): this exposes storage identity, not token
/// content. Prefer `text()` for token content and `start_offset()` /
/// `end_offset()` for span coordinates. This hook exists for parser-internal
/// source-retention checks and may change before seam stabilization.
#alias(source, deprecated="Use CstToken::text() for token content; backing-source identity is unstable. Use unsafe_backing_source only for white-box source-retention checks")
pub fn CstToken::unsafe_backing_source(self : CstToken) -> String {
  self.source
}

///|
/// Start offset of this token's text within `source`.
pub fn CstToken::start_offset(self : CstToken) -> Int32 {
  self.start
}

///|
/// Exclusive end offset of this token's text within `source`.
pub fn CstToken::end_offset(self : CstToken) -> Int32 {
  self.end
}

///|
/// Number of UTF-16 code units in this token's text span.
pub fn CstToken::text_len(self : CstToken) -> Int32 {
  self.end - self.start
}

///|
/// **Stability guarantee:** Two `CstToken`s are equal iff they have the same
/// `kind`, same `text()`, and same source-backed/synthetic provenance. The
/// cached `hash` is compared first as a fast rejection path; a hash match does
/// NOT skip the kind/text/provenance comparison.
/// This behavior is stable across versions.
///
/// ## Why `physical_equal` comes first
///
/// When callers use the `Interner`, all tokens with the same `(kind, text)`
/// share one canonical heap object. When the node interner
/// later compares two `CstNode`s that were built from interned tokens, the
/// token children are already the *same* canonical reference.
/// `physical_equal` turns that O(len) string comparison into O(1).
///
/// Without this fast-path, deeply nested trees (e.g. 320-deep let chains)
/// suffered O(n²) total equality cost because every `CstNode::Eq` call
/// recursively compared all descendant tokens by value.
/// See ADR `docs/decisions/2026-03-14-physical-equal-interner.md`.
pub impl Eq for CstToken with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  if self.hash != other.hash {
    return false
  }
  self.kind == other.kind &&
  self.source_backed == other.source_backed &&
  self.text() == other.text()
}

///|
/// **Stability guarantee:** The `Hash` output is the cached structural hash
/// (`combine_hash(combine_hash(RawKind.inner, string_hash(text())), provenance)`).
/// This value is stable as long as `combine_hash` and `string_hash` are stable.
pub impl Hash for CstToken with fn hash_combine(self, hasher) {
  hasher.combine_int(self.hash)
}

///|
#derive(Debug)
pub(all) enum CstElement {
  Token(CstToken)
  Node(CstNode)
}

///|
/// Total UTF-16 code-unit length of this element's text.
pub fn CstElement::text_len(self : CstElement) -> Int32 {
  match self {
    Token(t) => t.text_len()
    Node(n) => n.text_len
  }
}

///|
/// The kind of the contained token or node.
pub fn CstElement::kind(self : CstElement) -> RawKind {
  match self {
    Token(t) => t.kind
    Node(n) => n.kind
  }
}

///|
pub impl Eq for CstElement with fn equal(self, other) {
  match (self, other) {
    (Token(a), Token(b)) => a == b
    (Node(a), Node(b)) => a == b
    _ => false
  }
}

///|
/// Include a variant tag to reduce cross-variant collisions.
/// This is intentionally different from child_hash():
/// - child_hash() is used only for internal cached structural hashing in CstNode::new
/// - Hash trait output adds a variant tag for safer external hash-table usage
pub impl Hash for CstElement with fn hash_combine(self, hasher) {
  let h = match self {
    Token(t) => combine_hash(1, t.hash)
    Node(n) => combine_hash(2, n.hash)
  }
  hasher.combine_int(h)
}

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
let child_offset_index_threshold : Int32 = 8

///|
#derive(Debug(ignore=[CstMetadataPolicy]))
pub struct CstNode {
  priv kind : RawKind
  priv children : Array[CstElement]
  priv text_len : Int32
  priv hash : Int32
  /// Non-trivia leaf token count. Equals the number of leaf tokens whose kind
  /// is not classified as trivia by this node's metadata policy.
  /// Used by the incremental parser to advance `position` (whitespace-free
  /// token index) without an O(subtree) traversal on every reuse.
  priv token_count : Int32
  /// True if this node or any descendant has an error or incomplete kind.
  /// Computed at construction time from the policy's role-distinct error and
  /// incomplete kinds.
  /// Used by the incremental parser to skip O(subtree) error span collection
  /// for healthy reused nodes.
  priv has_any_error : Bool
  priv policy : CstMetadataPolicy
  /// Cumulative exclusive end offsets for `children`, populated only when
  /// `children.length() > child_offset_index_threshold`.
  /// `child_ends[i]` equals the sum of `children[0..=i].text_len()`.
  priv child_ends : FixedArray[Int32]?
  /// True when every descendant token is detached from larger source buffers
  /// (synthetic zero-width or backed by an exact-length canonical string),
  /// allowing O(1) structural-sharing reuse without retaining old documents.
  priv detached : Bool
}

///|
/// Create a classified CstNode.
///
/// The child array is copied before it is retained. Every node child must use
/// an equivalent metadata policy.
pub fn CstNode::new(
  kind : RawKind,
  children : Array[CstElement],
  policy~ : CstMetadataPolicy,
) -> CstNode raise Failure {
  CstNode::new_owned(kind, children.copy(), policy~)
}

///|
/// Create a language-agnostic CstNode using the canonical unclassified policy.
pub fn CstNode::new_unclassified(
  kind : RawKind,
  children : Array[CstElement],
) -> CstNode raise Failure {
  CstNode::new(kind, children, policy=CstMetadataPolicy::unclassified())
}

///|
/// Construct from a package-owned child array without copying it.
///
/// Exclusive array ownership does not imply policy compatibility, so this path
/// performs the same child-policy validation as public construction.

///|
/// Construct from a package-owned child array whose child nodes are already
/// proven to share `policy` (for example after `preflight_reuse_policies`).
fn CstNode::new_owned_validated(
  kind : RawKind,
  children : Array[CstElement],
  policy~ : CstMetadataPolicy,
) -> CstNode {
  let RawKind(k) = kind
  let is_unclassified = physical_equal(
    policy,
    CstMetadataPolicy::unclassified(),
  )
  let len = children.length()
  let child_ends : FixedArray[Int32]? = if len > child_offset_index_threshold {
    Some(FixedArray::make(len, 0))
  } else {
    None
  }
  let mut text_len = 0
  let mut h = combine_hash(policy.semantic_hash, k)
  let mut token_count = 0
  let mut detached = true
  let mut has_any_error = if is_unclassified {
    false
  } else {
    policy.is_error_signal(kind)
  }
  for i = 0; i < len; i = i + 1 {
    let child = children[i]
    text_len = text_len + child.text_len()
    match child_ends {
      Some(ends) => ends[i] = text_len
      None => ()
    }
    h = combine_hash(h, child_hash(child))
    match child {
      Token(t) => {
        if detached && !t.is_detached() {
          detached = false
        }
        if is_unclassified || !policy.is_trivia(t.kind) {
          token_count = token_count + 1
        }
        if !is_unclassified && !has_any_error && policy.is_error_signal(t.kind) {
          has_any_error = true
        }
      }
      Node(n) => {
        if detached && !n.detached {
          detached = false
        }
        token_count = token_count + n.token_count
        if !has_any_error && n.has_any_error {
          has_any_error = true
        }
      }
    }
  }
  {
    kind,
    children,
    policy,
    text_len,
    token_count,
    has_any_error,
    hash: h,
    child_ends,
    detached,
  }
}

///|
fn CstNode::new_owned(
  kind : RawKind,
  children : Array[CstElement],
  policy~ : CstMetadataPolicy,
) -> CstNode raise Failure {
  let RawKind(k) = kind
  let is_unclassified = physical_equal(
    policy,
    CstMetadataPolicy::unclassified(),
  )
  let len = children.length()
  let child_ends : FixedArray[Int32]? = if len > child_offset_index_threshold {
    Some(FixedArray::make(len, 0))
  } else {
    None
  }
  let mut text_len = 0
  let mut h = combine_hash(policy.semantic_hash, k)
  let mut token_count = 0
  let mut detached = true
  let mut has_any_error = if is_unclassified {
    false
  } else {
    policy.is_error_signal(kind)
  }
  for i = 0; i < len; i = i + 1 {
    let child = children[i]
    text_len = text_len + child.text_len()
    match child_ends {
      Some(ends) => ends[i] = text_len
      None => ()
    }
    h = combine_hash(h, child_hash(child))
    match child {
      Token(t) => {
        if detached && !t.is_detached() {
          detached = false
        }
        if is_unclassified || !policy.is_trivia(t.kind) {
          token_count = token_count + 1
        }
        if !is_unclassified && !has_any_error && policy.is_error_signal(t.kind) {
          has_any_error = true
        }
      }
      Node(n) => {
        if !physical_equal(n.policy, policy) && !policy_equal(n.policy, policy) {
          fail("CstNode: child metadata policy mismatch")
        }
        if detached && !n.detached {
          detached = false
        }
        token_count = token_count + n.token_count
        if !has_any_error && n.has_any_error {
          has_any_error = true
        }
      }
    }
  }
  let final_hash = if has_any_error { combine_hash(h, 1) } else { h }
  {
    kind,
    children,
    text_len,
    hash: final_hash,
    token_count,
    has_any_error,
    policy,
    child_ends,
    detached,
  }
}

///|
/// Variant-tagged child hash, aligned with `CstElement::Hash`.
/// Reduces cross-variant collisions: a Token and Node with identical raw
/// hashes will not produce the same contribution to the parent's cached hash.
fn child_hash(elem : CstElement) -> Int32 {
  match elem {
    Token(t) => combine_hash(1, t.hash)
    Node(n) => combine_hash(2, n.hash)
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
pub fn CstNode::has_any_error(self : CstNode) -> Bool {
  self.has_any_error
}

///|
/// Direct children as a read-only view.
pub fn CstNode::children(self : CstNode) -> ArrayView[CstElement] {
  self.children[:]
}

///|
/// Direct interior child nodes in source order (leaf tokens are skipped).
pub fn CstNode::child_nodes(self : CstNode) -> Array[CstNode] {
  let nodes : Array[CstNode] = []
  for elem in self.children {
    match elem {
      Node(n) => nodes.push(n)
      Token(_) => ()
    }
  }
  nodes
}

///|
/// First direct interior child node, or `None` if this node has no child nodes.
pub fn CstNode::first_child_node(self : CstNode) -> CstNode? {
  self.nth_child_node(0)
}

///|
/// Return the `n`-th direct interior child node (0-indexed, leaf tokens skipped),
/// or `None` if `n < 0` or out of bounds.
pub fn CstNode::nth_child_node(self : CstNode, n : Int32) -> CstNode? {
  if n < 0 {
    return None
  }
  let mut idx = 0
  for elem in self.children {
    match elem {
      Node(child) => {
        if idx == n {
          return Some(child)
        }
        idx += 1
      }
      Token(_) => ()
    }
  }
  None
}

///|
/// Direct leaf tokens in source order (child nodes are skipped).
pub fn CstNode::tokens(self : CstNode) -> Array[CstToken] {
  let out : Array[CstToken] = []
  for elem in self.children {
    match elem {
      Token(t) => out.push(t)
      Node(_) => ()
    }
  }
  out
}

///|
/// Partition direct children into interior nodes and leaf tokens.
/// When `trivia_kind` is provided, tokens of that kind are excluded.
pub fn CstNode::nodes_and_tokens(
  self : CstNode,
  trivia_kind~ : RawKind? = None,
) -> (Array[CstNode], Array[CstToken]) {
  let nodes : Array[CstNode] = []
  let tokens : Array[CstToken] = []
  for elem in self.children {
    match elem {
      Node(n) => nodes.push(n)
      Token(t) => {
        let keep = match trivia_kind {
          Some(tk) => t.kind != tk
          None => true
        }
        if keep {
          tokens.push(t)
        }
      }
    }
  }
  (nodes, tokens)
}

///|
/// First direct interior child node whose kind matches `kind`.
pub fn CstNode::direct_child_of_kind(
  self : CstNode,
  kind : RawKind,
) -> CstNode? {
  for elem in self.children {
    match elem {
      Node(n) if n.kind == kind => return Some(n)
      _ => ()
    }
  }
  None
}

///|
/// Direct interior child nodes whose kind matches `kind`, in source order.
pub fn CstNode::direct_children_of_kind(
  self : CstNode,
  kind : RawKind,
) -> Array[CstNode] {
  let out : Array[CstNode] = []
  for elem in self.children {
    match elem {
      Node(n) if n.kind == kind => out.push(n)
      _ => ()
    }
  }
  out
}

///|
/// First direct leaf token whose kind matches `kind`.
pub fn CstNode::direct_token_of_kind(
  self : CstNode,
  kind : RawKind,
) -> CstToken? {
  for elem in self.children {
    match elem {
      Token(t) if t.kind == kind => return Some(t)
      _ => ()
    }
  }
  None
}

///|
/// Covered source text of this node: the concatenation of every leaf token's
/// text in this subtree, in source order (trivia included).
pub fn CstNode::text(self : CstNode) -> String {
  let buf = StringBuilder()
  for element in CstElement::Node(self).iter() {
    match element {
      Token(token) => buf.write_stringview(token.text())
      Node(_) => ()
    }
  }
  buf.to_string()
}

///|
/// Return `(index, start_offset)` of the first direct child whose exclusive
/// end offset satisfies `end >= local_offset` (lower bound on `child_ends`).
/// Used by closed-span boundary queries such as `SyntaxNode::token_at_offset`.
fn CstNode::first_child_reaching_offset(
  self : CstNode,
  local_offset : Int32,
) -> (Int32, Int32)? {
  match self.child_ends {
    Some(ends) => {
      let mut lo = 0
      let mut hi = ends.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if ends[mid] < local_offset {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      if lo < self.children.length() {
        let start = if lo == 0 { 0 } else { ends[lo - 1] }
        Some((lo, start))
      } else {
        None
      }
    }
    None => {
      let mut off = 0
      for i = 0; i < self.children.length(); i = i + 1 {
        let end = off + self.children[i].text_len()
        if end >= local_offset {
          return Some((i, off))
        }
        off = end
      }
      None
    }
  }
}

///|
/// A direct child located within a `CstNode`, pairing the child element with
/// its position in `CstNode::children()` and its UTF-16 offset relative to the
/// parent node.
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
pub fn CstNode::locate_child(self : CstNode, offset : Int32) -> LocatedChild? {
  guard offset >= 0 && offset < self.text_len else { return None }
  match self.child_ends {
    Some(ends) => {
      let mut lo = 0
      let mut hi = ends.length()
      while lo < hi {
        let mid = lo + (hi - lo) / 2
        if ends[mid] <= offset {
          lo = mid + 1
        } else {
          hi = mid
        }
      }
      if lo < self.children.length() {
        let start = if lo == 0 { 0 } else { ends[lo - 1] }
        Some({ element: self.children[lo], index: lo, offset: start, })
      } else {
        None
      }
    }
    None => {
      let mut child_offset = 0
      for index = 0; index < self.children.length(); index = index + 1 {
        let element = self.children[index]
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
/// `build_tree(..., interning=Full(...))` constructs trees bottom-up: children are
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
  if !policy_equal(self.policy, other.policy) ||
    self.kind != other.kind ||
    self.has_any_error != other.has_any_error ||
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
/// First non-trivia token in this subtree (depth-first, left-to-right).
/// `is_trivia` classifies tokens to skip (e.g. whitespace).
/// Returns None when the subtree contains no non-trivia tokens.
pub fn CstNode::first_token(
  self : CstNode,
  is_trivia : (RawKind) -> Bool,
) -> CstToken? {
  for child in self.children {
    match child {
      CstElement::Token(t) => if !is_trivia(t.kind) { return Some(t) }
      CstElement::Node(n) =>
        match n.first_token(is_trivia) {
          Some(_) as found => return found
          None => ()
        }
    }
  }
  None
}

///|
/// Check if this concrete syntax tree contains any error nodes or error tokens.
/// error_node_kind and error_token_kind are language-specific RawKind values.
///
/// **Prefer `has_any_error()`** when querying the construction policy's error
/// roles; the cached value is O(1). Use this method for different query kinds.
pub fn CstNode::has_errors(
  self : CstNode,
  error_node_kind : RawKind,
  error_token_kind : RawKind,
) -> Bool {
  if self.kind == error_node_kind {
    return true
  }
  for elem in self.children {
    match elem {
      Token(t) => if t.kind == error_token_kind { return true }
      Node(n) =>
        if n.has_errors(error_node_kind, error_token_kind) {
          return true
        }
    }
  }
  false
}

///|
pub extend RawKind with Eq::{not_equal, equal}

///|
pub extend RawKind with Hash::{hash, hash_combine}

///|
pub extend RawKind with Compare::{op_lt, op_le, op_ge, compare, op_gt}

///|
pub extend RawKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RawKind with Show::{to_string, output}

///|
pub extend CstToken with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CstToken with Eq::{not_equal, equal}

///|
pub extend CstToken with Hash::{hash, hash_combine}

///|
pub extend CstElement with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CstElement with Eq::{not_equal, equal}

///|
pub extend CstElement with Hash::{hash, hash_combine}

///|
pub extend CstNode with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CstNode with Eq::{not_equal, equal}

///|
pub extend CstNode with Hash::{hash, hash_combine}
