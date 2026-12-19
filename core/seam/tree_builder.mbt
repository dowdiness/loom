///|
/// Token and interior-node interning strategy for `TreeBuilder`.
///
/// Encoding the valid combinations as a sum type prevents invalid pairings
/// (such as node interning without token interning) at compile time.
pub(all) enum Interning {
  /// No interning; tokens keep their source-backed `StringView`s.
  Disabled
  /// Deduplicate all source-backed tokens through the provided `TokenInterner`.
  Tokens(TokenInterner)
  /// Deduplicate both tokens (`TokenInterner`) and interior/root nodes (`NodeInterner`).
  Full(TokenInterner, NodeInterner)
}

///|
pub impl Default for Interning with fn default() {
  Disabled
}

///|
#valtype
priv struct OpenFrame {
  kind : RawKind
  start : Int32
}

///|
/// Streaming CST builder that constructs a `CstNode` directly on a flat
/// element buffer without buffering an intermediate event array.
struct TreeBuilder {
  root_kind : RawKind
  policy : SyntaxPolicy
  interning : Interning
  mut children : Array[CstElement]
  frames : Array[OpenFrame]
}

///|
/// Create a new streaming `TreeBuilder` for an implicit root node of `root_kind`.
pub fn[K : ToRawKind] TreeBuilder::TreeBuilder(
  root_kind : K,
  policy~ : SyntaxPolicy = Default::default(),
  interning~ : Interning = Disabled,
) -> TreeBuilder {
  {
    root_kind: K::to_raw(root_kind),
    policy,
    interning,
    children: [],
    frames: [],
  }
}

///|
fn TreeBuilder::build_node(
  self : TreeBuilder,
  kind : RawKind,
  children : Array[CstElement],
) -> CstNode {
  let node = CstNode::from_trusted_children(kind, children, policy=self.policy)
  match self.interning {
    Disabled | Tokens(_) => node
    Full(_, node_interner) => node_interner.intern(node)
  }
}

///|
fn TreeBuilder::reintern_subtree(
  self : TreeBuilder,
  node : CstNode,
) -> CstElement {
  let children : Array[CstElement] = Array(capacity=node.children.length())
  for child in node.children {
    match child {
      CstElement::Token(token) => {
        let interned = if token.is_source_backed() {
          match self.interning {
            Disabled => CstToken::CstToken(token.kind, token.text().to_owned())
            Tokens(interner) | Full(interner, _) =>
              interner.intern(token.kind, token.text())
          }
        } else {
          CstToken::placeholder(token.kind)
        }
        children.push(CstElement::Token(interned))
      }
      CstElement::Node(child_node) =>
        children.push(self.reintern_subtree(child_node))
    }
  }
  CstElement::Node(self.build_node(node.kind, children))
}

///|
/// Open a new interior node frame of `kind`.
pub fn[K : ToRawKind] TreeBuilder::start_node(
  self : TreeBuilder,
  kind : K,
) -> Unit {
  self.frames.push({ kind: K::to_raw(kind), start: self.children.length(), })
}

///|
/// Build an interior node of `kind` around `body`, guaranteeing balanced
/// `start_node` / `finish_node` framing.
///
/// Supports both infallible and fallible closures via `raise?`. If `body`
/// raises an error, any partial children and frames opened inside `body` are
/// rolled back before re-raising.
pub fn[K : ToRawKind, R] TreeBuilder::node(
  self : TreeBuilder,
  kind : K,
  body : () -> R raise?,
) -> R raise? {
  let saved_children_count = self.children.length()
  let saved_frame_count = self.frames.length()
  self.start_node(kind)
  errdefer {
    self.children.truncate(saved_children_count)
    self.frames.truncate(saved_frame_count)
  }
  let result = body()
  try! self.finish_node()
  result
}

///|
/// Close the most recently opened interior node frame and attach it to its parent.
pub fn TreeBuilder::finish_node(
  self : TreeBuilder,
) -> Unit raise TreeBuilderError {
  guard self.frames.pop() is Some(frame) else {
    raise TreeBuilderError::UnbalancedFinish
  }
  let node_children = self.children[frame.start:].to_owned()
  self.children.truncate(frame.start)
  let node = self.build_node(frame.kind, node_children)
  self.children.push(CstElement::Node(node))
}

///|
/// Append a source-backed leaf token to the current node frame.
pub fn[K : ToRawKind] TreeBuilder::token(
  self : TreeBuilder,
  kind : K,
  text : StringView,
) -> Unit {
  let raw_kind = K::to_raw(kind)
  let token = match self.interning {
    Disabled => CstToken::CstToken(raw_kind, text)
    Tokens(interner) | Full(interner, _) => interner.intern(raw_kind, text)
  }
  self.children.push(CstElement::Token(token))
}

///|
/// Append a parser-synthetic zero-width recovery token with non-source provenance.
///
/// Parser recovery placeholders have no source span even when their logical
/// position is at a source boundary. Keeping that provenance lets parser-owned
/// CST reuse distinguish them from lexer-owned zero-width tokens such as ASI or
/// indentation markers.
pub fn[K : ToRawKind] TreeBuilder::placeholder_token(
  self : TreeBuilder,
  kind : K,
) -> Unit {
  self.children.push(CstElement::Token(CstToken::placeholder(K::to_raw(kind))))
}

///|
/// Attach a pre-built CST subtree to the current node frame.
///
/// When `interning` is `Disabled` or `Tokens(_)` and `node` is detached with
/// the same metadata policy reference, the node is shared directly in O(1).
/// Otherwise the subtree is rebuilt so no old source buffer is retained and
/// `Full` interning canonicalizes every interior node.
pub fn TreeBuilder::reuse_node(
  self : TreeBuilder,
  node : CstNode,
) -> Unit raise TreeBuilderError {
  if node.policy != self.policy {
    raise TreeBuilderError::ReusePolicyMismatch
  }
  let element = match self.interning {
    Disabled | Tokens(_) if node.detached &&
      physical_equal(node.policy, self.policy) => CstElement::Node(node)
    _ => self.reintern_subtree(node)
  }
  self.children.push(element)
}

///|
/// Finalize the root node and return the completed `CstNode`.
///
/// Raises `TreeBuilderError::UnbalancedStart` if any `start_node` frame remains
/// open. On success, ownership of the accumulated root element buffer transfers
/// to the returned `CstNode` without copying, leaving the builder empty.
pub fn TreeBuilder::finish(
  self : TreeBuilder,
) -> CstNode raise TreeBuilderError {
  guard self.frames.is_empty() else {
    raise TreeBuilderError::UnbalancedStart(unclosed_nodes=self.frames.length())
  }
  let children = self.children
  self.children = []
  self.build_node(self.root_kind, children)
}
