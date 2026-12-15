///|
/// A single event in the parse event stream.
///
/// Events are produced by a parser and consumed by `build_tree` to construct
/// a `CstNode` tree.
///
/// Invariant: the event stream must be balanced — every `StartNode`
/// must have exactly one matching `FinishNode` that follows it.
#derive(Debug, Eq)
pub(all) enum ParseEvent {
  /// Begin a new interior node of the given kind.
  StartNode(RawKind)
  /// Close the most recently opened interior node.
  FinishNode
  /// A leaf token with the given kind and source text view.
  Token(RawKind, StringView)
  /// Attach a pre-built CST subtree, skipping parse-time re-emission.
  ///
  /// When the subtree is detached (all descendant tokens are synthetic or
  /// backed by exact-length owned strings) and shares the build's metadata
  /// policy, `Disabled` and `Tokens` builders share the node directly in O(1).
  /// Otherwise the subtree is rebuilt with owned token text so no old full
  /// source buffer is retained.
  ReuseNode(CstNode)
}

///|
/// Token and interior-node interning strategy for `TreeBuilder` and `build_tree`.
///
/// Encoding the valid combinations as a sum type prevents invalid pairings
/// (such as node interning without token interning) at compile time.
pub(all) enum Interning {
  /// No interning; tokens keep their source-backed `StringView`s.
  Disabled
  /// Deduplicate all source-backed tokens through the provided `Interner`.
  Tokens(Interner)
  /// Deduplicate both tokens (`Interner`) and interior/root nodes (`NodeInterner`).
  Full(Interner, NodeInterner)
}

///|
/// Streaming CST builder that constructs a `CstNode` directly on a stack
/// without buffering an intermediate event array.
pub struct TreeBuilder {
  priv root_kind : RawKind
  priv policy : CstMetadataPolicy
  priv interning : Interning
  priv stack : Array[Array[CstElement]]
  priv kinds : Array[RawKind]
}

///|
/// Create a new streaming `TreeBuilder` for an implicit root node of `root_kind`.
pub fn TreeBuilder::TreeBuilder(
  root_kind : RawKind,
  policy~ : CstMetadataPolicy,
  interning~ : Interning = Disabled,
) -> TreeBuilder {
  { root_kind, policy, interning, stack: [[]], kinds: [root_kind], }
}

///|
fn TreeBuilder::finish_element(
  self : TreeBuilder,
  kind : RawKind,
  children : Array[CstElement],
) -> CstElement {
  let node = CstNode::new_owned_validated(kind, children, policy=self.policy)
  match self.interning {
    Disabled | Tokens(_) => CstElement::Node(node)
    Full(_, node_interner) => CstElement::Node(node_interner.intern_node(node))
  }
}

///|
fn TreeBuilder::rebuild_subtree(
  self : TreeBuilder,
  node : CstNode,
) -> CstElement {
  let children : Array[CstElement] = Array(capacity=node.children.length())
  for child in node.children {
    match child {
      CstElement::Token(t) => {
        let token = if t.is_source_backed() {
          match self.interning {
            Disabled => CstToken::CstToken(t.kind, t.text().to_owned())
            Tokens(interner) | Full(interner, _) =>
              interner.intern_token(t.kind, t.text())
          }
        } else {
          CstToken::synthetic_zero_width(t.kind)
        }
        children.push(CstElement::Token(token))
      }
      CstElement::Node(n) => children.push(self.rebuild_subtree(n))
    }
  }
  self.finish_element(node.kind, children)
}

///|
/// Open a new interior node frame of `kind`.
pub fn TreeBuilder::start_node(self : TreeBuilder, kind : RawKind) -> Unit {
  self.stack.push([])
  self.kinds.push(kind)
}

///|
/// Close the most recently opened interior node frame and attach it to its parent.
pub fn TreeBuilder::finish_node(
  self : TreeBuilder,
) -> Unit raise EventStreamError {
  guard self.stack.length() > 1 else {
    raise EventStreamError::UnbalancedFinish
  }
  let raw_children = self.stack.unsafe_pop()
  let kind = self.kinds.unsafe_pop()
  let element = self.finish_element(kind, raw_children)
  self.stack[self.stack.length() - 1].push(element)
}

///|
/// Append a source-backed leaf token to the current node frame.
pub fn TreeBuilder::token(
  self : TreeBuilder,
  kind : RawKind,
  text : StringView,
) -> Unit {
  let token = match self.interning {
    Disabled => CstToken::CstToken(kind, text)
    Tokens(interner) | Full(interner, _) => interner.intern_token(kind, text)
  }
  self.stack[self.stack.length() - 1].push(CstElement::Token(token))
}

///|
/// Append a parser-synthetic zero-width recovery token with non-source provenance.
///
/// Parser recovery placeholders have no source span even when their logical
/// position is at a source boundary. Keeping that provenance lets parser-owned
/// CST reuse distinguish them from lexer-owned zero-width tokens such as ASI or
/// indentation markers.
pub fn TreeBuilder::synthetic_zero_width_token(
  self : TreeBuilder,
  kind : RawKind,
) -> Unit {
  self.stack[self.stack.length() - 1].push(
    CstElement::Token(CstToken::synthetic_zero_width(kind)),
  )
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
) -> Unit raise EventStreamError {
  if !policy_equal(node.policy, self.policy) {
    raise EventStreamError::ReusePolicyMismatch
  }
  let element = match self.interning {
    Disabled | Tokens(_) if node.detached &&
      physical_equal(node.policy, self.policy) => CstElement::Node(node)
    _ => self.rebuild_subtree(node)
  }
  self.stack[self.stack.length() - 1].push(element)
}

///|
/// Finalize the root node and return the completed `CstNode`.
pub fn TreeBuilder::finish(
  self : TreeBuilder,
) -> CstNode raise EventStreamError {
  guard self.stack.length() == 1 else {
    raise EventStreamError::UnbalancedStart(
      missing_finishes=self.stack.length() - 1,
    )
  }
  let children = self.stack[0]
  self.stack[0] = []
  let root = CstNode::new_owned_validated(
    self.root_kind,
    children,
    policy=self.policy,
  )
  match self.interning {
    Disabled | Tokens(_) => root
    Full(_, node_interner) => node_interner.intern_node(root)
  }
}

///|
/// Validate structural balance and metadata policy across the entire event
/// stream before interning begins so interners are never mutated on any
/// `EventStreamError`.
fn preflight_events(
  events : ArrayView[ParseEvent],
  policy : CstMetadataPolicy,
) -> Unit raise EventStreamError {
  let mut depth = 0
  for event in events {
    match event {
      StartNode(_) => depth = depth + 1
      FinishNode => {
        guard depth > 0 else { raise EventStreamError::UnbalancedFinish }
        depth = depth - 1
      }
      ReuseNode(node) =>
        if !policy_equal(node.policy, policy) {
          raise EventStreamError::ReusePolicyMismatch
        }
      Token(_, _) => ()
    }
  }
  guard depth == 0 else {
    raise EventStreamError::UnbalancedStart(missing_finishes=depth)
  }
}

///|
/// Build a concrete syntax tree from a flat event slice.
/// `root_kind` is the kind of the implicit root node (e.g., SourceFile).
pub fn build_tree(
  events : ArrayView[ParseEvent],
  root_kind : RawKind,
  policy~ : CstMetadataPolicy,
  interning~ : Interning = Disabled,
) -> CstNode raise EventStreamError {
  match interning {
    Disabled => ()
    Tokens(_) | Full(_, _) => preflight_events(events, policy)
  }
  let builder = TreeBuilder(root_kind, policy~, interning~)
  for event in events {
    match event {
      StartNode(kind) => builder.start_node(kind)
      FinishNode => builder.finish_node()
      Token(kind, text) => builder.token(kind, text)
      ReuseNode(node) => builder.reuse_node(node)
    }
  }
  builder.finish()
}

///|
pub extend ParseEvent with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParseEvent with Eq::{not_equal, equal}
