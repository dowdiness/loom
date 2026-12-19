///|
/// Session-scoped node intern table.
///
/// Deduplicates CstNode objects by structural identity: every call to
/// intern with a structurally equal CstNode returns the first-seen
/// reference. Lookup uses CstNode::Hash (the cached structural hash, O(1))
/// as a fast path, then CstNode::Eq for collision resolution.
///
/// ## Equality cost and the `physical_equal` invariant
///
/// `intern` is called from `TreeBuilder(..., interning=Full(...))`, which constructs
/// nodes bottom-up. By the time a parent is interned, all its children have
/// already been interned and replaced with canonical references. This means
/// the HashMap's equality check (`CstNode::Eq`) compares children that are
/// the *same heap objects*. `CstNode::Eq` starts with `physical_equal`,
/// so each child comparison is O(1) — total per-node cost is O(children).
///
/// **Critical:** Without the `physical_equal` fast-path in `CstNode::Eq`,
/// the equality check recurses into the entire subtree. For a right-recursive
/// grammar of depth n (e.g. nested let-in chains), this causes:
///   - Per-node equality cost at depth d: O(d)
///   - Total across all nodes: O(1 + 2 + ... + n) = O(n²)
///
/// Metadata policy participates in both `CstNode::Hash` and `CstNode::Eq`.
/// Nodes from different metadata domains therefore occupy distinct entries;
/// equivalent policies may safely share canonical nodes.
///
/// Lifetime: own one NodeInterner per parse session (e.g. per IncrementalParser).
/// Not thread-safe.
///
struct NodeInterner {
  map : @hashmap.HashMap[CstNode, CstNode]
}

///|
/// Create a new empty NodeInterner.
pub fn NodeInterner::NodeInterner() -> NodeInterner {
  { map: @hashmap.HashMap([]), }
}

///|
/// Return the canonical CstNode structurally equal to `node`.
/// First call for a given structure: stores and returns `node`.
/// Subsequent calls with an equal structure: returns the first-seen reference.
///
/// Cost: O(children_count) per call when `CstNode::Eq` has the
/// `physical_equal` fast-path and children are themselves interned.
/// Without that fast-path, cost degrades to O(subtree_size) per call.
pub fn NodeInterner::intern(self : NodeInterner, node : CstNode) -> CstNode {
  if self.map.get(node) is Some(n) {
    n
  } else {
    self.map.set(node, node)
    node
  }
}

///|
/// Number of distinct CstNode structures currently interned.
pub fn NodeInterner::size(self : NodeInterner) -> Int32 {
  self.map.length()
}

///|
/// Clear all interned nodes. The NodeInterner can be reused after this call.
pub fn NodeInterner::clear(self : NodeInterner) -> Unit {
  self.map.clear()
}

///|
pub impl Default for NodeInterner with fn default() {
  NodeInterner()
}
