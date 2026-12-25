///|
/// Control-flow signal to roll back a speculative `try_parse` attempt.
pub(all) suberror Backtrack

///|
/// Control-flow signal to unwind to the nearest `recover` boundary.
pub(all) suberror Recover

///|
/// Handle to a completed syntax node that can be wrapped via `SyntaxContext::wrap`.
#valtype
struct CompletedMarker {
  pos : Int32?
  start_offset : Int32
  start_tok_pos : Int32
  lookahead_end : Int32
  start_diag_events : Int32
}

///|
/// Context key for context-sensitive subtree reuse.
#valtype
#derive(Eq, Hash)
struct ReuseScope {
  hash : Int32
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
  Reuse(node~ : @seam.CstNode, meta~ : ReuseMeta, forward_parent~ : Int32?)
  Finish(
    scope~ : ReuseScope?,
    lookahead_len~ : Int32,
    token_count~ : Int32,
    has_diagnostics~ : Bool,
  )
  Token(@seam.RawKind, StringView)
  SyntheticZeroWidth(@seam.RawKind)
  Tombstone
}

///|
/// Structured, error-polymorphic parsing context passed to grammar rules.
struct SyntaxContext[T, K] {
  source_id : @diagnostic.SourceId
  source : String
  tokens : ArrayView[TokenInfo[T]]
  starts : ArrayView[Int32]
  mut pos : Int32
  events : Array[RawEvent]
  diagnostics : Array[@diagnostic.Diagnostic]
  max_errors : Int32
  mut error_limit_reached : Bool
  mut diagnostic_events : Int32
  scope_stack : Array[ReuseScope]
  lookahead_stack : Array[Int32]
  policy : @seam.SyntaxPolicy
  trivia_raw_kinds : ReadOnlyArray[@seam.RawKind]
  eof_raw_kind : @seam.RawKind
  reuse : ReuseCursor?
  mut reuse_count : Int32
  mut lookahead_depth : Int32
  _marker : K?
}

///|
fn[T, K] SyntaxContext::SyntaxContext(
  source_id : @diagnostic.SourceId,
  source : String,
  lex : SessionLexResult[T],
  max_errors : Int32,
  policy : @seam.SyntaxPolicy,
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
    diagnostic_events: 0,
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
  scope : ReuseScope?,
) -> CompletedMarker? {
  guard self.reuse is Some(reuse) else { return None }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  let raw_kind = @seam.ToRawKind::to_raw(kind)
  guard reuse.find_reusable(start_offset, raw_kind, scope) is Some(reused) else {
    return None
  }
  guard self.advance_reused(reused.meta.token_count, reused.node.text_len()) else {
    return None
  }
  self.record_lookahead_end(reused.lookahead_end)
  let ev_pos = self.events.length()
  self.events.push(
    Reuse(node=reused.node, meta=reused.meta, forward_parent=None),
  )
  self.reuse_count += 1
  Some({
    pos: Some(ev_pos),
    start_offset,
    start_tok_pos,
    lookahead_end: reused.lookahead_end,
    start_diag_events: self.diagnostic_events,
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
  for parent_index = first_parent {
    match self.events[parent_index] {
      Start(kind=parent_kind, forward_parent=Some(outer_parent)) => {
        wrapper_kinds.push(parent_kind)
        self.events[parent_index] = Tombstone
        continue outer_parent
      }
      Start(kind=parent_kind, forward_parent=None) => {
        wrapper_kinds.push(parent_kind)
        self.events[parent_index] = Tombstone
        break
      }
      _ => break
    }
  }
}

///|
/// Build the CST directly from `self.events` via `@seam.TreeBuilder` in a single
/// pass (updating `meta_builder` in lockstep when incremental reuse is active),
/// without allocating an intermediate event buffer.
fn[T, K : SyntaxKinds] SyntaxContext::build_syntax_tree(
  self : SyntaxContext[T, K],
  meta_builder : ReuseMetaBuilder?,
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
        Start(kind~, forward_parent=None) => emit_start(kind)
        Start(kind~, forward_parent=Some(first_parent)) => {
          wrapper_kinds.clear()
          wrapper_kinds.push(kind)
          self.collect_wrapper_kinds(first_parent, wrapper_kinds)
          wrapper_kinds.rev_each(emit_start)
        }
        Reuse(node~, meta~, forward_parent~) => {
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
        Finish(scope~, lookahead_len~, token_count~, has_diagnostics~) => {
          builder.finish_node()
          if meta_builder is Some(mb) {
            mb.close_node(
              scope~,
              lookahead_len~,
              token_count~,
              has_diagnostics~,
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
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::finish_once(
  self : SyntaxContext[T, K],
) -> (@seam.SyntaxNode, DiagnosticSet) {
  self.flush_leading_trivia()
  (self.build_syntax_tree(None), DiagnosticSet::from_array(self.diagnostics))
}

///|
/// Finalize an incremental parse revision and build `ReuseMeta` for the next edit.
fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::finish_incremental(
  self : SyntaxContext[T, K],
  reuse_threshold : Int32,
  interner : @seam.TokenInterner,
) -> ParsedRevision {
  self.flush_leading_trivia()
  let meta_builder = ReuseMetaBuilder(reuse_threshold)
  {
    syntax: self.build_syntax_tree(
      Some(meta_builder),
      interning=Tokens(interner),
    ),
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
fn[T, K : SyntaxKinds] SyntaxContext::emit_current_token(
  self : SyntaxContext[T, K],
  kind : K,
) -> Unit {
  let info = self.tokens[self.pos]
  let start = self.starts[self.pos]
  self.record_lookahead_end(start + info.len)
  if self.lookahead_depth == 0 {
    let text = self.source[start:start + info.len]
    self.events.push(Token(@seam.ToRawKind::to_raw(kind), text))
  }
  self.pos += 1
}

///|
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::bump(
  self : SyntaxContext[T, K],
  kind : K,
) -> Unit {
  self.flush_leading_trivia()
  if self.pos < self.tokens.length() {
    self.emit_current_token(kind)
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
    self.emit_current_token(as_)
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

///|
fn[T, K] SyntaxContext::chained_scope(
  self : SyntaxContext[T, K],
  scope : ReuseScope,
) -> ReuseScope {
  self.current_scope().map_or(scope, parent => ReuseScope(scope, parent~))
}

// --- Structured nodes, backtracking & recovery ---

///|
/// Parse a node, or reuse an earlier one. On reuse `body` does not run, so an
/// incremental parse matches a full parse only if:
///
/// - Nothing after the node depends on state that `body` writes. Derive such a
///   value from the position after the node, or report the problem inside it.
///   State that `body` restores before it returns is safe.
/// - Everything `body` reads besides `kind` and what it reads through `ctx` is
///   in a reuse scope: parameters, captured variables, and facts from tokens
///   peeked before the call, which are not tracked as this node's lookahead.
///   Absolute offsets do not qualify: a reused node can move.
///
/// `scope` covers this node alone; `with_reuse_scope` also covers the nodes
/// inside.
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::node(
  self : SyntaxContext[T, K],
  kind : K,
  scope? : ReuseScope,
  body : () -> Unit raise?,
) -> CompletedMarker raise? {
  let scope = match scope {
    Some(scope) => Some(self.chained_scope(scope))
    None => self.current_scope()
  }
  if self.lookahead_depth == 0 && self.try_reuse_node(kind, scope) is Some(cm) {
    return cm
  }
  self.flush_leading_trivia()
  let start_offset = self.current_byte_offset()
  let start_tok_pos = self.pos
  self.lookahead_stack.push(start_offset)
  if self.lookahead_depth > 0 {
    errdefer ignore(self.pop_lookahead())
    body()
    let lookahead_end = self.pop_lookahead()
    return {
      pos: None,
      start_offset,
      start_tok_pos,
      lookahead_end,
      start_diag_events: self.diagnostic_events,
    }
  }
  let start_pos = self.events.length()
  let start_diag_events = self.diagnostic_events
  self.events.push(
    Start(kind=@seam.ToRawKind::to_raw(kind), forward_parent=None),
  )
  errdefer {
    ignore(self.pop_lookahead())
    self.events.truncate(start_pos)
  }
  body()
  let lookahead_end = self.pop_lookahead()
  let has_diagnostics = self.diagnostic_events > start_diag_events
  self.events.push(
    Finish(
      scope~,
      lookahead_len=lookahead_end - start_offset,
      token_count=self.pos - start_tok_pos,
      has_diagnostics~,
    ),
  )
  {
    pos: Some(start_pos),
    start_offset,
    start_tok_pos,
    lookahead_end,
    start_diag_events,
  }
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
      start_diag_events: completed.start_diag_events,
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
    Reuse(node~, meta~, forward_parent=None) =>
      self.events[completed_pos] = Reuse(
        node~,
        meta~,
        forward_parent=Some(new_pos),
      )
    _ => abort("wrap called on invalid or already-wrapped CompletedMarker")
  }
  let start_diag_events = completed.start_diag_events
  errdefer {
    let _ = self.pop_lookahead()
    self.events[completed_pos] = prev_event
    self.events.truncate(new_pos)
  }
  body()
  let lookahead_end = self.pop_lookahead()
  let has_diagnostics = self.diagnostic_events > start_diag_events
  self.events.push(
    Finish(
      scope=self.current_scope(),
      lookahead_len=lookahead_end - completed.start_offset,
      token_count=self.pos - completed.start_tok_pos,
      has_diagnostics~,
    ),
  )
  {
    pos: Some(new_pos),
    start_offset: completed.start_offset,
    start_tok_pos: completed.start_tok_pos,
    lookahead_end,
    start_diag_events,
  }
}

///|
/// Parse a node that skips to `sync_at` on `Recover`. `body` follows the reuse
/// rules of `node`, and so does `sync_at` if it differs between calls.
pub fn[T : TokenKinds, K : SyntaxKinds] SyntaxContext::recover(
  self : SyntaxContext[T, K],
  kind : K,
  sync_at~ : (T) -> Bool,
  body : () -> Unit raise Recover,
) -> CompletedMarker {
  self.node(kind, () => {
    body() catch {
      Recover => ignore(self.skip_until(sync_at))
    }
  })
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
  let saved_diag_events = self.diagnostic_events
  let saved_reuse = self.reuse_count
  Some(body()) catch {
    Backtrack => {
      self.pos = saved_pos
      self.events.truncate(saved_events)
      self.diagnostics.truncate(saved_diags)
      self.error_limit_reached = saved_limit
      self.diagnostic_events = saved_diag_events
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
  self.scope_stack.push(self.chained_scope(scope))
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
      range.start.value,
      range.end.value,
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
