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
/// Token and interior-node interning strategy for `build_tree` and
/// `EventBuffer::build_tree`.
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
/// Private event representation used by `EventBuffer`.
///
/// The public `ParseEvent` type intentionally omits internal buffer slots
/// (`BufferedTombstone`) and synthetic recovery tokens so callers cannot
/// construct unclaimed tombstones or arbitrary synthetic tokens.
priv enum BufferedEvent {
  BufferedStartNode(RawKind)
  BufferedFinishNode
  BufferedToken(RawKind, StringView)
  BufferedSyntheticZeroWidthToken(RawKind)
  BufferedTombstone
  BufferedReuseNode(CstNode)
}

///|
fn buffered_event_of_parse_event(event : ParseEvent) -> BufferedEvent {
  match event {
    StartNode(kind) => BufferedStartNode(kind)
    FinishNode => BufferedFinishNode
    Token(kind, text) => BufferedToken(kind, text)
    ReuseNode(node) => BufferedReuseNode(node)
  }
}

///|
/// Statically-dispatched adapter allowing the shared walker to consume either
/// `ArrayView[ParseEvent]` or `ArrayView[BufferedEvent]` without allocating an
/// intermediate array.
priv trait EventItem {
  fn to_buffered(Self) -> BufferedEvent
  fn preflight(Self, CstMetadataPolicy, Int32) -> Int32 raise EventStreamError
}

///|
impl EventItem for ParseEvent with fn to_buffered(self) {
  buffered_event_of_parse_event(self)
}

///|
impl EventItem for ParseEvent with fn preflight(self, policy, depth) {
  match self {
    StartNode(_) => depth + 1
    FinishNode => {
      guard depth > 0 else { raise EventStreamError::UnbalancedFinish }
      depth - 1
    }
    ReuseNode(node) => {
      if !policy_equal(node.policy, policy) {
        raise EventStreamError::ReusePolicyMismatch
      }
      depth
    }
    Token(_, _) => depth
  }
}

///|
impl EventItem for BufferedEvent with fn to_buffered(self) {
  self
}

///|
impl EventItem for BufferedEvent with fn preflight(self, policy, depth) {
  match self {
    BufferedStartNode(_) => depth + 1
    BufferedFinishNode => {
      guard depth > 0 else { raise EventStreamError::UnbalancedFinish }
      depth - 1
    }
    BufferedReuseNode(node) => {
      if !policy_equal(node.policy, policy) {
        raise EventStreamError::ReusePolicyMismatch
      }
      depth
    }
    BufferedToken(_, _)
    | BufferedSyntheticZeroWidthToken(_)
    | BufferedTombstone => depth
  }
}

///|
/// Opaque handle to a reserved slot in an `EventBuffer` created by `mark()`.
///
/// Marks are buffer-specific and may only be claimed once via `start_at()`
/// (unless the claim is rolled back by `restore()`).
pub struct EventMark {
  priv index : Int32
}

///|
/// Constant-size snapshot of an `EventBuffer`'s rollback boundary.
///
/// Checkpoints are buffer-specific and may only be restored backward.
pub struct EventCheckpoint {
  priv events_len : Int32
  priv undo_len : Int32
}

///|
/// Accumulates parse events for a single parse run.
///
/// ## Invariants
///
/// The only sanctioned ways to add events are:
/// - `push(event)` — append any `ParseEvent` directly
/// - `push_parser_synthetic_zero_width_token(kind)` — append a parser-owned
///   recovery placeholder with synthetic, non-source provenance
/// - `mark()` — reserve an unclaimed slot and return an opaque `EventMark`
/// - `start_at(mark, kind)` — retroactively fill a reserved slot with `StartNode`
///
/// Rollback is performed strictly through `checkpoint()` / `restore(cp)`.
/// After parsing, call `buf.build_tree(...)` directly on the buffer. The raw
/// backing array is private to prevent callers from bypassing the
/// mark/start_at contract.
pub struct EventBuffer {
  priv events : Array[BufferedEvent]
  priv start_at_undos : Array[Int32]
}

///|
/// Create an empty `EventBuffer`.
pub fn EventBuffer::new() -> EventBuffer {
  { events: [], start_at_undos: [], }
}

///|
/// Capture the current event length and retroactive-claim rollback boundary.
///
/// The checkpoint is constant-size and is valid only for this buffer. Restore
/// checkpoints only backward; restoring never replays events or claims.
pub fn EventBuffer::checkpoint(self : EventBuffer) -> EventCheckpoint {
  { events_len: self.events.length(), undo_len: self.start_at_undos.length(), }
}

///|
/// Restore appended events and retroactive mark claims made since a checkpoint.
///
/// Claims made after the checkpoint return to their unclaimed slot state when
/// their slots survive, so those marks can be claimed again. Earlier claims
/// are preserved. The checkpoint must belong to this buffer and be from no
/// later than the current state.
pub fn EventBuffer::restore(
  self : EventBuffer,
  checkpoint : EventCheckpoint,
) -> Unit {
  while self.start_at_undos.length() > checkpoint.undo_len {
    let mark = self.start_at_undos.unsafe_pop()
    self.events[mark] = BufferedTombstone
  }
  self.events.truncate(checkpoint.events_len)
}

///|
/// Build a CST from this buffer's accumulated events.
pub fn EventBuffer::build_tree(
  self : EventBuffer,
  root_kind : RawKind,
  policy~ : CstMetadataPolicy,
  interning~ : Interning = Disabled,
) -> CstNode raise EventStreamError {
  build_tree_from_view(self.events[:], root_kind, policy, interning)
}

///|
/// Append a `ParseEvent` directly. Use `mark`/`start_at` for retroactive `StartNode` placement.
pub fn EventBuffer::push(self : EventBuffer, event : ParseEvent) -> Unit {
  self.events.push(buffered_event_of_parse_event(event))
}

///|
/// Append a parser-synthetic zero-width token.
///
/// UNSTABLE/TRUSTED PARSER-OWNED API (#226): public only because parser
/// internals live outside the `seam` module. Use this for recovery placeholders
/// inserted by a parser without consuming source text. Application code should
/// usually emit source-backed tokens with `push(ParseEvent::Token(...))`; public
/// `ParseEvent` intentionally has no synthetic-token variant while the stable
/// provenance surface is limited to zero-width parser placeholders.
///
/// Parser recovery placeholders have no source span even when their logical
/// position is at a source boundary. Keeping that provenance lets parser-owned
/// CST reuse distinguish them from lexer-owned zero-width tokens such as ASI or
/// indentation markers.
pub fn EventBuffer::push_parser_synthetic_zero_width_token(
  self : EventBuffer,
  kind : RawKind,
) -> Unit {
  self.events.push(BufferedSyntheticZeroWidthToken(kind))
}

///|
/// Reserve a slot and return an opaque `EventMark` for a possible retroactive
/// node claim. The slot must either be claimed via `start_at()` or remain
/// unclaimed (which `build_tree` ignores).
pub fn EventBuffer::mark(self : EventBuffer) -> EventMark {
  let index = self.events.length()
  self.events.push(BufferedTombstone)
  { index, }
}

///|
/// Retroactively fill a reserved mark slot with `StartNode(kind)`.
///
/// Claims made after an `EventBuffer` checkpoint are reversible by restoring
/// that checkpoint; claims before it remain committed. This function enforces
/// the mark/start_at contract: `mark` must be in bounds and still unclaimed.
pub fn EventBuffer::start_at(
  self : EventBuffer,
  mark : EventMark,
  kind : RawKind,
) -> Unit {
  let index = mark.index
  if index < 0 || index >= self.events.length() {
    abort(
      "EventBuffer::start_at: mark out of bounds, mark=" +
      index.to_string() +
      ", len=" +
      self.events.length().to_string(),
    )
  }
  match self.events[index] {
    BufferedTombstone => {
      self.events[index] = BufferedStartNode(kind)
      self.start_at_undos.push(index)
    }
    _ =>
      abort(
        "EventBuffer::start_at: mark does not point to Tombstone, mark=" +
        index.to_string(),
      )
  }
}

///|
/// Current number of events in the buffer.
pub fn EventBuffer::length(self : EventBuffer) -> Int32 {
  self.events.length()
}

///|
/// Rebuild a reused subtree using the statically-dispatched materializer.
///
/// Precondition: `preflight_events` has already verified `node`'s
/// metadata policy against `policy`.
fn[M : BufferedTreeMaterializer] rebuild_subtree_with(
  materializer : M,
  node : CstNode,
  policy : CstMetadataPolicy,
) -> CstElement {
  let children : Array[CstElement] = Array(capacity=node.children.length())
  for child in node.children {
    match child {
      CstElement::Token(t) => {
        let token = if t.is_source_backed() {
          M::reuse_token(materializer, t.kind, t.text())
        } else {
          CstToken::synthetic_zero_width(t.kind)
        }
        children.push(CstElement::Token(token))
      }
      CstElement::Node(n) =>
        children.push(rebuild_subtree_with(materializer, n, policy))
    }
  }
  M::finish_node(materializer, node.kind, children, policy)
}

///|
/// Validate structural balance and metadata policy across the
/// entire event stream before construction or interning begins so interners
/// are never mutated on any `EventStreamError`.
fn[E : EventItem] preflight_events(
  events : ArrayView[E],
  policy : CstMetadataPolicy,
) -> Unit raise EventStreamError {
  let mut depth = 0
  for event in events {
    depth = E::preflight(event, policy, depth)
  }
  guard depth == 0 else {
    raise EventStreamError::UnbalancedStart(missing_finishes=depth)
  }
}

///|
/// Statically-dispatched materialization strategy for the shared event-stream
/// walker.
priv trait BufferedTreeMaterializer {
  fn requires_preflight(Self) -> Bool = _
  fn materialize_token(Self, RawKind, StringView) -> CstToken
  fn reuse_token(Self, RawKind, StringView) -> CstToken = _
  fn finish_node(Self, RawKind, Array[CstElement], CstMetadataPolicy) -> CstElement
  fn finish_root(Self, RawKind, Array[CstElement], CstMetadataPolicy) -> CstNode = _
  fn reuse_node(Self, CstNode, CstMetadataPolicy) -> CstElement = _
}

///|
/// Interned strategies mutate external interners, so they validate the entire
/// stream before construction begins.
impl BufferedTreeMaterializer with fn requires_preflight(_self) {
  true
}

///|
impl BufferedTreeMaterializer with fn reuse_token(self, kind, text) {
  self.materialize_token(kind, text)
}

///|
impl BufferedTreeMaterializer with fn finish_root(
  _self,
  root_kind,
  children,
  policy,
) {
  CstNode::new_owned_validated(root_kind, children, policy~)
}

///|
/// Share detached subtrees in O(1) when their metadata policy is identical;
/// otherwise rebuild so no old full source buffer is retained.
impl BufferedTreeMaterializer with fn reuse_node(self, node, policy) {
  if node.detached && physical_equal(node.policy, policy) {
    CstElement::Node(node)
  } else {
    rebuild_subtree_with(self, node, policy)
  }
}

///|
priv struct PlainMaterializer {}

///|
/// Plain construction has no external mutable state, so inline validation in
/// the single walker pass preserves exact error priority and atomicity.
impl BufferedTreeMaterializer for PlainMaterializer with fn requires_preflight(
  _self,
) {
  false
}

///|
impl BufferedTreeMaterializer for PlainMaterializer with fn materialize_token(
  _self,
  kind,
  text,
) {
  CstToken::CstToken(kind, text)
}

///|
impl BufferedTreeMaterializer for PlainMaterializer with fn reuse_token(
  _self,
  kind,
  text,
) {
  CstToken::CstToken(kind, text.to_owned())
}

///|
impl BufferedTreeMaterializer for PlainMaterializer with fn finish_node(
  _self,
  kind,
  raw_children,
  policy,
) {
  CstElement::Node(CstNode::new_owned_validated(kind, raw_children, policy~))
}

///|
priv struct TokenInternedMaterializer(Interner)

///|
impl BufferedTreeMaterializer for TokenInternedMaterializer with fn materialize_token(
  self,
  kind,
  text,
) {
  self.0.intern_token(kind, text)
}

///|
impl BufferedTreeMaterializer for TokenInternedMaterializer with fn finish_node(
  _self,
  kind,
  raw_children,
  policy,
) {
  CstElement::Node(CstNode::new_owned_validated(kind, raw_children, policy~))
}

///|
priv struct FullyInternedMaterializer {
  interner : Interner
  node_interner : NodeInterner
}

///|
impl BufferedTreeMaterializer for FullyInternedMaterializer with fn materialize_token(
  self,
  kind,
  text,
) {
  self.interner.intern_token(kind, text)
}

///|
impl BufferedTreeMaterializer for FullyInternedMaterializer with fn finish_node(
  self,
  kind,
  raw_children,
  policy,
) {
  CstElement::Node(
    self.node_interner.intern_node(
      CstNode::new_owned_validated(kind, raw_children, policy~),
    ),
  )
}

///|
impl BufferedTreeMaterializer for FullyInternedMaterializer with fn finish_root(
  self,
  root_kind,
  children,
  policy,
) {
  self.node_interner.intern_node(
    CstNode::new_owned_validated(root_kind, children, policy~),
  )
}

///|
/// Full interning must canonicalize every interior node through `node_interner`.
impl BufferedTreeMaterializer for FullyInternedMaterializer with fn reuse_node(
  self,
  node,
  policy,
) {
  rebuild_subtree_with(self, node, policy)
}

///|
/// Shared event-stream walker parameterized by event representation and
/// statically-dispatched materialization strategy.
fn[E : EventItem, M : BufferedTreeMaterializer] build_tree_with(
  events : ArrayView[E],
  root_kind : RawKind,
  policy : CstMetadataPolicy,
  materializer : M,
) -> CstNode raise EventStreamError {
  if M::requires_preflight(materializer) {
    preflight_events(events, policy)
  }
  // stack and kinds move in lockstep; stack[0] / kinds[0] hold the implicit
  // root frame, so stack.length() >= 1 holds throughout the loop.
  let stack : Array[Array[CstElement]] = [[]]
  let kinds : Array[RawKind] = [root_kind]
  for event in events {
    match E::to_buffered(event) {
      BufferedStartNode(kind) => {
        stack.push([])
        kinds.push(kind)
      }
      BufferedFinishNode => {
        guard stack.length() > 1 else {
          raise EventStreamError::UnbalancedFinish
        }
        let raw_children = stack.unsafe_pop()
        let kind = kinds.unsafe_pop()
        let element = M::finish_node(materializer, kind, raw_children, policy)
        stack[stack.length() - 1].push(element)
      }
      BufferedToken(kind, text) => {
        let token = M::materialize_token(materializer, kind, text)
        stack[stack.length() - 1].push(CstElement::Token(token))
      }
      BufferedSyntheticZeroWidthToken(kind) =>
        stack[stack.length() - 1].push(
          CstElement::Token(CstToken::synthetic_zero_width(kind)),
        )
      BufferedReuseNode(node) => {
        if !M::requires_preflight(materializer) &&
          !policy_equal(node.policy, policy) {
          raise EventStreamError::ReusePolicyMismatch
        }
        let element = M::reuse_node(materializer, node, policy)
        stack[stack.length() - 1].push(element)
      }
      // Unclaimed marks are expected and intentionally ignored.
      BufferedTombstone => ()
    }
  }
  guard stack.length() == 1 else {
    raise EventStreamError::UnbalancedStart(missing_finishes=stack.length() - 1)
  }
  M::finish_root(materializer, root_kind, stack[0], policy)
}

///|
fn[E : EventItem] build_tree_from_view(
  events : ArrayView[E],
  root_kind : RawKind,
  policy : CstMetadataPolicy,
  interning : Interning,
) -> CstNode raise EventStreamError {
  match interning {
    Disabled =>
      build_tree_with(events, root_kind, policy, PlainMaterializer::{ })
    Tokens(interner) =>
      build_tree_with(
        events,
        root_kind,
        policy,
        TokenInternedMaterializer(interner),
      )
    Full(interner, node_interner) =>
      build_tree_with(events, root_kind, policy, FullyInternedMaterializer::{
        interner,
        node_interner,
      })
  }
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
  let node = CstNode::new_owned_validated(
    kind,
    raw_children,
    policy=self.policy,
  )
  let element = match self.interning {
    Disabled | Tokens(_) => CstElement::Node(node)
    Full(_, node_interner) => CstElement::Node(node_interner.intern_node(node))
  }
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
pub fn TreeBuilder::reuse_node(
  self : TreeBuilder,
  node : CstNode,
) -> Unit raise EventStreamError {
  if !policy_equal(node.policy, self.policy) {
    raise EventStreamError::ReusePolicyMismatch
  }
  let element = match self.interning {
    Disabled =>
      BufferedTreeMaterializer::reuse_node(
        PlainMaterializer::{ },
        node,
        self.policy,
      )
    Tokens(interner) =>
      BufferedTreeMaterializer::reuse_node(
        TokenInternedMaterializer(interner),
        node,
        self.policy,
      )
    Full(interner, node_interner) =>
      BufferedTreeMaterializer::reuse_node(
        FullyInternedMaterializer::{ interner, node_interner, },
        node,
        self.policy,
      )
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
/// Build a concrete syntax tree from a flat event slice.
/// `root_kind` is the kind of the implicit root node (e.g., SourceFile).
pub fn build_tree(
  events : ArrayView[ParseEvent],
  root_kind : RawKind,
  policy~ : CstMetadataPolicy,
  interning~ : Interning = Disabled,
) -> CstNode raise EventStreamError {
  build_tree_from_view(events, root_kind, policy, interning)
}

///|
pub extend ParseEvent with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend ParseEvent with Eq::{not_equal, equal}
