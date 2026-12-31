///|
/// Result of a single total, deterministic lexing step.
///
/// Loom calls a step only while input remains, so every variant consumes at
/// least one code unit and no variant means "end of input".
///
/// - `UnexpectedChar`: no token starts here. Loom consumes the whole character
///   and appends it to `message`, so a lexer never measures it.
/// - `Invalid`: a malformed token that ends at `offset + len`; the diagnostic
///   covers only the last `len` units.
/// - `Incomplete`: a construct that runs to the end of the source unclosed.
#derive(Eq, @debug.Debug)
pub(all) enum LexStep[T] {
  Token(T, len~ : Int32)
  Invalid(offset~ : Int32, len~ : Int32, message~ : String)
  Incomplete(expected~ : String)
  UnexpectedChar(message~ : String)
}

///|
/// Token paired with its UTF-16 code-unit length.
#derive(Eq, @debug.Debug)
pub struct TokenInfo[T] {
  token : T
  len : Int32
}

///|
pub fn[T] TokenInfo::TokenInfo(token : T, len~ : Int32) -> TokenInfo[T] {
  { token, len, }
}

///|
/// Complete, lossless token stream covering every UTF-16 code unit of a source.
#derive(Eq, @debug.Debug)
struct LexResult[T] {
  tokens : ReadOnlyArray[TokenInfo[T]]
  starts : ReadOnlyArray[Int32]
  diagnostics : DiagnosticSet
}

///|
pub fn[T] LexResult::tokens(self : LexResult[T]) -> ReadOnlyArray[TokenInfo[T]] {
  self.tokens
}

///|
pub fn[T] LexResult::starts(self : LexResult[T]) -> ReadOnlyArray[Int32] {
  self.starts
}

///|
pub fn[T] LexResult::diagnostics(self : LexResult[T]) -> DiagnosticSet {
  self.diagnostics
}

///|
fn initial_token_capacity(total : Int32) -> Int32 {
  if total > 0 {
    total / 8 + 16
  } else {
    0
  }
}

///|
/// The index of the first element that is not below `target`.
fn lower_bound(sorted : ArrayView[Int32], target : Int32) -> Int32 {
  let mut lo = 0
  let mut hi = sorted.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if sorted[mid] < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn find_start_index(starts : ArrayView[Int32], target : Int32) -> Int32? {
  let lo = lower_bound(starts, target)
  if lo < starts.length() && starts[lo] == target {
    Some(lo)
  } else {
    None
  }
}

///|
fn shift_diagnostic(
  source_id : @diagnostic.SourceId,
  diag : @diagnostic.Diagnostic,
  delta : Int32,
) -> @diagnostic.Diagnostic {
  diag.shift(source_id, delta) catch {
    _ =>
      abort(
        "internal invariant violated: shifted diagnostic range out of bounds",
      )
  }
}

///|
fn diag_start(diag : @diagnostic.Diagnostic) -> Int32 {
  let labels = diag.labels
  if labels.is_empty() {
    0
  } else {
    labels[0].span.range.start.value
  }
}

///|
/// Sparse record of a token whose stateless lexer peeked beyond
/// `emitted_len + 1`, augmented with a monotonic prefix maximum of `read_end`
/// so rewind queries run in O(log k) time.
priv struct ExtraLookahead {
  tok_idx : Int32
  read_end : Int32
  prefix_max_read_end : Int32
}

///|
fn lower_bound_extra(
  extras : ArrayView[ExtraLookahead],
  target_tok : Int32,
) -> Int32 {
  let mut lo : Int32 = 0
  let mut hi : Int32 = extras.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if extras[mid].tok_idx < target_tok {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Returns the earliest `tok_idx < keep_count` whose recorded `read_end`
/// exceeds `old_start`, or `keep_count` if no recorded lookahead overlaps.
/// Runs in O(1) on valid files (empty `extras`) and O(log k) worst-case.
fn find_extra_rewind(
  extras : ArrayView[ExtraLookahead],
  keep_count : Int32,
  old_start : Int32,
) -> Int32 {
  if extras.is_empty() || keep_count <= 0 {
    return keep_count
  }
  let hi = lower_bound_extra(extras, keep_count)
  if hi == 0 || extras[hi - 1].prefix_max_read_end <= old_start {
    return keep_count
  }
  let mut lo : Int32 = 0
  let mut r : Int32 = hi
  while lo < r {
    let mid = lo + (r - lo) / 2
    if extras[mid].prefix_max_read_end > old_start {
      r = mid
    } else {
      lo = mid + 1
    }
  }
  extras[lo].tok_idx
}

///|
fn build_spliced_extras(
  prev : ArrayView[ExtraLookahead],
  k : Int32,
  splice_end : Int32,
  mid : ArrayView[ExtraLookahead],
  tok_delta : Int32,
  byte_delta : Int32,
) -> Array[ExtraLookahead] {
  let keep_e = lower_bound_extra(prev, k)
  let suffix_e = lower_bound_extra(prev, splice_end)
  let suffix_len = prev.length() - suffix_e
  let out : Array[ExtraLookahead] = Array(
    capacity=keep_e + mid.length() + suffix_len,
  )
  let mut run_max : Int32 = 0
  for i in 0..<keep_e {
    let e = prev[i]
    if e.read_end > run_max {
      run_max = e.read_end
    }
    out.push(e)
  }
  for e in mid {
    if e.read_end > run_max {
      run_max = e.read_end
    }
    out.push({
      tok_idx: e.tok_idx,
      read_end: e.read_end,
      prefix_max_read_end: run_max,
    })
  }
  for i in suffix_e..<prev.length() {
    let e = prev[i]
    let re = e.read_end + byte_delta
    if re > run_max {
      run_max = re
    }
    out.push({
      tok_idx: e.tok_idx + tok_delta,
      read_end: re,
      prefix_max_read_end: run_max,
    })
  }
  out
}

///|
/// Source cursor passed to `Lexer::stateless`, `Lexer::stateful`, and `Lexer::chunked`.
///
/// Automatically tracks `max_read` (the furthest relative UTF-16 offset
/// observed, including EOF probes) so incremental re-lexing rewinds past every
/// token whose lookahead overlaps an edit.
///
/// One `LexCursor` instance is reused per lexing pass (via `reset`), incurring
/// zero per-token heap allocation. Underlying fields remain private so callers
/// cannot bypass lookahead tracking.
struct LexCursor {
  src : String
  mut base : Int32
  total : Int32
  mut max_read : Int32
}

///|
pub fn LexCursor::LexCursor(src : String, base~ : Int32 = 0) -> LexCursor {
  let total = src.length()
  if base < 0 || base > total {
    abort("LexCursor: base offset out of bounds")
  }
  { src, base, total, max_read: 0, }
}

///|
/// A cursor for which the source ends at `end`.
fn LexCursor::bounded(src : String, end : Int32) -> LexCursor {
  { src, base: 0, total: end, max_read: 0, }
}

///|
#inline
fn LexCursor::reset(self : LexCursor, base : Int32) -> Unit {
  self.base = base
  self.max_read = 0
}

///|
#inline
fn LexCursor::note_read(self : LexCursor, offset : Int32) -> Unit {
  if offset < 0 {
    return
  }
  let rem = self.total - self.base
  let r = if offset >= rem { rem + 1 } else { offset + 1 }
  if r > self.max_read {
    self.max_read = r
  }
}

///|
/// Furthest relative UTF-16 offset read since the last reset (exclusive).
pub fn LexCursor::max_read(self : LexCursor) -> Int32 {
  self.max_read
}

///|
/// Unboxed code-unit read at `offset` relative to the current token start.
/// Returns `0..0xFFFF`, or `-1` on EOF / negative offset. Updates `max_read`
/// in both cases.
#inline
pub fn LexCursor::at(self : LexCursor, offset : Int32) -> Int32 {
  self.note_read(offset)
  if offset < 0 || offset >= self.total - self.base {
    -1
  } else {
    self.src[self.base + offset].to_int()
  }
}

///|
/// Check whether `offset` is at or past EOF, recording the probe in `max_read`.
#inline
pub fn LexCursor::is_eof(self : LexCursor, offset : Int32) -> Bool {
  self.note_read(offset)
  offset < 0 || offset >= self.total - self.base
}

///|
/// Check whether the source starting at the current token matches `prefix`,
/// comparing code units left-to-right and recording every probed offset
/// (including mismatch or EOF) in `max_read`.
#inline
pub fn LexCursor::starts_with(self : LexCursor, prefix : String) -> Bool {
  let plen = prefix.length()
  let rem = self.total - self.base
  for i in 0..<plen {
    self.note_read(i)
    if i >= rem || self.src[self.base + i] != prefix[i] {
      return false
    }
  }
  true
}

///|
/// Check without allocation whether `[start, end)` relative to the current
/// token equals `expected`, recording `end` (exclusive) as read.
#inline
pub fn LexCursor::range_equals(
  self : LexCursor,
  start : Int32,
  end : Int32,
  expected : String,
) -> Bool {
  if start < 0 || end < start {
    abort("LexCursor::range_equals: invalid range")
  }
  if end > 0 {
    self.note_read(end - 1)
  }
  let rem = self.total - self.base
  if end > rem || end - start != expected.length() {
    return false
  }
  let base_start = self.base + start
  for i in 0..<expected.length() {
    if self.src[base_start + i] != expected[i] {
      return false
    }
  }
  true
}

///|
/// Return an owned `String` covering `[start, end)` relative to the current
/// token start, recording `end` (exclusive) as read.
///
/// Returns an owned copy rather than a `StringView` so callers cannot access
/// the underlying source buffer past `max_read` via `StringView::data()`.
#inline
pub fn LexCursor::text(self : LexCursor, start : Int32, end : Int32) -> String {
  let rem = self.total - self.base
  if start < 0 || end < start || end > rem {
    abort("LexCursor::text: range out of bounds")
  }
  if end > 0 {
    self.note_read(end - 1)
  }
  // Slicing would round inward at the middle of a surrogate pair.
  self.src.unsafe_view(start=self.base + start, end=self.base + end).to_owned()
}

///|
/// UTF-16 code-unit width of the scalar value starting at `offset` (0 at EOF,
/// 2 for a valid surrogate pair, 1 otherwise). Tracks `max_read` automatically.
#inline
pub fn LexCursor::next_cu_len(self : LexCursor, offset : Int32) -> Int32 {
  let raw = self.at(offset)
  if raw < 0 {
    return 0
  }
  if raw >= 0xD800 && raw <= 0xDBFF {
    let next = self.at(offset + 1)
    if next >= 0xDC00 && next <= 0xDFFF {
      return 2
    }
  }
  1
}

///|
/// Advance from `start` while `pred` holds on each UTF-16 code unit, returning
/// the first offset where `pred` fails or EOF is reached. Automatically records
/// the terminating offset / EOF probe in `max_read`.
#inline
pub fn LexCursor::skip_while(
  self : LexCursor,
  start : Int32,
  pred : (UInt16) -> Bool,
) -> Int32 {
  if start < 0 {
    return start
  }
  let rem = self.total - self.base
  if start >= rem {
    self.note_read(start)
    return start
  }
  let src = self.src
  let base = self.base
  let total = self.total
  let mut abs = base + start
  while abs < total && pred(src[abs]) {
    abs += 1
  }
  let end = abs - base
  self.note_read(end)
  end
}

///|
/// Token sink for lexer steps, used directly by `Lexer::chunked` and `Lexer::whole_source`
/// and internally by single-token stateless/stateful lexers.
///
/// Tokens emitted within one chunk form an atomic lookahead unit: only the
/// chunk's entry boundary (when `can_resume(mode)` is true) is eligible for
/// incremental relex resumption and convergence.
struct LexEmitter[T] {
  mut pos : Int32
  total : Int32
  source_id : @diagnostic.SourceId
  tokens : Array[TokenInfo[T]]
  starts : Array[Int32]
  diags : Array[@diagnostic.Diagnostic]
  /// The index of the token that each of the diagnostics belongs to, in order.
  /// Behind a chunk, it has as many entries as `diags`.
  diag_tokens : Array[Int32]
  mut count : Int32
  base_tok_idx : Int32
  extras : Array[ExtraLookahead]
  mut extras_run_max : Int32
  mut max_diag_end : Int32
}

///|
fn[T] LexEmitter::at(
  source_id : @diagnostic.SourceId,
  pos : Int32,
  end : Int32,
) -> LexEmitter[T] {
  {
    pos,
    total: end,
    source_id,
    tokens: [],
    starts: [],
    diags: [],
    diag_tokens: [],
    count: 0,
    base_tok_idx: 0,
    extras: [],
    extras_run_max: 0,
    max_diag_end: pos,
  }
}

///|
/// Records a sparse lookahead entry when a step observed beyond
/// `emitted_len + 1` (the `+1` bound is covered for free by `keep_count -= 1`
/// in `IncrementalSession::prepare_incremental`).
#inline
fn[T] LexEmitter::record_lookahead(
  self : LexEmitter[T],
  start : Int32,
  local_idx : Int32,
  max_read : Int32,
) -> Unit {
  let emitted_len = self.pos - start
  if max_read > emitted_len + 1 {
    let read_end = start + max_read
    if read_end > self.extras_run_max {
      self.extras_run_max = read_end
    }
    self.extras.push({
      tok_idx: self.base_tok_idx + local_idx,
      read_end,
      prefix_max_read_end: self.extras_run_max,
    })
  }
}

///|
pub fn[T] LexEmitter::token(
  self : LexEmitter[T],
  tok : T,
  len~ : Int32,
) -> Unit {
  if len <= 0 || len > self.total - self.pos {
    abort(
      "LexEmitter::token length must be positive and within remaining source",
    )
  }
  self.tokens.push(TokenInfo(tok, len~))
  self.starts.push(self.pos)
  self.pos += len
  self.count += 1
}

///|
pub fn[T : TokenKinds] LexEmitter::invalid(
  self : LexEmitter[T],
  offset~ : Int32,
  len~ : Int32,
  message~ : String,
) -> Unit {
  if offset < 0 || len <= 0 || len > self.total - self.pos - offset {
    abort(
      "LexEmitter::invalid span must be positive and within remaining source",
    )
  }
  let step_len = offset + len
  let diag_start = self.pos + offset
  let diag_end = diag_start + len
  self.tokens.push(TokenInfo(T::error(), len=step_len))
  self.starts.push(self.pos)
  self.diags.push(
    make_diagnostic(self.source_id, "lexer", diag_start, diag_end, message),
  )
  self.pos += step_len
  self.count += 1
}

///|
pub fn[T : TokenKinds] LexEmitter::incomplete(
  self : LexEmitter[T],
  expected~ : String,
) -> Unit {
  self.invalid(
    offset=0,
    len=self.total - self.pos,
    message="incomplete token: expected \{expected}",
  )
}

///|
/// Emit a zero-length synthetic token (such as an automatic semicolon) at the
/// current offset without advancing `pos`.
pub fn[T] LexEmitter::zero_token(self : LexEmitter[T], tok : T) -> Unit {
  self.tokens.push(TokenInfo(tok, len=0))
  self.starts.push(self.pos)
  self.count += 1
}

///|
/// Record a lexer diagnostic at `[self.pos + offset, self.pos + offset + len)`
/// anchored to this session's `source_id` with `origin="lexer"`, without
/// emitting a token or advancing `pos`. Note that `offset` is always relative
/// to the current emitted `pos` (including inside `Lexer::whole_source`).
/// Aborts if the span is negative or extends past the end of the source.
pub fn[T] LexEmitter::diagnostic(
  self : LexEmitter[T],
  offset~ : Int32,
  len~ : Int32,
  message~ : String,
  code? : @diagnostic.DiagnosticCode,
) -> Unit {
  if offset < 0 || len < 0 || len > self.total - self.pos - offset {
    abort(
      "LexEmitter::diagnostic span must be non-negative and within remaining source",
    )
  }
  let start = self.pos + offset
  let end = start + len
  if end > self.max_diag_end {
    self.max_diag_end = end
  }
  self.diags.push(
    make_diagnostic(self.source_id, "lexer", start, end, message, code?),
  )
}

///|
/// Assign the diagnostics of a chunk to its tokens: each to the last one that does
/// not start behind it. Positions alone would leave open to which of two tokens a
/// diagnostic without a length belongs.
fn[T] LexEmitter::end_chunk(
  self : LexEmitter[T],
  first_token : Int32,
  first_diagnostic : Int32,
) -> Unit {
  guard self.diags.length() > first_diagnostic else { return }
  let read = self.diags[first_diagnostic:].to_owned()
  let starts = self.starts[first_token:]
  let owners = read.map(d => (lower_bound(starts, diag_start(d) + 1) - 1).max(0))
  let order = Array::makei(read.length(), i => i)
  order.sort_by_key(i => (owners[i], i))
  for i, from in order {
    self.diags[first_diagnostic + i] = read[from]
    self.diag_tokens.push(self.base_tok_idx + first_token + owners[from])
  }
}

///|
/// Applies the `LexStep` that a step returned for the token at `cursor`.
fn[T : TokenKinds] LexEmitter::apply_step(
  self : LexEmitter[T],
  cursor : LexCursor,
  lex_step : LexStep[T],
) -> Unit {
  match lex_step {
    Token(tok, len~) => self.token(tok, len~)
    Invalid(offset~, len~, message~) => self.invalid(offset~, len~, message~)
    Incomplete(expected~) => self.incomplete(expected~)
    UnexpectedChar(message~) => {
      let len = cursor.next_cu_len(0)
      self.invalid(offset=0, len~, message="\{message}: \{cursor.text(0, len)}")
    }
  }
}

///|
/// Internal view-backed lex result used by incremental parser sessions so
/// `lex_incremental` can splice token/start arrays in place without copying
/// unchanged prefix/suffix elements into fresh `ReadOnlyArray`s.
priv struct SessionLexResult[T] {
  tokens : ArrayView[TokenInfo[T]]
  starts : ArrayView[Int32]
  diagnostics : DiagnosticSet
  /// The index of the token that each of the diagnostics belongs to, in order.
  diagnostic_tokens : Array[Int32]
  main_lexer : MainLexer[T]
}

///|
/// Every token stream passes through here, whatever the lexer strategy, so this
/// is the one place that requires tokens to cover the source exactly.
///
/// Starts are running sums of non-negative lengths that never overflow, so the
/// last end bounds every token.
fn[T] SessionLexResult::SessionLexResult(
  tokens : ArrayView[TokenInfo[T]],
  starts : ArrayView[Int32],
  diagnostics : DiagnosticSet,
  diagnostic_tokens : Array[Int32],
  total~ : Int32,
  main_lexer~ : MainLexer[T],
) -> SessionLexResult[T] {
  let last = tokens.length() - 1
  let covered = if last < 0 { 0 } else { starts[last] + tokens[last].len }
  if covered != total {
    abort("lexer tokens must cover the source exactly")
  }
  { tokens, starts, diagnostics, diagnostic_tokens, main_lexer, }
}

///|
priv struct TokenStreamView[T] {
  tokens : ArrayView[TokenInfo[T]]
  starts : ArrayView[Int32]
  total : Int32
}

///|
/// Computes the exact minimal damaged interval covering both the text edit
/// and any re-lexed tokens whose kind or span changed (e.g. stateful lexer mode shifts).
/// `mid` covers the newly re-lexed slice starting at `keep_count` (or the entire
/// new token stream when `keep_count == 0` and `converged_old_idx is None`).
fn[T : Eq] compute_effective_damage(
  prev : TokenStreamView[T],
  mid : TokenStreamView[T],
  damage : DamageRange,
  keep_count~ : Int32 = 0,
  converged_old_idx? : Int32,
) -> DamageRange {
  let old_len = prev.tokens.length()
  let mid_len = mid.tokens.length()
  let mut k = 0
  while keep_count + k < old_len &&
        k < mid_len &&
        prev.starts[keep_count + k] + prev.tokens[keep_count + k].len <=
        damage.old_start &&
        mid.starts[k] == prev.starts[keep_count + k] &&
        mid.tokens[k] == prev.tokens[keep_count + k] {
    k += 1
  }
  let i = keep_count + k
  let eff_old_start = if i < old_len && prev.starts[i] < damage.old_start {
    prev.starts[i]
  } else {
    damage.old_start
  }
  let (old_end_idx, raw_old_end) = match converged_old_idx {
    Some(oi) => (oi, prev.starts[oi])
    None => (old_len, prev.total)
  }
  let mut oi = old_end_idx
  let mut mi = mid_len
  let mut eff_old_end = raw_old_end
  while oi > i &&
        mi > k &&
        prev.starts[oi - 1] >= damage.old_end &&
        mid.starts[mi - 1] == prev.starts[oi - 1] + damage.delta &&
        mid.tokens[mi - 1] == prev.tokens[oi - 1] {
    oi -= 1
    mi -= 1
    eff_old_end = prev.starts[oi]
  }
  if eff_old_end < damage.old_end {
    eff_old_end = damage.old_end
  }
  let eff_new_end = eff_old_end + damage.delta
  if eff_new_end < eff_old_start || eff_new_end > mid.total {
    abort("internal invariant violated: effective damage range out of bounds")
  }
  let lexed_start = if keep_count < old_len {
    prev.starts[keep_count]
  } else {
    prev.total
  }
  {
    old_start: eff_old_start,
    old_end: eff_old_end,
    new_start: eff_old_start,
    new_end: eff_new_end,
    delta: damage.delta,
    lexed_start: lexed_start.min(damage.old_start),
    lexed_end: raw_old_end.max(damage.old_end),
  }
}

///|
fn[A] splice_array_in_place(
  arr : Array[A],
  start : Int32,
  old_end : Int32,
  mid : ArrayView[A],
) -> Unit {
  let old_len = arr.length()
  let new_end = start + mid.length()
  let diff = new_end - old_end
  if diff > 0 && old_end < old_len {
    arr.resize(old_len + diff, mid[0])
    arr[old_end:old_len].blit_to(arr, dst_offset=new_end)
  } else if diff < 0 && old_end < old_len {
    arr[old_end:old_len].blit_to(arr, dst_offset=new_end)
  }
  mid.blit_to(arr, dst_offset=start)
  if diff < 0 {
    arr.truncate(old_len + diff)
  }
}

///|
fn splice_starts_in_place(
  arr : Array[Int32],
  start : Int32,
  old_end : Int32,
  mid : ArrayView[Int32],
  delta : Int32,
) -> Unit {
  splice_array_in_place(arr, start, old_end, mid)
  if delta != 0 {
    for i in (start + mid.length())..<arr.length() {
      arr[i] += delta
    }
  }
}

///|
fn[A] build_spliced_array(
  prev : ArrayView[A],
  start : Int32,
  old_end : Int32,
  mid : ArrayView[A],
) -> Array[A] {
  let suffix_len = prev.length() - old_end
  let out : Array[A] = Array(capacity=start + mid.length() + suffix_len)
  for i in 0..<start {
    out.push(prev[i])
  }
  for item in mid {
    out.push(item)
  }
  for i in old_end..<prev.length() {
    out.push(prev[i])
  }
  out
}

///|
fn build_spliced_starts(
  prev : ArrayView[Int32],
  start : Int32,
  old_end : Int32,
  mid : ArrayView[Int32],
  delta : Int32,
) -> Array[Int32] {
  let suffix_len = prev.length() - old_end
  let out : Array[Int32] = Array(capacity=start + mid.length() + suffix_len)
  for i in 0..<start {
    out.push(prev[i])
  }
  for s in mid {
    out.push(s)
  }
  for i in old_end..<prev.length() {
    out.push(prev[i] + delta)
  }
  out
}

///|
/// Binary search for the first token whose end offset is `>= old_start`.
fn[T] find_keep_count(
  tokens : ArrayView[TokenInfo[T]],
  starts : ArrayView[Int32],
  old_start : Int32,
) -> Int32 {
  let mut lo = 0
  let mut hi = tokens.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if starts[mid] + tokens[mid].len < old_start {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
priv struct LexerSession[T] {
  lex_full : (@diagnostic.SourceId, String) -> SessionLexResult[T]
  lex_incremental : (@diagnostic.SourceId, String, DamageRange) -> (
    SessionLexResult[T],
    DamageRange,
  )
  lex_draft : (@diagnostic.SourceId, String, DamageRange) -> (
    SessionLexResult[T],
    DamageRange,
    () -> Unit,
  )
}

///|
/// Stateful driver completion hooks for an incremental lex step.
///
/// - `splice(keep_count, splice_end)`: mutates committed driver state in place.
/// - `stage(keep_count, splice_end)`: builds the next driver state without
///   mutating committed state.
priv struct LexDriverHooks[T] {
  splice : (Int32, Int32) -> Unit
  stage : (Int32, Int32) -> StagedDriver[T]
}

///|
/// Driver state that is built but not committed: an O(1) callback that commits
/// it, and the lexer as it stands in it.
priv struct StagedDriver[T] {
  promote : () -> Unit
  main_lexer : MainLexer[T]
}

///|
/// Outcome of running a `LexDriver`'s incremental body without mutating
/// committed driver state.
priv struct LexDriverStep[T] {
  converged_old_idx : Int32?
  hooks : LexDriverHooks[T]?
}

///|
/// Strategy hooks capturing the only differences between stateless and
/// mode-tracking chunked incremental lexing.
priv struct LexDriver[T] {
  /// The lexer as it stands in the committed token stream.
  main_lexer : MainLexer[T]
  rewind_keep_count : (Int32) -> Int32
  lex_full_body : (String, LexEmitter[T]) -> Unit
  lex_incremental_body : (
    String,
    Int32,
    ArrayView[Int32],
    DamageRange,
    LexEmitter[T],
  ) -> LexDriverStep[T]
}

///|
/// Shared incremental lexing session backed by a `LexDriver`, avoiding
/// per-token mode allocation for stateless lexers while keeping incremental
/// relex, convergence, damage, and splice logic in one place.
priv struct IncrementalSession[T] {
  driver : LexDriver[T]
  mut prev_tokens : Array[TokenInfo[T]]
  mut prev_starts : Array[Int32]
  mut prev_extras : Array[ExtraLookahead]
  mut prev_diags : DiagnosticSet
  mut prev_diag_tokens : Array[Int32]
  mut prev_total : Int32
}

///|
priv struct PreparedLex[T] {
  keep_count : Int32
  splice_end : Int32
  mid_tokens : Array[TokenInfo[T]]
  mid_starts : Array[Int32]
  mid_extras : Array[ExtraLookahead]
  diags : Array[@diagnostic.Diagnostic]
  diag_tokens : Array[Int32]
  tok_delta : Int32
  total : Int32
  eff_damage : DamageRange
  driver_hooks : LexDriverHooks[T]?
}

///|
fn[T : Eq] IncrementalSession::open(driver : LexDriver[T]) -> LexerSession[T] {
  let session : IncrementalSession[T] = {
    driver,
    prev_tokens: [],
    prev_starts: [],
    prev_extras: [],
    prev_diags: DiagnosticSet::empty(),
    prev_diag_tokens: [],
    prev_total: 0,
  }
  {
    lex_full: (id, src) => session.lex_full(id, src),
    lex_incremental: (id, src, dmg) => session.lex_incremental(id, src, dmg),
    lex_draft: (id, src, dmg) => session.lex_draft(id, src, dmg),
  }
}

///|
fn[T] IncrementalSession::lex_full(
  self : IncrementalSession[T],
  source_id : @diagnostic.SourceId,
  source : String,
) -> SessionLexResult[T] {
  let total = source.length()
  let cap = initial_token_capacity(total)
  let tokens : Array[TokenInfo[T]] = Array(capacity=cap)
  let starts : Array[Int32] = Array(capacity=cap)
  let diags : Array[@diagnostic.Diagnostic] = []
  let extras : Array[ExtraLookahead] = []
  let emitter : LexEmitter[T] = {
    pos: 0,
    total,
    source_id,
    tokens,
    starts,
    diags,
    diag_tokens: [],
    count: 0,
    base_tok_idx: 0,
    extras,
    extras_run_max: 0,
    max_diag_end: 0,
  }
  (self.driver.lex_full_body)(source, emitter)
  self.prev_tokens = tokens
  self.prev_starts = starts
  self.prev_extras = extras
  self.prev_diags = DiagnosticSet::from_array(diags)
  self.prev_diag_tokens = emitter.diag_tokens
  self.prev_total = total
  SessionLexResult(
    self.prev_tokens[:],
    self.prev_starts[:],
    self.prev_diags,
    self.prev_diag_tokens,
    total~,
    main_lexer=self.driver.main_lexer,
  )
}

///|
fn[T : Eq] IncrementalSession::prepare_incremental(
  self : IncrementalSession[T],
  source_id : @diagnostic.SourceId,
  source : String,
  damage : DamageRange,
) -> PreparedLex[T] {
  let old_len = self.prev_tokens.length()
  let mut keep_count = find_keep_count(
    self.prev_tokens[:],
    self.prev_starts[:],
    damage.old_start,
  )
  // Stage 1: 1-token lookback covers every maximal-munch `+1` peek for free.
  if keep_count > 0 {
    keep_count -= 1
  }
  // Stage 2: Sparse lookahead rewind covers steps that read past `len + 1`.
  keep_count = find_extra_rewind(
    self.prev_extras[:],
    keep_count,
    damage.old_start,
  )
  // Stage 3: Driver rewind covers non-resumable modes and chunk interiors.
  keep_count = (self.driver.rewind_keep_count)(keep_count)
  let relex_start = if keep_count < old_len {
    self.prev_starts[keep_count]
  } else {
    0
  }
  let mid_tokens : Array[TokenInfo[T]] = []
  let mid_starts : Array[Int32] = []
  let mid_extras : Array[ExtraLookahead] = []
  let prev_diags = self.prev_diags.items()
  let kept_diags = lower_bound(self.prev_diag_tokens[:], keep_count)
  let diags = prev_diags[:kept_diags].to_owned()
  let diag_tokens = self.prev_diag_tokens[:kept_diags].to_owned()
  let total = source.length()
  let emitter : LexEmitter[T] = {
    pos: relex_start,
    total,
    source_id,
    tokens: mid_tokens,
    starts: mid_starts,
    diags,
    diag_tokens,
    count: 0,
    base_tok_idx: keep_count,
    extras: mid_extras,
    extras_run_max: 0,
    max_diag_end: relex_start,
  }
  let step = (self.driver.lex_incremental_body)(
    source,
    keep_count,
    self.prev_starts[:],
    damage,
    emitter,
  )
  let converged_old_idx = step.converged_old_idx
  let splice_end = converged_old_idx.unwrap_or(old_len)
  let tok_delta = mid_tokens.length() - (splice_end - keep_count)
  if converged_old_idx is Some(old_idx) {
    for
      i in lower_bound(self.prev_diag_tokens[:], old_idx)..<prev_diags.length() {
      diags.push(shift_diagnostic(source_id, prev_diags[i], damage.delta))
      diag_tokens.push(self.prev_diag_tokens[i] + tok_delta)
    }
  }
  let eff_damage = compute_effective_damage(
    {
      tokens: self.prev_tokens[:],
      starts: self.prev_starts[:],
      total: self.prev_total,
    },
    { tokens: mid_tokens[:], starts: mid_starts[:], total, },
    damage,
    keep_count~,
    converged_old_idx?,
  )
  {
    keep_count,
    splice_end,
    mid_tokens,
    mid_starts,
    mid_extras,
    diags,
    diag_tokens,
    tok_delta,
    total,
    eff_damage,
    driver_hooks: step.hooks,
  }
}

///|
fn[T : Eq] IncrementalSession::lex_incremental(
  self : IncrementalSession[T],
  source_id : @diagnostic.SourceId,
  source : String,
  damage : DamageRange,
) -> (SessionLexResult[T], DamageRange) {
  let prepared = self.prepare_incremental(source_id, source, damage)
  splice_array_in_place(
    self.prev_tokens,
    prepared.keep_count,
    prepared.splice_end,
    prepared.mid_tokens[:],
  )
  splice_starts_in_place(
    self.prev_starts,
    prepared.keep_count,
    prepared.splice_end,
    prepared.mid_starts[:],
    damage.delta,
  )
  if !self.prev_extras.is_empty() || !prepared.mid_extras.is_empty() {
    self.prev_extras = build_spliced_extras(
      self.prev_extras[:],
      prepared.keep_count,
      prepared.splice_end,
      prepared.mid_extras[:],
      prepared.tok_delta,
      damage.delta,
    )
  }
  if prepared.driver_hooks is Some(hooks) {
    (hooks.splice)(prepared.keep_count, prepared.splice_end)
  }
  self.prev_diags = DiagnosticSet::from_array(prepared.diags)
  self.prev_diag_tokens = prepared.diag_tokens
  self.prev_total = prepared.total
  (
    SessionLexResult(
      self.prev_tokens[:],
      self.prev_starts[:],
      self.prev_diags,
      self.prev_diag_tokens,
      total=self.prev_total,
      main_lexer=self.driver.main_lexer,
    ),
    prepared.eff_damage,
  )
}

///|
fn[T : Eq] IncrementalSession::lex_draft(
  self : IncrementalSession[T],
  source_id : @diagnostic.SourceId,
  source : String,
  damage : DamageRange,
) -> (SessionLexResult[T], DamageRange, () -> Unit) {
  let prepared = self.prepare_incremental(source_id, source, damage)
  let whole_replace = prepared.keep_count == 0 &&
    prepared.splice_end == self.prev_tokens.length()
  let next_tokens = if whole_replace {
    prepared.mid_tokens
  } else {
    build_spliced_array(
      self.prev_tokens[:],
      prepared.keep_count,
      prepared.splice_end,
      prepared.mid_tokens[:],
    )
  }
  let next_starts = if whole_replace {
    prepared.mid_starts
  } else {
    build_spliced_starts(
      self.prev_starts[:],
      prepared.keep_count,
      prepared.splice_end,
      prepared.mid_starts[:],
      damage.delta,
    )
  }
  let next_diags = DiagnosticSet::from_array(prepared.diags)
  let next_total = prepared.total
  let next_extras : Array[ExtraLookahead]? = if self.prev_extras.is_empty() &&
    prepared.mid_extras.is_empty() {
    None
  } else {
    Some(
      build_spliced_extras(
        self.prev_extras[:],
        prepared.keep_count,
        prepared.splice_end,
        prepared.mid_extras[:],
        prepared.tok_delta,
        damage.delta,
      ),
    )
  }
  let staged = prepared.driver_hooks.map(hooks => {
    (hooks.stage)(prepared.keep_count, prepared.splice_end)
  })
  (
    SessionLexResult(
      next_tokens[:],
      next_starts[:],
      next_diags,
      prepared.diag_tokens,
      total=next_total,
      main_lexer=match staged {
        Some(staged) => staged.main_lexer
        None => self.driver.main_lexer
      },
    ),
    prepared.eff_damage,
    () => {
      self.prev_tokens = next_tokens
      self.prev_starts = next_starts
      if next_extras is Some(extras) {
        self.prev_extras = extras
      }
      self.prev_diags = next_diags
      self.prev_diag_tokens = prepared.diag_tokens
      self.prev_total = next_total
      if staged is Some(staged) {
        (staged.promote)()
      }
    },
  )
}

///|
fn[T : TokenKinds] read_stateless(
  step : (LexCursor) -> LexStep[T],
  cursor : LexCursor,
  emitter : LexEmitter[T],
) -> Unit {
  let start = emitter.pos
  let local_idx = emitter.tokens.length()
  let first_diagnostic = emitter.diags.length()
  cursor.reset(start)
  emitter.apply_step(cursor, step(cursor))
  emitter.record_lookahead(start, local_idx, cursor.max_read)
  emitter.end_chunk(local_idx, first_diagnostic)
}

///|
fn[T : TokenKinds] stateless_driver(
  step : (LexCursor) -> LexStep[T],
) -> LexDriver[T] {
  {
    main_lexer: {
      reader_at: (source, _) => {
        Some(stateless_reader(step, source, source.length()))
      },
    },
    rewind_keep_count: k => k,
    lex_full_body: (source, emitter) => {
      let cursor = LexCursor(source)
      while emitter.pos < emitter.total {
        read_stateless(step, cursor, emitter)
      }
    },
    lex_incremental_body: (source, _keep_count, prev_starts, damage, emitter) => {
      let cursor = LexCursor(source)
      let mut converged : Int32? = None
      while emitter.pos < emitter.total {
        if emitter.pos > damage.new_end &&
          find_start_index(prev_starts, emitter.pos - damage.delta)
          is Some(old_idx) {
          converged = Some(old_idx)
          break
        }
        read_stateless(step, cursor, emitter)
      }
      { converged_old_idx: converged, hooks: None, }
    },
  }
}

///|
/// Mode-tracking state for a stateful lexer whose step emits one or more
/// tokens per chunk. Only the entry boundary of a chunk is resumable (when
/// `can_resume(mode)` holds); interior tokens emitted in the same chunk are
/// non-resumable, so lookahead decisions over a line or prefix stay atomic.
priv struct ChunkedState[T, M] {
  initial_mode : M
  run_step : (LexCursor, M, LexEmitter[T]) -> M
  can_resume : (M) -> Bool
  /// The mode in front of each chunk, at its first token.
  mut prev_modes : Array[M?]
}

///|
/// Read one chunk in `mode` and return the mode behind it.
fn[T, M] ChunkedState::read_chunk(
  self : ChunkedState[T, M],
  cursor : LexCursor,
  mode : M,
  emitter : LexEmitter[T],
) -> M {
  let start = emitter.pos
  let local_idx = emitter.tokens.length()
  let first_diagnostic = emitter.diags.length()
  cursor.reset(start)
  emitter.count = 0
  emitter.max_diag_end = start
  let next = (self.run_step)(cursor, mode, emitter)
  if emitter.max_diag_end > emitter.pos {
    abort("Lexer::chunked diagnostic must stay within the chunk's emitted span")
  }
  if emitter.pos > start {
    emitter.record_lookahead(start, local_idx, cursor.max_read)
  }
  emitter.end_chunk(local_idx, first_diagnostic)
  next
}

///|
fn[M] record_chunk_mode(modes : Array[M?], mode : M, count : Int32) -> Unit {
  modes.push(Some(mode))
  for _ in 1..<count {
    modes.push(None)
  }
}

///|
fn[T, M : Eq] ChunkedState::to_driver(
  self : ChunkedState[T, M],
) -> LexDriver[T] {
  {
    main_lexer: {
      reader_at: (source, index) => {
        Some(self.reader_at(self.prev_modes[:], source, index))
      },
    },
    rewind_keep_count: keep_count => {
      let mut k = keep_count
      while k > 0 &&
            !(self.prev_modes[k] is Some(mode) && (self.can_resume)(mode)) {
        k -= 1
      }
      k
    },
    lex_full_body: (source, emitter) => {
      let modes : Array[M?] = Array(
        capacity=initial_token_capacity(emitter.total),
      )
      let cursor = LexCursor(source)
      let mut mode = self.initial_mode
      while emitter.pos < emitter.total {
        let start = emitter.pos
        let entry_mode = mode
        mode = self.read_chunk(cursor, entry_mode, emitter)
        if emitter.pos == start {
          break
        }
        record_chunk_mode(modes, entry_mode, emitter.count)
      }
      self.prev_modes = modes
    },
    lex_incremental_body: (source, keep_count, prev_starts, damage, emitter) => {
      let mid_modes : Array[M?] = []
      let mut mode = if keep_count < self.prev_modes.length() {
        self.prev_modes[keep_count].unwrap_or(self.initial_mode)
      } else {
        self.initial_mode
      }
      let cursor = LexCursor(source)
      let mut converged : Int32? = None
      while emitter.pos < emitter.total {
        if emitter.pos > damage.new_end && (self.can_resume)(mode) {
          let old_pos = emitter.pos - damage.delta
          if find_start_index(prev_starts, old_pos) is Some(old_idx) &&
            self.prev_modes[old_idx] == Some(mode) {
            converged = Some(old_idx)
            break
          }
        }
        let start = emitter.pos
        let entry_mode = mode
        mode = self.read_chunk(cursor, entry_mode, emitter)
        if emitter.pos == start {
          break
        }
        record_chunk_mode(mid_modes, entry_mode, emitter.count)
      }
      {
        converged_old_idx: converged,
        hooks: Some({
          splice: (k, splice_end) => {
            splice_array_in_place(self.prev_modes, k, splice_end, mid_modes[:])
          },
          stage: (k, splice_end) => {
            let next_modes = build_spliced_array(
              self.prev_modes[:],
              k,
              splice_end,
              mid_modes[:],
            )
            {
              promote: () => self.prev_modes = next_modes,
              main_lexer: {
                reader_at: (source, index) => {
                  Some(self.reader_at(next_modes[:], source, index))
                },
              },
            }
          },
        }),
      }
    },
  }
}

///|
fn[T] whole_source_driver(
  lex : (String, LexEmitter[T]) -> Unit,
) -> LexDriver[T] {
  {
    main_lexer: MainLexer::whole_source(),
    rewind_keep_count: _ => 0,
    lex_full_body: (source, emitter) => {
      lex(source, emitter)
      emitter.end_chunk(0, 0)
    },
    lex_incremental_body: (source, _keep_count, _prev_starts, _damage, emitter) => {
      lex(source, emitter)
      emitter.end_chunk(0, 0)
      { converged_old_idx: None, hooks: None, }
    },
  }
}

///|
/// Unified opaque lexer backed by an incremental session factory.
struct Lexer[T] {
  create_session : () -> LexerSession[T]
  /// Reads a source that ends at the given offset, from any place in it.
  open_reader : (String, Int32) -> TokenReader[T]
}

///|
/// Construct a stateless single-token lexer with automatic lookahead tracking.
pub fn[T : TokenKinds] Lexer::stateless(
  step : (LexCursor) -> LexStep[T],
) -> Lexer[T] {
  {
    create_session: () => IncrementalSession::open(stateless_driver(step)),
    open_reader: (source, end) => stateless_reader(step, source, end),
  }
}

///|
/// Construct a mode-tracking chunked lexer. Only chunk entry boundaries where
/// `can_resume(mode)` holds are eligible for incremental relex resumption and
/// convergence.
pub fn[T : Eq, M : Eq] Lexer::chunked(
  initial_mode~ : M,
  step~ : (LexCursor, M, LexEmitter[T]) -> M,
  can_resume~ : (M) -> Bool,
) -> Lexer[T] {
  let new_state = () => ChunkedState::{
    initial_mode,
    run_step: step,
    can_resume,
    prev_modes: [],
  }
  {
    create_session: () => IncrementalSession::open(new_state().to_driver()),
    open_reader: (source, end) => {
      new_state().reader(LexCursor::bounded(source, end), initial_mode, [])
    },
  }
}

///|
/// Construct a mode-tracking single-token lexer.
pub fn[T : TokenKinds, M : Eq] Lexer::stateful(
  initial_mode~ : M,
  step~ : (LexCursor, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> Lexer[T] {
  Lexer::chunked(
    initial_mode~,
    step=(cursor, mode, emit) => {
      let (lex_step, next_mode) = step(cursor, mode)
      emit.apply_step(cursor, lex_step)
      next_mode
    },
    can_resume=can_resume.unwrap_or(m => m == initial_mode),
  )
}

///|
/// Construct a whole-source lexer adapter `(source, emit) -> Unit` with zero
/// mode-array allocation and no `LexCursor` wrapping. Every incremental edit
/// re-runs `lex` from offset 0 while `IncrementalSession` computes minimal
/// effective damage and supports O(1) draft commits.
pub fn[T : Eq] Lexer::whole_source(
  lex : (String, LexEmitter[T]) -> Unit,
) -> Lexer[T] {
  {
    create_session: () => IncrementalSession::open(whole_source_driver(lex)),
    open_reader: (source, end) => whole_source_reader(lex, source, end),
  }
}

///|
fn[T] Lexer::open_session(self : Lexer[T]) -> LexerSession[T] {
  (self.create_session)()
}

///|
pub fn[T] Lexer::lex(
  self : Lexer[T],
  source : String,
  source_id~ : @diagnostic.SourceId = default_source_id,
) -> LexResult[T] {
  let res = (self.open_session().lex_full)(source_id, source)
  {
    tokens: ReadOnlyArray::makei(res.tokens.length(), i => res.tokens[i]),
    starts: ReadOnlyArray::makei(res.starts.length(), i => res.starts[i]),
    diagnostics: res.diagnostics,
  }
}
