///|
/// Control-flow signal to roll back a speculative `try_parse` attempt.
pub(all) suberror Backtrack

///|
/// Control-flow signal to unwind to the nearest `recover` boundary.
pub(all) suberror Recover

///|
/// Handle to a completed syntax node that can be wrapped via `SyntaxContext::wrap`.
pub struct CompletedMarker {
  priv pos : Int32?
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
    meta~ : ReuseMeta,
    source_start~ : Int32,
    forward_parent~ : Int32?,
  )
  Finish(scope~ : ReuseScope?, lookahead_len~ : Int32, token_count~ : Int32)
  Token(@seam.RawKind, StringView)
  SyntheticZeroWidth(@seam.RawKind)
  Tombstone
}

///|
/// Structured, error-polymorphic parsing context passed to grammar rules.
pub struct SyntaxContext[T, K] {
  priv source_id : @diagnostic.SourceId
  priv source : String
  priv tokens : ArrayView[TokenInfo[T]]
  priv starts : ArrayView[Int32]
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
  priv mut lookahead_depth : Int32
  priv _marker : K?
}

///|
fn[T, K] SyntaxContext::new(
  source_id : @diagnostic.SourceId,
  source : String,
  lex : SessionLexResult[T],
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
    lookahead_depth: 0,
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
  if self.lookahead_depth > 0 {
    while self.pos < len && self.is_trivia_token(self.tokens[self.pos].token) {
      self.pos += 1
    }
    return
  }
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
  guard self.reuse is Some(reuse) else { return None }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  guard reuse.find_reusable(start_offset, raw_kind, self.current_scope())
    is Some(reused) else {
    return None
  }
  guard self.advance_reused(reused.meta.token_count, reused.node.text_len()) else {
    return None
  }
  self.record_lookahead_end(reused.lookahead_end)
  let ev_pos = self.events.length()
  self.events.push(
    Reuse(
      node=reused.node,
      meta=reused.meta,
      source_start=start_offset,
      forward_parent=None,
    ),
  )
  self.reuse_count += 1
  Some({
    pos: Some(ev_pos),
    start_offset,
    start_tok_pos,
    lookahead_end: reused.lookahead_end,
  })
}

///|
/// Completed result of an incremental parse revision, including the reuse
/// metadata needed by the next edit.
priv struct ParsedRevision {
  syntax : @seam.SyntaxNode
  diagnostics : DiagnosticSet
  reuse_count : Int32
  reuse_meta : ReuseMeta
}

///|
fn[T, K] SyntaxContext::collect_wrapper_kinds(
  self : SyntaxContext[T, K],
  first_parent : Int32,
  wrapper_kinds : Array[@seam.RawKind],
) -> Unit {
  let mut next_parent : Int32? = Some(first_parent)
  while next_parent is Some(parent_index) {
    match self.events[parent_index] {
      Start(kind=parent_kind, forward_parent=outer_parent) => {
        wrapper_kinds.push(parent_kind)
        self.events[parent_index] = Tombstone
        next_parent = outer_parent
      }
      _ => break
    }
  }
}

///|
fn[T, K] SyntaxContext::lower_events(
  self : SyntaxContext[T, K],
  event_buffer : @seam.EventBuffer,
  meta_builder : ReuseMetaBuilder?,
  direct_reuse : Bool,
) -> Unit {
  let wrapper_kinds : Array[@seam.RawKind] = []
  for i = 0; i < self.events.length(); i = i + 1 {
    match self.events[i] {
      Start(kind~, forward_parent=None) => {
        event_buffer.push(StartNode(kind))
        if meta_builder is Some(builder) {
          builder.open_node()
        }
      }
      Start(kind~, forward_parent=Some(first_parent)) => {
        wrapper_kinds.clear()
        wrapper_kinds.push(kind)
        self.collect_wrapper_kinds(first_parent, wrapper_kinds)
        for j = wrapper_kinds.length() - 1; j >= 0; j = j - 1 {
          event_buffer.push(StartNode(wrapper_kinds[j]))
          if meta_builder is Some(builder) {
            builder.open_node()
          }
        }
      }
      Reuse(node~, meta~, source_start~, forward_parent~) => {
        if forward_parent is Some(first_parent) {
          wrapper_kinds.clear()
          self.collect_wrapper_kinds(first_parent, wrapper_kinds)
          for j = wrapper_kinds.length() - 1; j >= 0; j = j - 1 {
            event_buffer.push(StartNode(wrapper_kinds[j]))
            if meta_builder is Some(builder) {
              builder.open_node()
            }
          }
        }
        if direct_reuse {
          event_buffer.push(@seam.ParseEvent::ReuseNode(node))
        } else {
          event_buffer.push_parser_reuse_node_rebased(
            node,
            self.source,
            source_start,
          )
        }
        if meta_builder is Some(builder) {
          builder.record_reused_node(meta, node.text_len())
        }
      }
      Tombstone => ()
      Finish(scope~, lookahead_len~, token_count~) => {
        event_buffer.push(FinishNode)
        if meta_builder is Some(builder) {
          builder.close_node(scope~, lookahead_len~, token_count~)
        }
      }
      Token(kind, text) => {
        event_buffer.push(Token(kind, text))
        if meta_builder is Some(builder) {
          builder.record_token(text.length())
        }
      }
      SyntheticZeroWidth(kind) => {
        event_buffer.push_parser_synthetic_zero_width_token(kind)
        if meta_builder is Some(builder) {
          builder.record_token(0)
        }
      }
    }
  }
}

///|
fn[T, K : SyntaxKinds] SyntaxContext::build_syntax_tree(
  self : SyntaxContext[T, K],
  event_buffer : @seam.EventBuffer,
  interning~ : @seam.Interning = Disabled,
) -> @seam.SyntaxNode {
  let cst = event_buffer.build_tree(
    @seam.ToRawKind::to_raw(K::root()),
    policy=self.policy,
    interning~,
  ) catch {
    err => abort("internal CST event stream error: " + @debug.to_string(err))
  }
  @seam.SyntaxNode::from_cst(cst)
}

///|
/// Finalize a one-shot parse without constructing incremental reuse metadata.
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::finish_once(
  self : SyntaxContext[T, K],
) -> (@seam.SyntaxNode, DiagnosticSet) {
  self.flush_leading_trivia()
  let event_buffer = @seam.EventBuffer::new()
  self.lower_events(event_buffer, None, false)
  (
    self.build_syntax_tree(event_buffer),
    DiagnosticSet::from_array(self.diagnostics),
  )
}

///|
/// Finalize an incremental parse revision and build `ReuseMeta` for the next edit.
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::finish_incremental(
  self : SyntaxContext[T, K],
  reuse_threshold : Int32,
  interner : @seam.Interner,
) -> ParsedRevision {
  self.flush_leading_trivia()
  let event_buffer = @seam.EventBuffer::new()
  let meta_builder = ReuseMetaBuilder(reuse_threshold)
  self.lower_events(event_buffer, Some(meta_builder), true)
  {
    syntax: self.build_syntax_tree(event_buffer, interning=Tokens(interner)),
    diagnostics: DiagnosticSet::from_array(self.diagnostics),
    reuse_count: self.reuse_count,
    reuse_meta: meta_builder.finish_root(self.tokens.length()),
  }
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
    self.record_lookahead_end(start + info.len)
    if self.lookahead_depth == 0 {
      let text = self.source[start:start + info.len]
      self.events.push(Token(@seam.ToRawKind::to_raw(kind), text))
    }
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
    self.record_lookahead_end(start + info.len)
    if self.lookahead_depth == 0 {
      let text = self.source[start:start + info.len]
      self.events.push(Token(@seam.ToRawKind::to_raw(as_), text))
    }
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
  if self.lookahead_depth == 0 {
    self.events.push(SyntheticZeroWidth(@seam.ToRawKind::to_raw(kind)))
  }
}

// --- Structured nodes, backtracking & recovery ---

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::node(
  self : SyntaxContext[T, K],
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  if self.lookahead_depth > 0 {
    self.flush_leading_trivia()
    let start_offset = self.current_byte_offset()
    let start_tok_pos = self.pos
    self.lookahead_stack.push(start_offset)
    errdefer {
      let _ = self.pop_lookahead()
    }
    body()
    let lookahead_end = self.pop_lookahead()
    return { pos: None, start_offset, start_tok_pos, lookahead_end, }
  }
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
  { pos: Some(start_pos), start_offset, start_tok_pos, lookahead_end, }
}

///|
pub fn[T, K : SyntaxKinds] SyntaxContext::wrap(
  self : SyntaxContext[T, K],
  completed : CompletedMarker,
  kind : K,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  if self.lookahead_depth > 0 {
    self.lookahead_stack.push(completed.lookahead_end)
    errdefer {
      let _ = self.pop_lookahead()
    }
    body()
    let lookahead_end = self.pop_lookahead()
    return {
      pos: None,
      start_offset: completed.start_offset,
      start_tok_pos: completed.start_tok_pos,
      lookahead_end,
    }
  }
  guard completed.pos is Some(completed_pos) else {
    abort("wrap called on CompletedMarker created inside lookahead")
  }
  let new_pos = self.events.length()
  let prev_event = self.events[completed_pos]
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  self.lookahead_stack.push(completed.lookahead_end)
  self.events.push(Start(kind=raw_kind, forward_parent=None))
  match prev_event {
    Start(kind=child_kind, forward_parent=None) =>
      self.events[completed_pos] = Start(
        kind=child_kind,
        forward_parent=Some(new_pos),
      )
    Reuse(node~, meta~, source_start~, forward_parent=None) =>
      self.events[completed_pos] = Reuse(
        node~,
        meta~,
        source_start~,
        forward_parent=Some(new_pos),
      )
    _ => abort("wrap called on invalid or already-wrapped CompletedMarker")
  }
  errdefer {
    let _ = self.pop_lookahead()
    self.events[completed_pos] = prev_event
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
    pos: Some(new_pos),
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
  if self.lookahead_depth > 0 {
    self.flush_leading_trivia()
    let start_offset = self.current_byte_offset()
    let start_tok_pos = self.pos
    self.lookahead_stack.push(start_offset)
    body() catch {
      Recover => {
        let _ = self.skip_until(sync_at)
      }
    }
    let lookahead_end = self.pop_lookahead()
    return { pos: None, start_offset, start_tok_pos, lookahead_end, }
  }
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
  { pos: Some(start_pos), start_offset, start_tok_pos, lookahead_end, }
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
  self.lookahead_depth += 1
  defer {
    self.lookahead_depth -= 1
    self.pos = saved_pos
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
  if self.lookahead_depth > 0 || self.error_limit_reached {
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
