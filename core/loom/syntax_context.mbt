///|
/// Control-flow signal to roll back a speculative `try_parse` attempt.
pub(all) suberror Backtrack

///|
/// Control-flow signal to unwind to the nearest `recover` boundary.
pub(all) suberror Recover

///|
/// Handle to a completed syntax node that can be wrapped via `SyntaxContext::wrap`.
///
/// ### Marker lifetime contract (see #312)
///
/// - A `CompletedMarker` is bound to the specific node event emitted by `node`,
///   `wrap`, or `recover` in the active `SyntaxContext`.
/// - Markers created inside `lookahead` have no backing event and cannot be
///   passed to `wrap`.
/// - A marker created *before* a `try_parse` remains valid if that `try_parse`
///   speculatively wraps it and later rolls back on `Backtrack`: rollback
///   restores the marker's `forward_parent` to `None`, so it may be wrapped
///   again on a subsequent attempt.
/// - Only the **most recently completed node at the current nesting level**
///   may be passed to `wrap` (tokens/trivia and `lookahead` between completion
///   and `wrap` are allowed). This single rule prevents cross-nested
///   `Start`/`Finish` events, markers escaped from already-closed child nodes,
///   markers swallowed by an earlier `wrap`, and double-wrapping.
/// - A marker created *inside* a `try_parse` (or an empty unwound `node` or
///   `wrap`) becomes stale as soon as its event is truncated, even if a later
///   event occupies the same buffer index within the same `SyntaxContext`.
///   Passing any stale, lookahead-created, outer-node, escaped-child,
///   non-latest, or already-wrapped marker to `wrap` aborts immediately.
///   (Detection is scoped to a single `SyntaxContext`; markers must never be
///   passed across separate parses.)
#valtype
struct CompletedMarker {
  /// Event buffer index, or `-1` when created inside `lookahead`.
  pos : Int32
  /// Monotonic per-context node id, or `-1` when created inside `lookahead`.
  marker_id : Int32
  start_offset : Int32
  start_tok_pos : Int32
  lookahead_end : Int32
  max_checked_depth : Int32
  start_diag_events : Int32
  start_depth_events : Int32
  asked : NameSet
}

///|
fn CompletedMarker::lookahead(
  start_offset~ : Int32,
  start_tok_pos~ : Int32,
  lookahead_end~ : Int32,
  max_checked_depth~ : Int32,
  start_diag_events~ : Int32,
  start_depth_events~ : Int32,
) -> CompletedMarker {
  {
    pos: -1,
    marker_id: -1,
    start_offset,
    start_tok_pos,
    lookahead_end,
    max_checked_depth,
    start_diag_events,
    start_depth_events,
    asked: NameSet::empty(),
  }
}

///|
priv enum RawEvent[S, N] {
  Start(kind~ : @seam.RawKind, forward_parent~ : Int32?, marker_id~ : Int32)
  WrapStart(
    kind~ : @seam.RawKind,
    forward_parent~ : Int32?,
    child_pos~ : Int32,
    marker_id~ : Int32,
  )
  Reuse(
    node~ : @seam.CstNode,
    meta~ : ReuseMeta[S, N],
    forward_parent~ : Int32?,
    marker_id~ : Int32,
  )
  Finish(
    state~ : S,
    node_key~ : N?,
    lookahead_len~ : Int32,
    token_count~ : Int32,
    depth_check_reach~ : Int32,
    has_diagnostics~ : Bool,
    asked~ : NameSet,
  )
  Token(@seam.RawKind, StringView)
  SyntheticZeroWidth(@seam.RawKind)
  Tombstone
}

///|
/// Return `(marker_id, forward_parent)` for wrappable events (`Start`,
/// `WrapStart`, `Reuse`), or `None` for non-wrappable events.
fn[S, N] RawEvent::wrappable_header(self : RawEvent[S, N]) -> (Int32, Int32?)? {
  match self {
    Start(forward_parent~, marker_id~, ..)
    | WrapStart(forward_parent~, marker_id~, ..)
    | Reuse(forward_parent~, marker_id~, ..) =>
      Some((marker_id, forward_parent))
    _ => None
  }
}

///|
/// Return a copy of a wrappable event with `forward_parent` replaced.
fn[S, N] RawEvent::with_forward_parent(
  self : RawEvent[S, N],
  forward_parent : Int32?,
) -> RawEvent[S, N] {
  match self {
    Start(kind~, marker_id~, ..) => Start(kind~, forward_parent~, marker_id~)
    WrapStart(kind~, child_pos~, marker_id~, ..) =>
      WrapStart(kind~, forward_parent~, child_pos~, marker_id~)
    Reuse(node~, meta~, marker_id~, ..) =>
      Reuse(node~, meta~, forward_parent~, marker_id~)
    _ =>
      abort(
        "internal invariant violated: with_forward_parent called on non-wrappable event",
      )
  }
}

///|
/// Return a copy of a `Start` event with `kind` replaced.
fn[S, N] RawEvent::with_kind(
  self : RawEvent[S, N],
  kind : @seam.RawKind,
) -> RawEvent[S, N] {
  match self {
    Start(forward_parent~, marker_id~, ..) =>
      Start(kind~, forward_parent~, marker_id~)
    _ =>
      abort("internal invariant violated: with_kind called on non-Start event")
  }
}

///|
priv enum TriviaMatcher {
  NoTrivia
  SingleTrivia(@seam.RawKind)
  MultiTrivia
}

///|
/// Structured, error-polymorphic parsing context passed to grammar rules.
///
/// `S` is the grammar's inherited context state (`Unit` for stateless grammars)
/// and `N` is an optional node-local reuse key (`Unit` when unused). Every node
/// records the active `state` and any `key` passed to `node`/`recover`, and
/// reuses an earlier node only when both match by `Eq`. Both `S` and `N` are
/// retained in reuse metadata across edits, so they must be immutable (do not
/// embed mutable caches in them).
struct SyntaxContext[T, K, S, N] {
  source_id : @diagnostic.SourceId
  source : String
  tokens : ArrayView[TokenInfo[T]]
  starts : ArrayView[Int32]
  mut pos : Int32
  events : Array[RawEvent[S, N]]
  diagnostics : Array[@diagnostic.Diagnostic]
  max_errors : Int32
  max_depth : Int32?
  mut error_limit_reached : Bool
  mut diagnostic_events : Int32
  mut depth_limit_events : Int32
  mut state : S
  lookahead_stack : Array[Int32]
  depth_check_stack : Array[Int32]
  policy : @seam.SyntaxPolicy
  trivia_matcher : TriviaMatcher
  token_raw_kind : (T) -> @seam.RawKind
  reuse : ReuseCursor[S, N]?
  defined_names : Set[String]
  collecting : Bool
  /// Names that the innermost open node, or anything inside it, asked for so
  /// far. A rollback keeps them: giving up may have depended on the answers.
  mut asked : NameSet
  mut reuse_count : Int32
  mut lookahead_depth : Int32
  mut wrap_count : Int32
  mut next_marker_id : Int32
  mut last_completed_marker_id : Int32
  _marker : K?
}

///|
fn trivia_matcher_from_policy(policy : @seam.SyntaxPolicy) -> TriviaMatcher {
  let kinds = policy.trivia_kinds()
  match kinds.length() {
    0 => NoTrivia
    1 => SingleTrivia(kinds[0])
    _ => MultiTrivia
  }
}

///|
fn[T, K, S, N] SyntaxContext::SyntaxContext(
  source_id : @diagnostic.SourceId,
  source : String,
  lex : SessionLexResult[T],
  initial_state : S,
  max_errors : Int32,
  max_depth : Int32?,
  policy : @seam.SyntaxPolicy,
  trivia_matcher : TriviaMatcher,
  token_raw_kind : (T) -> @seam.RawKind,
  reuse? : ReuseCursor[S, N],
  defined_names~ : Set[String] = Set([]),
  collecting~ : Bool = false,
) -> SyntaxContext[T, K, S, N] {
  let diags : Array[@diagnostic.Diagnostic] = []
  for d in lex.diagnostics.items() {
    diags.push(d)
  }
  {
    source_id,
    source,
    tokens: lex.tokens,
    starts: lex.starts,
    pos: 0,
    events: [],
    diagnostics: diags,
    max_errors,
    max_depth,
    error_limit_reached: false,
    diagnostic_events: 0,
    depth_limit_events: 0,
    state: initial_state,
    lookahead_stack: [],
    depth_check_stack: [],
    policy,
    trivia_matcher,
    token_raw_kind,
    reuse,
    defined_names,
    collecting,
    asked: NameSet::empty(),
    reuse_count: 0,
    lookahead_depth: 0,
    wrap_count: 0,
    next_marker_id: 0,
    last_completed_marker_id: -1,
    _marker: None,
  }
}

///|
fn[T, K, S, N] SyntaxContext::alloc_marker_id(
  self : SyntaxContext[T, K, S, N],
) -> Int32 {
  let id = self.next_marker_id
  self.next_marker_id += 1
  id
}

///|
fn[T, K, S, N] SyntaxContext::emit_finish(
  self : SyntaxContext[T, K, S, N],
  state~ : S,
  node_key~ : N?,
  start_offset~ : Int32,
  start_tok_pos~ : Int32,
  entry_depth~ : Int32,
  lookahead_end~ : Int32,
  max_checked_depth~ : Int32,
  has_diagnostics~ : Bool,
  outer_asked~ : NameSet,
) -> Unit {
  let depth_check_reach = if max_checked_depth > entry_depth {
    max_checked_depth - entry_depth
  } else {
    0
  }
  self.events.push(
    Finish(
      state~,
      node_key~,
      lookahead_len=lookahead_end - start_offset,
      token_count=self.pos - start_tok_pos,
      depth_check_reach~,
      has_diagnostics~,
      asked=self.asked,
    ),
  )
  self.asked = self.asked.union(outer_asked)
}

///|
/// Unwind an open `node` or `wrap` on error: cancel cleanly if no child events
/// were emitted, otherwise close as a partial node (`has_diagnostics = true`)
/// so consumed tokens remain lossless.
fn[T, K, S, N] SyntaxContext::unwind_open_node(
  self : SyntaxContext[T, K, S, N],
  event_pos~ : Int32,
  saved_wraps~ : Int32,
  saved_last_completed~ : Int32,
  marker_id~ : Int32,
  track_depth~ : Bool,
  state~ : S,
  node_key~ : N?,
  start_offset~ : Int32,
  start_tok_pos~ : Int32,
  entry_depth~ : Int32,
  outer_asked~ : NameSet,
) -> Unit {
  let lookahead_end = self.pop_lookahead()
  let max_checked_depth = if track_depth { self.pop_depth_check() } else { -1 }
  if self.events.length() == event_pos + 1 {
    self.truncate_events(event_pos, saved_wraps)
    self.asked = self.asked.union(outer_asked)
    self.last_completed_marker_id = saved_last_completed
  } else {
    self.emit_finish(
      state~,
      node_key~,
      start_offset~,
      start_tok_pos~,
      entry_depth~,
      lookahead_end~,
      max_checked_depth~,
      has_diagnostics=true,
      outer_asked~,
    )
    self.last_completed_marker_id = marker_id
  }
}

///|
/// Truncate `self.events` back to `target_len`, restoring `forward_parent`
/// to `None` on any surviving event (`< target_len`) that was wrapped by a
/// `WrapStart` inside `[target_len, self.events.length())`.
fn[T, K, S, N] SyntaxContext::truncate_events(
  self : SyntaxContext[T, K, S, N],
  target_len : Int32,
  target_wraps : Int32,
) -> Unit {
  if self.wrap_count > target_wraps {
    for i = self.events.length() - 1; i >= target_len; i = i - 1 {
      match self.events[i] {
        WrapStart(child_pos~, ..) if child_pos < target_len =>
          self.events[child_pos] = self.events[child_pos].with_forward_parent(
            None,
          )
        _ => ()
      }
    }
    self.wrap_count = target_wraps
  }
  self.events.truncate(target_len)
}

///|
fn[T, K, S, N] SyntaxContext::record_lookahead_end(
  self : SyntaxContext[T, K, S, N],
  end_offset : Int32,
) -> Unit {
  let n = self.lookahead_stack.length()
  if n > 0 && end_offset > self.lookahead_stack[n - 1] {
    self.lookahead_stack[n - 1] = end_offset
  }
}

///|
fn[T, K, S, N] SyntaxContext::record_token_peek(
  self : SyntaxContext[T, K, S, N],
  idx : Int32,
) -> Unit {
  let end_offset = if idx < self.tokens.length() {
    self.starts[idx] + self.tokens[idx].len
  } else {
    self.source.length()
  }
  self.record_lookahead_end(end_offset)
}

///|
fn[T, K, S, N] SyntaxContext::pop_lookahead(
  self : SyntaxContext[T, K, S, N],
) -> Int32 {
  let top = match self.lookahead_stack.pop() {
    Some(v) => v
    None => abort("internal invariant violated: lookahead_stack underflow")
  }
  self.record_lookahead_end(top)
  top
}

///|
fn[T, K, S, N] SyntaxContext::record_depth_check(
  self : SyntaxContext[T, K, S, N],
  depth : Int32,
) -> Unit {
  let n = self.depth_check_stack.length()
  if n > 0 && depth > self.depth_check_stack[n - 1] {
    self.depth_check_stack[n - 1] = depth
  }
}

///|
fn[T, K, S, N] SyntaxContext::pop_depth_check(
  self : SyntaxContext[T, K, S, N],
) -> Int32 {
  let top = match self.depth_check_stack.pop() {
    Some(v) => v
    None => abort("internal invariant violated: depth_check_stack underflow")
  }
  self.record_depth_check(top)
  top
}

///|
fn[T, K, S, N] SyntaxContext::current_byte_offset(
  self : SyntaxContext[T, K, S, N],
) -> Int32 {
  if self.pos < self.starts.length() {
    self.starts[self.pos]
  } else {
    self.source.length()
  }
}

///|
fn[T, K, S, N] SyntaxContext::advance_reused(
  self : SyntaxContext[T, K, S, N],
  token_count : Int32,
  target_len : Int32,
) -> Bool {
  let next_pos = self.pos + token_count
  let len = self.tokens.length()
  if next_pos > len {
    return false
  }
  let target_end = self.current_byte_offset() + target_len
  let reached = if next_pos < len {
    self.starts[next_pos]
  } else {
    self.source.length()
  }
  if reached == target_end {
    self.pos = next_pos
    true
  } else {
    false
  }
}

///|
fn[T, K, S, N] SyntaxContext::is_trivia_raw(
  self : SyntaxContext[T, K, S, N],
  raw : @seam.RawKind,
) -> Bool {
  match self.trivia_matcher {
    NoTrivia => false
    SingleTrivia(k) => raw == k
    MultiTrivia => self.policy.is_trivia(raw)
  }
}

///|
fn[T, K, S, N] SyntaxContext::is_trivia_token(
  self : SyntaxContext[T, K, S, N],
  tok : T,
) -> Bool {
  match self.trivia_matcher {
    NoTrivia => false
    SingleTrivia(k) => (self.token_raw_kind)(tok) == k
    MultiTrivia => self.policy.is_trivia((self.token_raw_kind)(tok))
  }
}

///|
fn[T, K, S, N] SyntaxContext::next_non_trivia_index(
  self : SyntaxContext[T, K, S, N],
  from : Int32,
) -> Int32 {
  if self.trivia_matcher is NoTrivia {
    return from
  }
  let mut i = from
  let len = self.tokens.length()
  while i < len && self.is_trivia_token(self.tokens[i].token) {
    i += 1
  }
  i
}

///|
/// Exactly the code units token `idx` covers.
///
/// A lexer may end a token between the halves of a surrogate pair. `String`
/// slicing would round such a boundary inward and drop a half, so this takes a
/// raw code-unit view. `SessionLexResult` guarantees that every token lies inside
/// `source`, which is what `unsafe_view` requires.
fn[T, K, S, N] SyntaxContext::token_text(
  self : SyntaxContext[T, K, S, N],
  idx : Int32,
) -> StringView {
  let start = self.starts[idx]
  self.source.unsafe_view(start~, end=start + self.tokens[idx].len)
}

///|
fn[T, K, S, N] SyntaxContext::flush_leading_trivia(
  self : SyntaxContext[T, K, S, N],
) -> Unit {
  if self.trivia_matcher is NoTrivia {
    return
  }
  let len = self.tokens.length()
  if self.lookahead_depth > 0 {
    while self.pos < len && self.is_trivia_token(self.tokens[self.pos].token) {
      self.pos += 1
    }
    return
  }
  while self.pos < len {
    let info = self.tokens[self.pos]
    let raw = (self.token_raw_kind)(info.token)
    if !self.is_trivia_raw(raw) {
      break
    }
    let text = self.token_text(self.pos)
    self.events.push(Token(raw, text))
    self.pos += 1
  }
}

///|
fn[T, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::try_reuse_node(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  node_key : N?,
) -> CompletedMarker? {
  guard self.reuse is Some(reuse) else { return None }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  let current_depth = self.lookahead_stack.length()
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  guard reuse.find_reusable(
      start_offset,
      raw_kind,
      self.state,
      node_key,
      current_depth,
      self.max_depth,
    )
    is Some(reused) else {
    return None
  }
  guard self.advance_reused(reused.meta.token_count, reused.node.text_len()) else {
    return None
  }
  self.record_lookahead_end(reused.lookahead_end)
  self.asked = self.asked.union(reused.meta.asked)
  let max_checked_depth = if reused.meta.depth_check_reach > 0 {
    let propagated = current_depth + reused.meta.depth_check_reach
    self.record_depth_check(propagated)
    propagated
  } else {
    -1
  }
  let ev_pos = self.events.length()
  let marker_id = self.alloc_marker_id()
  self.events.push(
    Reuse(node=reused.node, meta=reused.meta, forward_parent=None, marker_id~),
  )
  self.reuse_count += 1
  self.last_completed_marker_id = marker_id
  Some({
    pos: ev_pos,
    marker_id,
    start_offset,
    start_tok_pos,
    lookahead_end: reused.lookahead_end,
    max_checked_depth,
    start_diag_events: self.diagnostic_events,
    start_depth_events: self.depth_limit_events,
    asked: reused.meta.asked,
  })
}

///|
/// Completed result of an incremental parse revision, including the reuse
/// metadata needed by the next edit.
priv struct ParsedRevision[S, N] {
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  reuse_meta : ReuseMeta[S, N]
}

///|
fn[T, K, S, N] SyntaxContext::collect_wrapper_kinds(
  self : SyntaxContext[T, K, S, N],
  first_parent : Int32,
  wrapper_kinds : Array[@seam.RawKind],
) -> Unit {
  for parent_index = first_parent {
    match self.events[parent_index] {
      WrapStart(kind=parent_kind, forward_parent=Some(outer_parent), ..) => {
        wrapper_kinds.push(parent_kind)
        self.events[parent_index] = Tombstone
        continue outer_parent
      }
      WrapStart(kind=parent_kind, forward_parent=None, ..) => {
        wrapper_kinds.push(parent_kind)
        self.events[parent_index] = Tombstone
        break
      }
      _ =>
        abort(
          "internal invariant violated: forward_parent does not point to WrapStart",
        )
    }
  }
}

///|
/// Build the CST directly from `self.events` via `@seam.TreeBuilder` in a single
/// pass (updating `meta_builder` in lockstep when incremental reuse is active),
/// without allocating an intermediate event buffer.
fn[T, K : SyntaxKinds, S, N] SyntaxContext::build_syntax_tree(
  self : SyntaxContext[T, K, S, N],
  meta_builder : ReuseMetaBuilder[S, N]?,
  interning~ : @seam.Interning = Disabled,
) -> @seam.SyntaxNode {
  let builder = @seam.TreeBuilder(K::root(), policy=self.policy, interning~)
  let wrapper_kinds : Array[@seam.RawKind] = []
  fn emit_start(kind : @seam.RawKind) -> Unit {
    builder.start_node(kind)
    if meta_builder is Some(mb) {
      mb.open_node()
    }
  }
  let cst = try {
    for i in 0..<self.events.length() {
      match self.events[i] {
        Start(kind~, forward_parent=None, ..) => emit_start(kind)
        Start(kind~, forward_parent=Some(first_parent), ..) => {
          wrapper_kinds.clear()
          wrapper_kinds.push(kind)
          self.collect_wrapper_kinds(first_parent, wrapper_kinds)
          wrapper_kinds.rev_each(emit_start)
        }
        WrapStart(..) =>
          abort("internal invariant violated: unconsumed WrapStart event")
        Reuse(node~, meta~, forward_parent~, ..) => {
          if forward_parent is Some(first_parent) {
            wrapper_kinds.clear()
            self.collect_wrapper_kinds(first_parent, wrapper_kinds)
            wrapper_kinds.rev_each(emit_start)
          }
          builder.reuse_node(node)
          if meta_builder is Some(mb) {
            mb.record_reused_node(meta, node.text_len())
          }
        }
        Tombstone => ()
        Finish(
          state~,
          node_key~,
          lookahead_len~,
          token_count~,
          depth_check_reach~,
          has_diagnostics~,
          asked~,
        ) => {
          builder.finish_node()
          if meta_builder is Some(mb) {
            mb.close_node(
              state~,
              node_key~,
              lookahead_len~,
              token_count~,
              depth_check_reach~,
              has_diagnostics~,
              asked~,
            )
          }
        }
        Token(kind, text) => {
          builder.token(kind, text)
          if meta_builder is Some(mb) {
            mb.record_token(text.length())
          }
        }
        SyntheticZeroWidth(kind) => {
          builder.placeholder_token(kind)
          if meta_builder is Some(mb) {
            mb.record_token(0)
          }
        }
      }
    }
    builder.finish()
  } catch {
    err => abort("internal CST tree builder error: " + @debug.to_string(err))
  }
  @seam.SyntaxNode(cst)
}

///|
/// Finalize a one-shot parse without constructing incremental reuse metadata.
fn[T, K : SyntaxKinds, S, N] SyntaxContext::finish_once(
  self : SyntaxContext[T, K, S, N],
) -> (@seam.SyntaxNode, DiagnosticSet) {
  self.flush_leading_trivia()
  (self.build_syntax_tree(None), DiagnosticSet::from_array(self.diagnostics))
}

///|
/// Finalize an incremental parse revision and build `ReuseMeta` for the next edit.
fn[T, K : SyntaxKinds, S, N] SyntaxContext::finish_incremental(
  self : SyntaxContext[T, K, S, N],
  reuse_threshold : Int32,
  interner : @seam.TokenInterner,
) -> ParsedRevision[S, N] {
  self.flush_leading_trivia()
  let meta_builder : ReuseMetaBuilder[S, N] = ReuseMetaBuilder(reuse_threshold)
  {
    syntax: self.build_syntax_tree(
      Some(meta_builder),
      interning=Tokens(interner),
    ),
    diagnostics: DiagnosticSet::from_array(self.diagnostics),
    reuse_count: self.reuse_count,
    reuse_meta: meta_builder.finish_root(self.state, self.tokens.length()),
  }
}

// --- Lookahead & inspection ---

///|
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek(
  self : SyntaxContext[T, K, S, N],
) -> T {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  if idx < self.tokens.length() {
    self.tokens[idx].token
  } else {
    T::eof()
  }
}

///|
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek_ahead(
  self : SyntaxContext[T, K, S, N],
  offset : Int32,
) -> T {
  let mut idx = self.next_non_trivia_index(self.pos)
  let mut remaining = offset
  let len = self.tokens.length()
  while remaining > 0 && idx < len {
    idx = self.next_non_trivia_index(idx + 1)
    remaining -= 1
  }
  self.record_token_peek(idx)
  if idx < len {
    self.tokens[idx].token
  } else {
    T::eof()
  }
}

///|
pub fn[T : TokenKinds, K, S, N] SyntaxContext::peek_past(
  self : SyntaxContext[T, K, S, N],
  skip : (T) -> Bool,
) -> T {
  let mut idx = self.next_non_trivia_index(self.pos)
  let len = self.tokens.length()
  while idx < len && skip(self.tokens[idx].token) {
    idx = self.next_non_trivia_index(idx + 1)
  }
  self.record_token_peek(idx)
  if idx < len {
    self.tokens[idx].token
  } else {
    T::eof()
  }
}

///|
#inline
pub fn[T : TokenKinds, K, S, N] SyntaxContext::at(
  self : SyntaxContext[T, K, S, N],
  token : T,
  immediately~ : Bool = false,
) -> Bool {
  if immediately {
    self.record_token_peek(self.pos)
    if self.pos < self.tokens.length() {
      self.tokens[self.pos].token == token
    } else {
      token == T::eof()
    }
  } else {
    self.peek() == token
  }
}

///|
pub fn[T : TokenKinds, K, S, N] SyntaxContext::at_eof(
  self : SyntaxContext[T, K, S, N],
) -> Bool {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  idx >= self.tokens.length() || self.tokens[idx].token == T::eof()
}

///|
pub fn[T, K, S, N] SyntaxContext::current_text(
  self : SyntaxContext[T, K, S, N],
) -> StringView {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  if idx < self.tokens.length() {
    self.token_text(idx)
  } else {
    self.source[self.source.length():]
  }
}

///|
pub fn[T, K, S, N] SyntaxContext::current_range(
  self : SyntaxContext[T, K, S, N],
) -> @diagnostic.TextRange {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  let (start, end) = if idx < self.tokens.length() {
    let s = self.starts[idx]
    (s, s + self.tokens[idx].len)
  } else {
    let e = self.source.length()
    (e, e)
  }
  @diagnostic.TextRange::from_offsets(start, end) catch {
    _ => abort("unreachable: validated token range")
  }
}

// --- Parser state & nesting limit ---

///|
/// Return the active parser state recorded for node reuse.
pub fn[T, K, S, N] SyntaxContext::state(self : SyntaxContext[T, K, S, N]) -> S {
  self.state
}

///|
/// Run `body` with `state` replacing the active parser state, restoring the
/// previous state when `body` returns or raises.
pub fn[T, K, S, N, R] SyntaxContext::with_state(
  self : SyntaxContext[T, K, S, N],
  state : S,
  body : () -> R raise?,
) -> R raise? {
  let saved = self.state
  self.state = state
  defer {
    self.state = saved
  }
  body()
}

///|
/// Return `true` when open CST node nesting exceeds the language's `max_depth`.
///
/// Loom tracks the deepest node depth checked inside every reusable subtree
/// and rejects reuse whenever placing that subtree at the current depth would
/// reach beyond `max_depth`.
pub fn[T, K, S, N] SyntaxContext::depth_exceeded(
  self : SyntaxContext[T, K, S, N],
) -> Bool {
  match self.max_depth {
    Some(limit) => {
      let depth = self.lookahead_stack.length()
      self.record_depth_check(depth)
      if depth > limit {
        // Record exceeding the limit even inside `lookahead` or `try_parse`:
        // an enclosing node whose structure branched on this observation must
        // not be reused at a shallower depth.
        self.depth_limit_events += 1
        true
      } else {
        false
      }
    }
    None => false
  }
}

// --- Token consumption & placeholders ---

///|
#inline
fn[T, K : SyntaxKinds, S, N] SyntaxContext::emit_current_token(
  self : SyntaxContext[T, K, S, N],
  kind : K?,
) -> Unit {
  let info = self.tokens[self.pos]
  let start = self.starts[self.pos]
  self.record_lookahead_end(start + info.len)
  if self.lookahead_depth == 0 {
    let raw = match kind {
      Some(k) => @seam.ToRawKind::to_raw(k)
      None => (self.token_raw_kind)(info.token)
    }
    let text = self.token_text(self.pos)
    self.events.push(Token(raw, text))
  }
  self.pos += 1
}

///|
#inline
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::bump(
  self : SyntaxContext[T, K, S, N],
  kind? : K,
) -> Unit {
  self.flush_leading_trivia()
  if self.pos < self.tokens.length() {
    self.emit_current_token(kind)
  }
}

///|
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::bump_as_error(
  self : SyntaxContext[T, K, S, N],
) -> Unit {
  self.bump(kind=K::error())
}

///|
#inline
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::eat(
  self : SyntaxContext[T, K, S, N],
  token : T,
  kind? : K,
  immediately~ : Bool = false,
) -> Bool {
  if immediately {
    if self.at(token, immediately=true) && self.pos < self.tokens.length() {
      self.emit_current_token(kind)
      true
    } else {
      false
    }
  } else if self.at(token) && !self.at_eof() {
    self.bump(kind?)
    true
  } else {
    false
  }
}

///|
#inline
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::expect(
  self : SyntaxContext[T, K, S, N],
  token : T,
  kind? : K,
  immediately~ : Bool = false,
) -> Unit {
  if token == T::eof() && self.at(token, immediately~) {
    if !immediately {
      self.flush_leading_trivia()
    }
    return
  }
  if !self.eat(token, kind?, immediately~) {
    self.error_expected(Show::to_string(token))
  }
}

///|
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::insert_empty(
  self : SyntaxContext[T, K, S, N],
  kind : K,
) -> Unit {
  if self.lookahead_depth == 0 {
    self.events.push(SyntheticZeroWidth(@seam.ToRawKind::to_raw(kind)))
  }
}

// --- Structured nodes, backtracking & recovery ---

///|
priv struct OpenNode[S, N] {
  start_pos : Int32
  start_wraps : Int32
  saved_last_completed : Int32
  marker_id : Int32
  track_depth : Bool
  node_state : S
  node_key : N?
  start_offset : Int32
  start_tok_pos : Int32
  entry_depth : Int32
  start_diag_events : Int32
  start_depth_events : Int32
  outer_asked : NameSet
  initial_raw : @seam.RawKind
  lookahead_only : Bool
}

///|
fn[T, K : SyntaxKinds, S, N] SyntaxContext::open_node(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  key : N?,
) -> OpenNode[S, N] {
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  let entry_depth = self.lookahead_stack.length()
  let node_state = self.state
  let track_depth = self.max_depth is Some(_)
  self.lookahead_stack.push(start_offset)
  if track_depth {
    self.depth_check_stack.push(-1)
  }
  let start_diag_events = self.diagnostic_events
  let start_depth_events = self.depth_limit_events
  let outer_asked = self.asked
  let initial_raw = @seam.ToRawKind::to_raw(kind)
  if self.lookahead_depth > 0 {
    return {
      start_pos: 0,
      start_wraps: 0,
      saved_last_completed: -1,
      marker_id: -1,
      track_depth,
      node_state,
      node_key: key,
      start_offset,
      start_tok_pos,
      entry_depth,
      start_diag_events,
      start_depth_events,
      outer_asked,
      initial_raw,
      lookahead_only: true,
    }
  }
  self.asked = NameSet::empty()
  let start_pos = self.events.length()
  let start_wraps = self.wrap_count
  let saved_last_completed = self.last_completed_marker_id
  let marker_id = self.alloc_marker_id()
  self.events.push(Start(kind=initial_raw, forward_parent=None, marker_id~))
  self.last_completed_marker_id = -1
  {
    start_pos,
    start_wraps,
    saved_last_completed,
    marker_id,
    track_depth,
    node_state,
    node_key: key,
    start_offset,
    start_tok_pos,
    entry_depth,
    start_diag_events,
    start_depth_events,
    outer_asked,
    initial_raw,
    lookahead_only: false,
  }
}

///|
fn[T, K, S, N] SyntaxContext::unwind_node(
  self : SyntaxContext[T, K, S, N],
  open : OpenNode[S, N],
) -> Unit {
  if open.lookahead_only {
    ignore(self.pop_lookahead())
    if open.track_depth {
      ignore(self.pop_depth_check())
    }
    return
  }
  self.unwind_open_node(
    event_pos=open.start_pos,
    saved_wraps=open.start_wraps,
    saved_last_completed=open.saved_last_completed,
    marker_id=open.marker_id,
    track_depth=open.track_depth,
    state=open.node_state,
    node_key=open.node_key,
    start_offset=open.start_offset,
    start_tok_pos=open.start_tok_pos,
    entry_depth=open.entry_depth,
    outer_asked=open.outer_asked,
  )
}

///|
fn[T, K, S, N] SyntaxContext::close_node(
  self : SyntaxContext[T, K, S, N],
  open : OpenNode[S, N],
  final_raw : @seam.RawKind,
) -> CompletedMarker {
  let lookahead_end = self.pop_lookahead()
  let max_checked_depth = if open.track_depth {
    self.pop_depth_check()
  } else {
    -1
  }
  if open.lookahead_only {
    return CompletedMarker::lookahead(
      start_offset=open.start_offset,
      start_tok_pos=open.start_tok_pos,
      lookahead_end~,
      max_checked_depth~,
      start_diag_events=self.diagnostic_events,
      start_depth_events=self.depth_limit_events,
    )
  }
  if final_raw != open.initial_raw {
    self.events[open.start_pos] = self.events[open.start_pos].with_kind(
      final_raw,
    )
  }
  let asked = self.asked
  let has_diagnostics = self.diagnostic_events > open.start_diag_events ||
    self.depth_limit_events > open.start_depth_events
  self.emit_finish(
    state=open.node_state,
    node_key=open.node_key,
    start_offset=open.start_offset,
    start_tok_pos=open.start_tok_pos,
    entry_depth=open.entry_depth,
    lookahead_end~,
    max_checked_depth~,
    has_diagnostics~,
    outer_asked=open.outer_asked,
  )
  self.last_completed_marker_id = open.marker_id
  {
    pos: open.start_pos,
    marker_id: open.marker_id,
    start_offset: open.start_offset,
    start_tok_pos: open.start_tok_pos,
    lookahead_end,
    max_checked_depth,
    start_diag_events: open.start_diag_events,
    start_depth_events: open.start_depth_events,
    asked,
  }
}

///|
/// Parse a node, or reuse an earlier one matching `kind`, `ctx.state()`,
/// optional node-local `key`, lookahead span, and `max_depth`.
///
/// `key` applies only to this node and is never inherited by child nodes (use
/// `with_state` for inherited context). On reuse `body` does not run, so an
/// incremental parse matches a full parse only if:
///
/// - Nothing after the node depends on state that `body` writes unless it can
///   be restored or recomputed from the position after the node (or reported
///   inside the node).
/// - Everything `body` reads besides `kind` and tokens read through `ctx` is
///   determined by `ctx.state()`, `key`, `ctx.depth_exceeded()`, or
///   `ctx.is_defined(name)`. Do not
///   depend on untracked parameters, captured variables, or absolute offsets
///   such as `ctx.current_range()`: a reused node can move.
pub fn[T, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::node(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  key? : N,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  if self.lookahead_depth == 0 && self.try_reuse_node(kind, key) is Some(cm) {
    return cm
  }
  let open = self.open_node(kind, key)
  errdefer self.unwind_node(open)
  body()
  self.close_node(open, open.initial_raw)
}

///|
/// Parse a node whose final `SyntaxKind` is determined when `body` completes.
///
/// `reuse_kinds` must be non-empty: its elements are checked in order for
/// incremental reuse, and `reuse_kinds[0]` is used as the initial node kind
/// until `body` returns the final kind.
pub fn[T, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::node_as(
  self : SyntaxContext[T, K, S, N],
  reuse_kinds : ArrayView[K],
  key? : N,
  body : () -> K raise?,
) -> CompletedMarker raise? {
  guard reuse_kinds.length() > 0 else {
    abort("SyntaxContext::node_as requires at least one candidate kind")
  }
  if self.lookahead_depth == 0 {
    for candidate in reuse_kinds {
      if self.try_reuse_node(candidate, key) is Some(cm) {
        return cm
      }
    }
  }
  let open = self.open_node(reuse_kinds[0], key)
  errdefer self.unwind_node(open)
  let final_kind = body()
  self.close_node(open, @seam.ToRawKind::to_raw(final_kind))
}

///|
/// Wrap an already-completed child node in a new parent of `kind`.
///
/// `wrap` records `ctx.state()` with `node_key = None`. Do not share `kind`
/// between `wrap` and a `node` that carries a different `key` or state, or that
/// is parsed at the same place when the decision to wrap changes. That decision
/// is not recorded in the wrapper: if it depended on `ctx.is_defined` or on
/// tokens behind the wrapper, `node` could reuse a wrapper that is out of date.
///
/// `completed` must be the most recently completed node at the current nesting
/// level in this `SyntaxContext` (see `CompletedMarker` for the full lifetime
/// contract).
pub fn[T, K : SyntaxKinds, S, N] SyntaxContext::wrap(
  self : SyntaxContext[T, K, S, N],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  let entry_depth = self.lookahead_stack.length()
  let node_state = self.state
  let track_depth = self.max_depth is Some(_)
  if self.lookahead_depth > 0 {
    self.lookahead_stack.push(completed.lookahead_end)
    if track_depth {
      self.depth_check_stack.push(completed.max_checked_depth)
    }
    errdefer {
      ignore(self.pop_lookahead())
      if track_depth {
        ignore(self.pop_depth_check())
      }
    }
    body()
    let lookahead_end = self.pop_lookahead()
    let max_checked_depth = if track_depth {
      self.pop_depth_check()
    } else {
      -1
    }
    return CompletedMarker::lookahead(
      start_offset=completed.start_offset,
      start_tok_pos=completed.start_tok_pos,
      lookahead_end~,
      max_checked_depth~,
      start_diag_events=completed.start_diag_events,
      start_depth_events=completed.start_depth_events,
    )
  }
  let completed_pos = completed.pos
  if completed_pos < 0 {
    abort("wrap called on CompletedMarker created inside lookahead")
  }
  if completed.marker_id != self.last_completed_marker_id {
    abort(
      "wrap called on CompletedMarker that is not the latest completed node at the current level",
    )
  }
  let new_pos = self.events.length()
  if completed_pos >= new_pos {
    abort("wrap called on stale or invalid CompletedMarker")
  }
  let target_event = self.events[completed_pos]
  guard target_event.wrappable_header() is Some((marker_id, forward_parent)) else {
    abort("wrap called on stale or invalid CompletedMarker")
  }
  if marker_id != completed.marker_id {
    abort("wrap called on stale CompletedMarker")
  }
  if forward_parent is Some(_) {
    abort("wrap called on already-wrapped CompletedMarker")
  }
  let saved_wraps = self.wrap_count
  let saved_last_completed = self.last_completed_marker_id
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  let updated_child = target_event.with_forward_parent(Some(new_pos))
  let new_marker_id = self.alloc_marker_id()
  self.lookahead_stack.push(completed.lookahead_end)
  if track_depth {
    self.depth_check_stack.push(completed.max_checked_depth)
  }
  self.events.push(
    WrapStart(
      kind=raw_kind,
      forward_parent=None,
      child_pos=completed_pos,
      marker_id=new_marker_id,
    ),
  )
  self.wrap_count += 1
  self.events[completed_pos] = updated_child
  self.last_completed_marker_id = -1
  let start_diag_events = completed.start_diag_events
  let start_depth_events = completed.start_depth_events
  let outer_asked = self.asked
  self.asked = completed.asked
  errdefer self.unwind_open_node(
    event_pos=new_pos,
    saved_wraps~,
    saved_last_completed~,
    marker_id=new_marker_id,
    track_depth~,
    state=node_state,
    node_key=None,
    start_offset=completed.start_offset,
    start_tok_pos=completed.start_tok_pos,
    entry_depth~,
    outer_asked~,
  )
  body()
  let lookahead_end = self.pop_lookahead()
  let max_checked_depth = if track_depth { self.pop_depth_check() } else { -1 }
  let asked = self.asked
  let has_diagnostics = self.diagnostic_events > start_diag_events ||
    self.depth_limit_events > start_depth_events
  self.emit_finish(
    state=node_state,
    node_key=None,
    start_offset=completed.start_offset,
    start_tok_pos=completed.start_tok_pos,
    entry_depth~,
    lookahead_end~,
    max_checked_depth~,
    has_diagnostics~,
    outer_asked~,
  )
  self.last_completed_marker_id = new_marker_id
  {
    pos: new_pos,
    marker_id: new_marker_id,
    start_offset: completed.start_offset,
    start_tok_pos: completed.start_tok_pos,
    lookahead_end,
    max_checked_depth,
    start_diag_events,
    start_depth_events,
    asked,
  }
}

///|
/// Parse a node that skips to `sync_at` on `Recover`. `body` follows the reuse
/// rules of `node`, and so does `sync_at` if it differs between calls.
///
/// Any inner `node` or `wrap` that consumed tokens or emitted child events
/// before `Recover` is raised closes as a partial node (`has_diagnostics = true`)
/// so the CST remains lossless (`syntax.text() == source`) and partial syntax
/// is preserved. Empty unwound nodes are cancelled cleanly.
pub fn[T : TokenKinds, K : SyntaxKinds, S : Eq, N : Eq] SyntaxContext::recover(
  self : SyntaxContext[T, K, S, N],
  kind : K,
  sync_at~ : (T) -> Bool,
  key? : N,
  body : () -> Unit raise Recover,
) -> CompletedMarker {
  self.node(kind, key?, () => {
    body() catch {
      Recover => {
        self.diagnostic_events += 1
        ignore(self.skip_until(sync_at))
      }
    }
  })
}

///|
/// Run `body` speculatively, returning `None` and rolling back token position,
/// events (including any `forward_parent` links written to earlier markers by
/// `wrap`), diagnostics, and reuse counts if `body` raises `Backtrack`.
///
/// Any `CompletedMarker` created inside a rolled-back `try_parse` becomes
/// invalid and must not be passed to `wrap` afterwards (see `CompletedMarker`).
pub fn[T, K, S, N, R] SyntaxContext::try_parse(
  self : SyntaxContext[T, K, S, N],
  body : () -> R raise Backtrack,
) -> R? {
  let saved_pos = self.pos
  let saved_events = self.events.length()
  let saved_wraps = self.wrap_count
  let saved_last_completed = self.last_completed_marker_id
  let saved_diags = self.diagnostics.length()
  let saved_limit = self.error_limit_reached
  let saved_diag_events = self.diagnostic_events
  let saved_reuse = self.reuse_count
  Some(body()) catch {
    Backtrack => {
      self.pos = saved_pos
      self.truncate_events(saved_events, saved_wraps)
      self.last_completed_marker_id = saved_last_completed
      self.diagnostics.truncate(saved_diags)
      self.error_limit_reached = saved_limit
      self.diagnostic_events = saved_diag_events
      self.reuse_count = saved_reuse
      None
    }
  }
}

///|
pub fn[T, K, S, N, R] SyntaxContext::lookahead(
  self : SyntaxContext[T, K, S, N],
  body : () -> R raise?,
) -> R raise? {
  let saved_pos = self.pos
  self.lookahead_depth += 1
  defer {
    self.lookahead_depth -= 1
    self.pos = saved_pos
  }
  body()
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::skip_until(
  self : SyntaxContext[T, K, S, N],
  stop : (T) -> Bool,
) -> Int32 {
  let mut skipped = 0
  while !self.at_eof() && !stop(self.peek()) {
    self.bump_as_error()
    skipped += 1
  }
  skipped
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds, S, N] SyntaxContext::skip_until_balanced(
  self : SyntaxContext[T, K, S, N],
  open : (T) -> Bool,
  close : (T) -> Bool,
) -> Int32 {
  let mut depth = 0
  let mut skipped = 0
  while !self.at_eof() {
    let tok = self.peek()
    if open(tok) {
      depth += 1
      self.bump_as_error()
      skipped += 1
    } else if close(tok) {
      if depth == 0 {
        break
      }
      depth -= 1
      self.bump_as_error()
      skipped += 1
    } else {
      self.bump_as_error()
      skipped += 1
    }
  }
  skipped
}

// --- Diagnostics ---

///|
/// Return the caller-owned source identity for the current parse.
pub fn[T, K, S, N] SyntaxContext::source_id(
  self : SyntaxContext[T, K, S, N],
) -> @diagnostic.SourceId {
  self.source_id
}

///|
pub fn[T, K, S, N] SyntaxContext::report(
  self : SyntaxContext[T, K, S, N],
  diagnostic : @diagnostic.Diagnostic,
) -> Unit {
  if self.lookahead_depth > 0 {
    return
  }
  self.diagnostic_events += 1
  if self.error_limit_reached {
    return
  }
  if self.diagnostics.length() >= self.max_errors {
    self.error_limit_reached = true
    let end = self.source.length()
    self.diagnostics.push(
      make_diagnostic(
        self.source_id,
        "parser",
        end,
        end,
        "error limit reached; suppressing further diagnostics",
      ),
    )
    return
  }
  self.diagnostics.push(diagnostic)
}

///|
pub fn[T, K, S, N] SyntaxContext::error_at_current(
  self : SyntaxContext[T, K, S, N],
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.error_at(self.current_range(), message, code?)
}

///|
pub fn[T, K, S, N] SyntaxContext::error_at(
  self : SyntaxContext[T, K, S, N],
  range : @diagnostic.TextRange,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.report(
    make_diagnostic(
      self.source_id,
      "parser",
      range.start.value,
      range.end.value,
      message,
      code?,
    ),
  )
}

///|
pub fn[T, K, S, N] SyntaxContext::error_expected(
  self : SyntaxContext[T, K, S, N],
  expected : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.error_at_current("expected " + expected, code?)
}
