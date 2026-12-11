///|
/// Control-flow signal to roll back a speculative `try_parse` attempt.
pub(all) suberror Backtrack

///|
/// Control-flow signal to unwind to the nearest `recover` boundary.
pub(all) suberror Recover

///|
/// Handle to a completed syntax node that can be wrapped via `SyntaxContext::wrap`.
pub struct CompletedMarker {
  priv pos : Int32
  priv start_offset : Int32
  priv start_tok_pos : Int32
  priv lookahead_end : Int32
}

///|
/// Context key for context-sensitive subtree reuse.
#derive(Eq, Hash)
pub struct ReuseScope {
  priv hash : Int32
}

///|
pub fn[C : Hash] ReuseScope::ReuseScope(
  value : C,
  parent? : ReuseScope,
) -> ReuseScope {
  let hasher = Hasher()
  match parent {
    Some(p) => hasher.combine_int(p.hash)
    None => ()
  }
  value.hash_combine(hasher)
  { hash: hasher.finalize(), }
}

///|
priv enum RawEvent {
  Start(kind~ : @seam.RawKind, forward_parent~ : Int32?)
  Reuse(
    node~ : @seam.CstNode,
    meta~ : MetaNode,
    source_start~ : Int32,
    forward_parent~ : Int32?,
  )
  Finish(scope~ : ReuseScope?, lookahead_len~ : Int32, token_count~ : Int32)
  Token(@seam.RawKind, StringView)
  SyntheticZeroWidth(@seam.RawKind)
  Tombstone
}

///|
priv enum MetaChildSource {
  Reused(MetaNode)
  Fresh(MetaNodeDraft)
}

///|
priv struct MetaChildDraft {
  rel_offset : Int32
  text_len : Int32
  kind : @seam.RawKind
  source : MetaChildSource
}

///|
priv struct MetaNodeDraft {
  scope : ReuseScope?
  lookahead_len : Int32
  token_count : Int32
  children : Array[MetaChildDraft]
}

///|
priv struct MetaFrame {
  kind : @seam.RawKind
  start_rel_offset : Int32
  mut byte_len : Int32
  children : Array[MetaChildDraft]
}

///|
fn bind_repeat_group_children(
  rg : @seam.CstNode,
  slot : Int32,
  rg_start : Int32,
  draft_children : Array[MetaChildDraft],
  out : Array[MetaChild],
  mc_idx : Ref[Int32],
) -> Unit {
  for elem in rg.children() {
    match elem {
      Node(n) =>
        if n.kind() == @seam.repeat_group_kind {
          bind_repeat_group_children(
            n, slot, rg_start, draft_children, out, mc_idx,
          )
        } else {
          let i = mc_idx.val
          if i >= draft_children.length() {
            abort(
              "internal invariant violated: CST child exceeds MetaNode draft",
            )
          }
          let dc = draft_children[i]
          let meta = match dc.source {
            Reused(m) => m
            Fresh(child_draft) => bind_meta_tree(n, child_draft)
          }
          out.push({
            rel_offset: dc.rel_offset,
            text_len: dc.text_len,
            kind: dc.kind,
            cst_slot: slot,
            slot_rel_offset: rg_start,
            meta,
          })
          mc_idx.val = i + 1
        }
      Token(_) => ()
    }
  }
}

///|
fn bind_meta_tree(cst : @seam.CstNode, draft : MetaNodeDraft) -> MetaNode {
  let draft_children = draft.children
  if draft_children.is_empty() {
    return {
      scope: draft.scope,
      lookahead_len: draft.lookahead_len,
      token_count: draft.token_count,
      children: [],
    }
  }
  let out : Array[MetaChild] = Array(capacity=draft_children.length())
  let mc_idx : Ref[Int32] = Ref(0)
  let mut off = 0
  let cst_children = cst.children()
  for slot = 0; slot < cst_children.length(); slot = slot + 1 {
    match cst_children[slot] {
      Token(t) => off += t.text_len()
      Node(n) => {
        let len = n.text_len()
        if n.kind() == @seam.repeat_group_kind {
          bind_repeat_group_children(n, slot, off, draft_children, out, mc_idx)
        } else {
          let i = mc_idx.val
          if i >= draft_children.length() {
            abort(
              "internal invariant violated: CST child exceeds MetaNode draft",
            )
          }
          let dc = draft_children[i]
          let meta = match dc.source {
            Reused(m) => m
            Fresh(child_draft) => bind_meta_tree(n, child_draft)
          }
          out.push({
            rel_offset: dc.rel_offset,
            text_len: dc.text_len,
            kind: dc.kind,
            cst_slot: slot,
            slot_rel_offset: off,
            meta,
          })
          mc_idx.val = i + 1
        }
        off += len
      }
    }
  }
  if mc_idx.val != draft_children.length() {
    abort("internal invariant violated: MetaNode draft child count mismatch")
  }
  {
    scope: draft.scope,
    lookahead_len: draft.lookahead_len,
    token_count: draft.token_count,
    children: ReadOnlyArray::from_array(out),
  }
}

///|
/// Structured, error-polymorphic parsing context passed to grammar rules.
pub struct SyntaxContext[T, K] {
  priv source_id : @diagnostic.SourceId
  priv source : String
  priv tokens : ReadOnlyArray[TokenInfo[T]]
  priv starts : ReadOnlyArray[Int32]
  priv mut pos : Int32
  priv events : Array[RawEvent]
  priv diagnostics : Array[@diagnostic.Diagnostic]
  priv max_errors : Int32
  priv mut error_limit_reached : Bool
  priv scope_stack : Array[ReuseScope]
  priv lookahead_stack : Array[Int32]
  priv policy : @seam.CstMetadataPolicy
  priv trivia_raw_kinds : ReadOnlyArray[@seam.RawKind]
  priv eof_raw_kind : @seam.RawKind
  priv reuse : ReuseCursor?
  priv mut reuse_count : Int32
  priv _marker : K?
}

///|
fn[T, K] SyntaxContext::new(
  source_id : @diagnostic.SourceId,
  source : String,
  lex : LexResult[T],
  max_errors : Int32,
  policy : @seam.CstMetadataPolicy,
  trivia_raw_kinds : ReadOnlyArray[@seam.RawKind],
  eof_raw_kind : @seam.RawKind,
  reuse? : ReuseCursor,
) -> SyntaxContext[T, K] {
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
    error_limit_reached: false,
    scope_stack: [],
    lookahead_stack: [],
    policy,
    trivia_raw_kinds,
    eof_raw_kind,
    reuse,
    reuse_count: 0,
    _marker: None,
  }
}

///|
fn[T, K] SyntaxContext::record_lookahead_end(
  self : SyntaxContext[T, K],
  end_offset : Int32,
) -> Unit {
  let n = self.lookahead_stack.length()
  if n > 0 && end_offset > self.lookahead_stack[n - 1] {
    self.lookahead_stack[n - 1] = end_offset
  }
}

///|
fn[T, K] SyntaxContext::record_token_peek(
  self : SyntaxContext[T, K],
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
fn[T, K] SyntaxContext::pop_lookahead(self : SyntaxContext[T, K]) -> Int32 {
  let top = match self.lookahead_stack.pop() {
    Some(v) => v
    None => abort("internal invariant violated: lookahead_stack underflow")
  }
  self.record_lookahead_end(top)
  top
}

///|
fn[T, K] SyntaxContext::current_scope(
  self : SyntaxContext[T, K],
) -> ReuseScope? {
  let len = self.scope_stack.length()
  if len == 0 {
    None
  } else {
    Some(self.scope_stack[len - 1])
  }
}

///|
fn[T, K] SyntaxContext::current_byte_offset(
  self : SyntaxContext[T, K],
) -> Int32 {
  if self.pos < self.starts.length() {
    self.starts[self.pos]
  } else {
    self.source.length()
  }
}

///|
fn[T, K] SyntaxContext::advance_reused(
  self : SyntaxContext[T, K],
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
fn[T : @seam.ToRawKind, K] SyntaxContext::is_trivia_token(
  self : SyntaxContext[T, K],
  tok : T,
) -> Bool {
  let len = self.trivia_raw_kinds.length()
  if len == 0 {
    return false
  }
  let raw = @seam.ToRawKind::to_raw(tok)
  if len == 1 {
    return raw == self.trivia_raw_kinds[0]
  }
  for k in self.trivia_raw_kinds {
    if k == raw {
      return true
    }
  }
  false
}

///|
fn[T : TokenKinds, K] SyntaxContext::next_non_trivia_index(
  self : SyntaxContext[T, K],
  from : Int32,
) -> Int32 {
  let mut i = from
  let len = self.tokens.length()
  while i < len && self.is_trivia_token(self.tokens[i].token) {
    i += 1
  }
  i
}

///|
fn[T : TokenKinds, K] SyntaxContext::flush_leading_trivia(
  self : SyntaxContext[T, K],
) -> Unit {
  let len = self.tokens.length()
  while self.pos < len && self.is_trivia_token(self.tokens[self.pos].token) {
    let info = self.tokens[self.pos]
    let start = self.starts[self.pos]
    let text = self.source[start:start + info.len]
    self.events.push(Token(@seam.ToRawKind::to_raw(info.token), text))
    self.pos += 1
  }
}

///|
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::try_reuse_node(
  self : SyntaxContext[T, K],
  kind : K,
) -> CompletedMarker? {
  let reuse = match self.reuse {
    Some(r) => r
    None => return None
  }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  let scope = self.current_scope()
  let (candidate, meta, new_lookahead_end) = match
    reuse.try_find(start_offset, raw_kind, scope) {
    Some(triple) => triple
    None => return None
  }
  if !self.advance_reused(meta.token_count, candidate.text_len()) {
    return None
  }
  self.record_lookahead_end(new_lookahead_end)
  let ev_pos = self.events.length()
  self.events.push(
    Reuse(node=candidate, meta~, source_start=start_offset, forward_parent=None),
  )
  self.reuse_count += 1
  Some({
    pos: ev_pos,
    start_offset,
    start_tok_pos,
    lookahead_end: new_lookahead_end,
  })
}

///|
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::finish(
  self : SyntaxContext[T, K],
) -> (@seam.SyntaxNode, DiagnosticSet, Int32, MetaNode) {
  self.flush_leading_trivia()
  let buf = @seam.EventBuffer::new()
  let frames : Array[MetaFrame] = [
    {
      kind: @seam.ToRawKind::to_raw(K::root()),
      start_rel_offset: 0,
      byte_len: 0,
      children: [],
    },
  ]
  let n = self.events.length()
  for i = 0; i < n; i = i + 1 {
    match self.events[i] {
      Start(kind=k, forward_parent~) => {
        let chain : Array[@seam.RawKind] = [k]
        let mut next = forward_parent
        while next is Some(parent_idx) {
          match self.events[parent_idx] {
            Start(kind=pk, forward_parent=fp) => {
              chain.push(pk)
              self.events[parent_idx] = Tombstone
              next = fp
            }
            _ => break
          }
        }
        for j = chain.length() - 1; j >= 0; j = j - 1 {
          buf.push(StartNode(chain[j]))
          let top = frames[frames.length() - 1]
          frames.push({
            kind: chain[j],
            start_rel_offset: top.byte_len,
            byte_len: 0,
            children: [],
          })
        }
      }
      Reuse(node~, meta~, source_start~, forward_parent~) => {
        let chain : Array[@seam.RawKind] = []
        let mut next = forward_parent
        while next is Some(parent_idx) {
          match self.events[parent_idx] {
            Start(kind=pk, forward_parent=fp) => {
              chain.push(pk)
              self.events[parent_idx] = Tombstone
              next = fp
            }
            _ => break
          }
        }
        for j = chain.length() - 1; j >= 0; j = j - 1 {
          buf.push(StartNode(chain[j]))
          let top = frames[frames.length() - 1]
          frames.push({
            kind: chain[j],
            start_rel_offset: top.byte_len,
            byte_len: 0,
            children: [],
          })
        }
        buf.push_parser_reuse_node_rebased(node, self.source, source_start)
        let top = frames[frames.length() - 1]
        let reused_len = node.text_len()
        top.children.push({
          rel_offset: top.byte_len,
          text_len: reused_len,
          kind: node.kind(),
          source: Reused(meta),
        })
        top.byte_len += reused_len
      }
      Tombstone => ()
      Finish(scope~, lookahead_len~, token_count~) => {
        buf.push(FinishNode)
        let frame = match frames.pop() {
          Some(f) => f
          None =>
            abort("internal invariant violated: MetaFrame stack underflow")
        }
        let draft : MetaNodeDraft = {
          scope,
          lookahead_len,
          token_count,
          children: frame.children,
        }
        let parent = frames[frames.length() - 1]
        parent.children.push({
          rel_offset: frame.start_rel_offset,
          text_len: frame.byte_len,
          kind: frame.kind,
          source: Fresh(draft),
        })
        parent.byte_len += frame.byte_len
      }
      Token(k, text) => {
        buf.push(Token(k, text))
        let top = frames[frames.length() - 1]
        top.byte_len += text.length()
      }
      SyntheticZeroWidth(k) => buf.push_parser_synthetic_zero_width_token(k)
    }
  }
  let cst = buf.build_tree(
    @seam.ToRawKind::to_raw(K::root()),
    policy=self.policy,
  ) catch {
    e => abort("internal CST event stream error: " + @debug.to_string(e))
  }
  let root_frame = frames[0]
  let root_meta = bind_meta_tree(cst, {
    scope: None,
    lookahead_len: root_frame.byte_len,
    token_count: self.tokens.length(),
    children: root_frame.children,
  })
  (
    @seam.SyntaxNode::from_cst(cst),
    DiagnosticSet::from_array(self.diagnostics),
    self.reuse_count,
    root_meta,
  )
}

// --- Lookahead & inspection ---

///|
pub fn[T : TokenKinds, K] SyntaxContext::peek(self : SyntaxContext[T, K]) -> T {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  if idx < self.tokens.length() {
    self.tokens[idx].token
  } else {
    T::eof()
  }
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::peek_ahead(
  self : SyntaxContext[T, K],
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
pub fn[T : TokenKinds, K] SyntaxContext::peek_past(
  self : SyntaxContext[T, K],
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
pub fn[T : TokenKinds, K] SyntaxContext::at(
  self : SyntaxContext[T, K],
  token : T,
) -> Bool {
  self.peek() == token
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::at_immediately(
  self : SyntaxContext[T, K],
  token : T,
) -> Bool {
  self.record_token_peek(self.pos)
  if self.pos < self.tokens.length() {
    self.tokens[self.pos].token == token
  } else {
    token == T::eof()
  }
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::at_eof(
  self : SyntaxContext[T, K],
) -> Bool {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  idx >= self.tokens.length() ||
  @seam.ToRawKind::to_raw(self.tokens[idx].token) == self.eof_raw_kind
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::current_text(
  self : SyntaxContext[T, K],
) -> StringView {
  let idx = self.next_non_trivia_index(self.pos)
  self.record_token_peek(idx)
  if idx < self.tokens.length() {
    let start = self.starts[idx]
    self.source[start:start + self.tokens[idx].len]
  } else {
    self.source[self.source.length():]
  }
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::current_range(
  self : SyntaxContext[T, K],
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

// --- Token consumption & placeholders ---

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump(
  self : SyntaxContext[T, K],
  kind : K,
) -> Unit {
  self.flush_leading_trivia()
  if self.pos < self.tokens.length() {
    let info = self.tokens[self.pos]
    let start = self.starts[self.pos]
    let text = self.source[start:start + info.len]
    self.record_lookahead_end(start + info.len)
    self.events.push(Token(@seam.ToRawKind::to_raw(kind), text))
    self.pos += 1
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_as_error(
  self : SyntaxContext[T, K],
) -> Unit {
  self.bump(K::error())
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::eat(
  self : SyntaxContext[T, K],
  token : T,
  as_~ : K,
) -> Bool {
  if self.at(token) {
    self.bump(as_)
    true
  } else {
    false
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect(
  self : SyntaxContext[T, K],
  token : T,
  as_~ : K,
) -> Unit {
  if !self.eat(token, as_~) {
    self.error_expected(Show::to_string(token))
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_immediately(
  self : SyntaxContext[T, K],
  token : T,
  as_~ : K,
) -> Unit {
  if self.at_immediately(token) && self.pos < self.tokens.length() {
    let info = self.tokens[self.pos]
    let start = self.starts[self.pos]
    let text = self.source[start:start + info.len]
    self.record_lookahead_end(start + info.len)
    self.events.push(Token(@seam.ToRawKind::to_raw(as_), text))
    self.pos += 1
  } else {
    self.error_expected(Show::to_string(token))
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::expect_or_recover(
  self : SyntaxContext[T, K],
  token : T,
  as_~ : K,
) -> Unit raise Recover {
  if !self.eat(token, as_~) {
    self.error_expected(Show::to_string(token))
    raise Recover
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump_while(
  self : SyntaxContext[T, K],
  pred : (T) -> Bool,
  as_~ : K,
) -> Unit {
  while !self.at_eof() && pred(self.peek()) {
    self.bump(as_)
  }
}

///|
pub fn[T, K : SyntaxKinds] SyntaxContext::insert_empty(
  self : SyntaxContext[T, K],
  kind : K,
) -> Unit {
  self.events.push(SyntheticZeroWidth(@seam.ToRawKind::to_raw(kind)))
}

// --- Structured nodes, backtracking & recovery ---

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::node(
  self : SyntaxContext[T, K],
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  match self.try_reuse_node(kind) {
    Some(cm) => return cm
    None => ()
  }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  self.lookahead_stack.push(start_offset)
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  let start_pos = self.events.length()
  self.events.push(Start(kind=raw_kind, forward_parent=None))
  errdefer {
    let _ = self.pop_lookahead()
    self.events.truncate(start_pos)
  }
  body()
  let lookahead_end = self.pop_lookahead()
  self.events.push(
    Finish(
      scope=self.current_scope(),
      lookahead_len=lookahead_end - start_offset,
      token_count=self.pos - start_tok_pos,
    ),
  )
  { pos: start_pos, start_offset, start_tok_pos, lookahead_end, }
}

///|
pub fn[T, K : SyntaxKinds] SyntaxContext::wrap(
  self : SyntaxContext[T, K],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  let new_pos = self.events.length()
  let prev_event = self.events[completed.pos]
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  self.lookahead_stack.push(completed.lookahead_end)
  self.events.push(Start(kind=raw_kind, forward_parent=None))
  match prev_event {
    Start(kind=child_kind, forward_parent=None) =>
      self.events[completed.pos] = Start(
        kind=child_kind,
        forward_parent=Some(new_pos),
      )
    Reuse(node~, meta~, source_start~, forward_parent=None) =>
      self.events[completed.pos] = Reuse(
        node~,
        meta~,
        source_start~,
        forward_parent=Some(new_pos),
      )
    _ => abort("wrap called on invalid or already-wrapped CompletedMarker")
  }
  errdefer {
    let _ = self.pop_lookahead()
    self.events[completed.pos] = prev_event
    self.events.truncate(new_pos)
  }
  body()
  let lookahead_end = self.pop_lookahead()
  self.events.push(
    Finish(
      scope=self.current_scope(),
      lookahead_len=lookahead_end - completed.start_offset,
      token_count=self.pos - completed.start_tok_pos,
    ),
  )
  {
    pos: new_pos,
    start_offset: completed.start_offset,
    start_tok_pos: completed.start_tok_pos,
    lookahead_end,
  }
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::recover(
  self : SyntaxContext[T, K],
  kind : K,
  sync_at~ : (T) -> Bool,
  body : () -> Unit raise Recover,
) -> CompletedMarker {
  match self.try_reuse_node(kind) {
    Some(cm) => return cm
    None => ()
  }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  self.lookahead_stack.push(start_offset)
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  let start_pos = self.events.length()
  self.events.push(Start(kind=raw_kind, forward_parent=None))
  body() catch {
    Recover => {
      let _ = self.skip_until(sync_at)
    }
  }
  let lookahead_end = self.pop_lookahead()
  self.events.push(
    Finish(
      scope=self.current_scope(),
      lookahead_len=lookahead_end - start_offset,
      token_count=self.pos - start_tok_pos,
    ),
  )
  { pos: start_pos, start_offset, start_tok_pos, lookahead_end, }
}

///|
pub fn[T, K, R] SyntaxContext::try_parse(
  self : SyntaxContext[T, K],
  body : () -> R raise Backtrack,
) -> R? {
  let saved_pos = self.pos
  let saved_events = self.events.length()
  let saved_diags = self.diagnostics.length()
  let saved_limit = self.error_limit_reached
  let saved_reuse = self.reuse_count
  Some(body()) catch {
    Backtrack => {
      self.pos = saved_pos
      self.events.truncate(saved_events)
      self.diagnostics.truncate(saved_diags)
      self.error_limit_reached = saved_limit
      self.reuse_count = saved_reuse
      None
    }
  }
}

///|
pub fn[T, K, R] SyntaxContext::lookahead(
  self : SyntaxContext[T, K],
  body : () -> R raise?,
) -> R raise? {
  let saved_pos = self.pos
  let saved_events = self.events.length()
  let saved_diags = self.diagnostics.length()
  let saved_limit = self.error_limit_reached
  let saved_reuse = self.reuse_count
  defer {
    self.pos = saved_pos
    self.events.truncate(saved_events)
    self.diagnostics.truncate(saved_diags)
    self.error_limit_reached = saved_limit
    self.reuse_count = saved_reuse
  }
  body()
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until(
  self : SyntaxContext[T, K],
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
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::skip_until_balanced(
  self : SyntaxContext[T, K],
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

// --- Incremental reuse scope ---

///|
pub fn[T, K, R] SyntaxContext::with_reuse_scope(
  self : SyntaxContext[T, K],
  scope : ReuseScope,
  body : () -> R raise?,
) -> R raise? {
  let chained = match self.current_scope() {
    Some(parent) => ReuseScope(scope, parent~)
    None => scope
  }
  self.scope_stack.push(chained)
  defer {
    let _ = self.scope_stack.pop()
  }
  body()
}

// --- Diagnostics ---

///|
/// Return the caller-owned source identity for the current parse.
pub fn[T, K] SyntaxContext::source_id(
  self : SyntaxContext[T, K],
) -> @diagnostic.SourceId {
  self.source_id
}

///|
pub fn[T, K] SyntaxContext::report(
  self : SyntaxContext[T, K],
  diagnostic : @diagnostic.Diagnostic,
) -> Unit {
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
pub fn[T : TokenKinds, K] SyntaxContext::error_at_current(
  self : SyntaxContext[T, K],
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.error_at(self.current_range(), message, code?)
}

///|
pub fn[T, K] SyntaxContext::error_at(
  self : SyntaxContext[T, K],
  range : @diagnostic.TextRange,
  message : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.report(
    make_diagnostic(
      self.source_id,
      "parser",
      range.start().value(),
      range.end().value(),
      message,
      code?,
    ),
  )
}

///|
pub fn[T : TokenKinds, K] SyntaxContext::error_expected(
  self : SyntaxContext[T, K],
  expected : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  self.error_at_current("expected " + expected, code?)
}
