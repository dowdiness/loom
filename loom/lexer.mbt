///|
/// Result of a single total, deterministic lexing step on a remaining slice.
pub(all) enum LexStep[T] {
  Token(T, len~ : Int32)
  Invalid(offset~ : Int32, len~ : Int32, message~ : String)
  Incomplete(expected~ : String)
  Done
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
pub struct LexResult[T] {
  priv tokens : ReadOnlyArray[TokenInfo[T]]
  priv starts : ReadOnlyArray[Int32]
  priv diagnostics : DiagnosticSet
}

///|
pub fn[T] LexResult::LexResult(
  tokens : ArrayView[TokenInfo[T]],
  diagnostics? : DiagnosticSet,
) -> LexResult[T] {
  let starts : Array[Int32] = Array(capacity=tokens.length())
  let mut offset = 0
  for info in tokens {
    if info.len < 0 {
      abort("LexResult: TokenInfo length must be non-negative")
    }
    starts.push(offset)
    offset += info.len
  }
  {
    tokens: ReadOnlyArray::from_iter(tokens.iter()),
    starts: ReadOnlyArray::from_array(starts),
    diagnostics: diagnostics.unwrap_or_else(DiagnosticSet::empty),
  }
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
fn find_start_index(starts : ArrayView[Int32], target : Int32) -> Int32? {
  let mut lo = 0
  let mut hi = starts.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let v = starts[mid]
    if v < target {
      lo = mid + 1
    } else if v > target {
      hi = mid
    } else {
      return Some(mid)
    }
  }
  None
}

///|
fn shift_diagnostic(
  source_id : @diagnostic.SourceId,
  diag : @diagnostic.Diagnostic,
  delta : Int32,
) -> @diagnostic.Diagnostic {
  if delta == 0 {
    return diag
  }
  let labels = diag.labels()
  if labels.is_empty() {
    return diag
  }
  let new_labels : Array[@diagnostic.DiagnosticLabel] = Array(
    capacity=labels.length(),
  )
  for lbl in labels {
    let span = lbl.span()
    let old_range = span.range()
    let ns = old_range.start().value() + delta
    let ne = old_range.end().value() + delta
    let range = @diagnostic.TextRange::from_offsets(ns, ne) catch {
      _ =>
        abort(
          "internal invariant violated: shifted diagnostic range out of bounds",
        )
    }
    new_labels.push(
      @diagnostic.DiagnosticLabel(
        lbl.style(),
        @diagnostic.SourceSpan(source_id, range),
        lbl.message(),
      ),
    )
  }
  @diagnostic.Diagnostic(
    origin=diag.origin(),
    severity=diag.severity(),
    message=diag.message(),
    code=diag.code(),
    labels=new_labels,
    notes=diag.notes(),
    fixes=diag.fixes(),
  )
}

///|
fn diag_start(diag : @diagnostic.Diagnostic) -> Int32 {
  let labels = diag.labels()
  if labels.is_empty() {
    0
  } else {
    labels[0].span().range().start().value()
  }
}

///|
fn diag_end(diag : @diagnostic.Diagnostic) -> Int32 {
  let labels = diag.labels()
  if labels.is_empty() {
    0
  } else {
    labels[0].span().range().end().value()
  }
}

///|
/// Applies one `LexStep` at `pos`, appending to `tokens`/`starts`/`diags`.
/// Returns `Some(next_pos)` to continue or `None` on `Done`.
fn[T : TokenKinds] apply_lex_step(
  lex_step : LexStep[T],
  pos : Int32,
  total : Int32,
  source_id : @diagnostic.SourceId,
  tokens : Array[TokenInfo[T]],
  starts : Array[Int32],
  diags : Array[@diagnostic.Diagnostic],
) -> Int32? {
  match lex_step {
    Token(tok, len~) => {
      if len <= 0 || pos + len > total {
        abort(
          "LexStep::Token length must be positive and within remaining source",
        )
      }
      tokens.push(TokenInfo(tok, len~))
      starts.push(pos)
      Some(pos + len)
    }
    Invalid(offset~, len~, message~) => {
      if offset < 0 || len <= 0 || pos + offset + len > total {
        abort(
          "LexStep::Invalid span must be positive and within remaining source",
        )
      }
      let step_len = offset + len
      let diag_start = pos + offset
      let diag_end = diag_start + len
      tokens.push(TokenInfo(T::error(), len=step_len))
      starts.push(pos)
      diags.push(
        make_diagnostic(source_id, "lexer", diag_start, diag_end, message),
      )
      Some(pos + step_len)
    }
    Incomplete(expected~) => {
      let rem_len = total - pos
      let msg = "incomplete token: expected " + expected
      tokens.push(TokenInfo(T::error(), len=rem_len))
      starts.push(pos)
      diags.push(make_diagnostic(source_id, "lexer", pos, total, msg))
      Some(total)
    }
    Done => None
  }
}

///|
/// Computes the exact minimal damaged interval covering both the text edit
/// and any re-lexed tokens whose kind or span changed (e.g. stateful lexer mode shifts).
fn[T : Eq] compute_effective_damage(
  prev_tokens : ReadOnlyArray[TokenInfo[T]],
  prev_starts : ReadOnlyArray[Int32],
  prev_total : Int32,
  new_tokens : ReadOnlyArray[TokenInfo[T]],
  new_starts : ReadOnlyArray[Int32],
  new_total : Int32,
  damage : DamageRange,
  relex_start_idx : Int32,
  converged_old_idx : Int32?,
) -> DamageRange {
  let old_len = prev_tokens.length()
  let new_len = new_tokens.length()
  let mut i = relex_start_idx
  while i < old_len &&
        i < new_len &&
        prev_starts[i] + prev_tokens[i].len <= damage.old_start &&
        new_starts[i] == prev_starts[i] &&
        new_tokens[i] == prev_tokens[i] {
    i += 1
  }
  let eff_old_start = if i < old_len && prev_starts[i] < damage.old_start {
    prev_starts[i]
  } else {
    damage.old_start
  }
  let (old_end_idx, new_end_idx, raw_old_end) = match converged_old_idx {
    Some(oi) => {
      let suffix_len = old_len - oi
      (oi, new_len - suffix_len, prev_starts[oi])
    }
    None => (old_len, new_len, prev_total)
  }
  let mut oi = old_end_idx
  let mut ni = new_end_idx
  let mut eff_old_end = raw_old_end
  while oi > i &&
        ni > i &&
        prev_starts[oi - 1] >= damage.old_end &&
        new_starts[ni - 1] == prev_starts[oi - 1] + damage.delta &&
        new_tokens[ni - 1] == prev_tokens[oi - 1] {
    oi -= 1
    ni -= 1
    eff_old_end = prev_starts[oi]
  }
  if eff_old_end < damage.old_end {
    eff_old_end = damage.old_end
  }
  let eff_new_end = eff_old_end + damage.delta
  if eff_new_end < eff_old_start || eff_new_end > new_total {
    abort("internal invariant violated: effective damage range out of bounds")
  }
  {
    old_start: eff_old_start,
    old_end: eff_old_end,
    new_start: eff_old_start,
    new_end: eff_new_end,
    delta: damage.delta,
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
}

///|
/// Computes effective damage directly from the previous token stream and the
/// newly re-lexed middle slice before splicing in place.
fn[T : Eq] compute_effective_damage_mid(
  prev_tokens : ArrayView[TokenInfo[T]],
  prev_starts : ArrayView[Int32],
  prev_total : Int32,
  mid_tokens : Array[TokenInfo[T]],
  mid_starts : Array[Int32],
  new_total : Int32,
  damage : DamageRange,
  keep_count : Int32,
  converged_old_idx : Int32?,
) -> DamageRange {
  let old_len = prev_tokens.length()
  let mid_len = mid_tokens.length()
  let mut k = 0
  while keep_count + k < old_len &&
        k < mid_len &&
        prev_starts[keep_count + k] + prev_tokens[keep_count + k].len <=
        damage.old_start &&
        mid_starts[k] == prev_starts[keep_count + k] &&
        mid_tokens[k] == prev_tokens[keep_count + k] {
    k += 1
  }
  let i = keep_count + k
  let eff_old_start = if i < old_len && prev_starts[i] < damage.old_start {
    prev_starts[i]
  } else {
    damage.old_start
  }
  let (old_end_idx, raw_old_end) = match converged_old_idx {
    Some(oi) => (oi, prev_starts[oi])
    None => (old_len, prev_total)
  }
  let mut oi = old_end_idx
  let mut mi = mid_len
  let mut eff_old_end = raw_old_end
  while oi > i &&
        mi > k &&
        prev_starts[oi - 1] >= damage.old_end &&
        mid_starts[mi - 1] == prev_starts[oi - 1] + damage.delta &&
        mid_tokens[mi - 1] == prev_tokens[oi - 1] {
    oi -= 1
    mi -= 1
    eff_old_end = prev_starts[oi]
  }
  if eff_old_end < damage.old_end {
    eff_old_end = damage.old_end
  }
  let eff_new_end = eff_old_end + damage.delta
  if eff_new_end < eff_old_start || eff_new_end > new_total {
    abort("internal invariant violated: effective damage range out of bounds")
  }
  {
    old_start: eff_old_start,
    old_end: eff_old_end,
    new_start: eff_old_start,
    new_end: eff_new_end,
    delta: damage.delta,
  }
}

///|
fn[A] splice_array_in_place(
  arr : Array[A],
  start : Int32,
  old_end : Int32,
  mid : Array[A],
) -> Unit {
  let old_len = arr.length()
  let old_mid_len = old_end - start
  let new_mid_len = mid.length()
  let diff = new_mid_len - old_mid_len
  if diff == 0 {
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
  } else if diff < 0 {
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
    let dst = start + new_mid_len
    let suffix_len = old_len - old_end
    for i = 0; i < suffix_len; i = i + 1 {
      arr[dst + i] = arr[old_end + i]
    }
    arr.truncate(old_len + diff)
  } else {
    let suffix_len = old_len - old_end
    for _ in 0..<diff {
      arr.push(mid[0])
    }
    for i = suffix_len - 1; i >= 0; i = i - 1 {
      arr[old_end + diff + i] = arr[old_end + i]
    }
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
  }
}

///|
fn splice_starts_in_place(
  arr : Array[Int32],
  start : Int32,
  old_end : Int32,
  mid : Array[Int32],
  delta : Int32,
) -> Unit {
  let old_len = arr.length()
  let old_mid_len = old_end - start
  let new_mid_len = mid.length()
  let diff = new_mid_len - old_mid_len
  if diff == 0 {
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
    if delta != 0 {
      for i = old_end; i < old_len; i = i + 1 {
        arr[i] = arr[i] + delta
      }
    }
  } else if diff < 0 {
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
    let dst = start + new_mid_len
    let suffix_len = old_len - old_end
    for i = 0; i < suffix_len; i = i + 1 {
      arr[dst + i] = arr[old_end + i] + delta
    }
    arr.truncate(old_len + diff)
  } else {
    let suffix_len = old_len - old_end
    for _ in 0..<diff {
      arr.push(0)
    }
    for i = suffix_len - 1; i >= 0; i = i - 1 {
      arr[old_end + diff + i] = arr[old_end + i] + delta
    }
    for i = 0; i < new_mid_len; i = i + 1 {
      arr[start + i] = mid[i]
    }
  }
}

///|
priv struct LexerSession[T] {
  lex_full : (@diagnostic.SourceId, String) -> SessionLexResult[T]
  lex_incremental : (@diagnostic.SourceId, String, DamageRange) -> (
    SessionLexResult[T],
    DamageRange,
  )
}

///|
fn[T : TokenKinds] open_stateless_session(
  step : (StringView) -> LexStep[T],
) -> LexerSession[T] {
  let mut prev_tokens : Array[TokenInfo[T]] = []
  let mut prev_starts : Array[Int32] = []
  let mut prev_diags : DiagnosticSet = DiagnosticSet::empty()
  let mut prev_total : Int32 = 0
  let lex_full = fn(
    source_id : @diagnostic.SourceId,
    source : String,
  ) -> SessionLexResult[T] {
    let tokens : Array[TokenInfo[T]] = []
    let starts : Array[Int32] = []
    let diags : Array[@diagnostic.Diagnostic] = []
    let mut pos = 0
    let total = source.length()
    while pos < total {
      match
        apply_lex_step(
          step(source[pos:]),
          pos,
          total,
          source_id,
          tokens,
          starts,
          diags,
        ) {
        Some(next_pos) => pos = next_pos
        None => break
      }
    }
    prev_tokens = tokens
    prev_starts = starts
    prev_diags = DiagnosticSet::from_array(diags)
    prev_total = total
    { tokens: prev_tokens[:], starts: prev_starts[:], diagnostics: prev_diags, }
  }
  let lex_incremental = fn(
    source_id : @diagnostic.SourceId,
    source : String,
    damage : DamageRange,
  ) -> (SessionLexResult[T], DamageRange) {
    let old_len = prev_tokens.length()
    let mut keep_count = find_keep_count(
      prev_tokens[:],
      prev_starts[:],
      damage.old_start,
    )
    // 1-token conservative lookback so boundary token merges are re-lexed.
    if keep_count > 0 {
      keep_count -= 1
    }
    let relex_start = if keep_count < old_len {
      prev_starts[keep_count]
    } else {
      0
    }
    let mid_tokens : Array[TokenInfo[T]] = []
    let mid_starts : Array[Int32] = []
    let diags : Array[@diagnostic.Diagnostic] = []
    for d in prev_diags.items() {
      if diag_end(d) <= relex_start {
        diags.push(d)
      }
    }
    let mut pos = relex_start
    let total = source.length()
    let mut converged_old_idx : Int32? = None
    while pos < total {
      if pos > damage.new_end {
        let old_pos = pos - damage.delta
        match find_start_index(prev_starts[:], old_pos) {
          Some(old_idx) => {
            converged_old_idx = Some(old_idx)
            break
          }
          None => ()
        }
      }
      match
        apply_lex_step(
          step(source[pos:]),
          pos,
          total,
          source_id,
          mid_tokens,
          mid_starts,
          diags,
        ) {
        Some(next_pos) => pos = next_pos
        None => break
      }
    }
    match converged_old_idx {
      Some(old_idx) => {
        let old_conv_pos = prev_starts[old_idx]
        for d in prev_diags.items() {
          if diag_start(d) >= old_conv_pos {
            diags.push(shift_diagnostic(source_id, d, damage.delta))
          }
        }
      }
      None => ()
    }
    let eff_damage = compute_effective_damage_mid(
      prev_tokens[:],
      prev_starts[:],
      prev_total,
      mid_tokens,
      mid_starts,
      total,
      damage,
      keep_count,
      converged_old_idx,
    )
    let splice_end = match converged_old_idx {
      Some(old_idx) => old_idx
      None => old_len
    }
    splice_array_in_place(prev_tokens, keep_count, splice_end, mid_tokens)
    splice_starts_in_place(
      prev_starts,
      keep_count,
      splice_end,
      mid_starts,
      damage.delta,
    )
    prev_diags = DiagnosticSet::from_array(diags)
    prev_total = total
    (
      {
        tokens: prev_tokens[:],
        starts: prev_starts[:],
        diagnostics: prev_diags,
      },
      eff_damage,
    )
  }
  { lex_full, lex_incremental, }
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
/// Token sink for multi-token (`StatefulLexer::chunked`) lexer steps.
///
/// Tokens emitted within one chunk form an atomic lookahead unit: only the
/// chunk's entry boundary (when `can_resume(mode)` is true) is eligible for
/// incremental relex resumption and convergence.
pub struct LexEmitter[T] {
  priv mut pos : Int32
  priv total : Int32
  priv source_id : @diagnostic.SourceId
  priv tokens : Array[TokenInfo[T]]
  priv starts : Array[Int32]
  priv diags : Array[@diagnostic.Diagnostic]
  priv mut count : Int32
}

///|
pub fn[T] LexEmitter::token(
  self : LexEmitter[T],
  tok : T,
  len~ : Int32,
) -> Unit {
  if len <= 0 || self.pos + len > self.total {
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
  if offset < 0 || len <= 0 || self.pos + offset + len > self.total {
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
  let rem_len = self.total - self.pos
  let msg = "incomplete token: expected " + expected
  self.tokens.push(TokenInfo(T::error(), len=rem_len))
  self.starts.push(self.pos)
  self.diags.push(
    make_diagnostic(self.source_id, "lexer", self.pos, self.total, msg),
  )
  self.pos = self.total
  self.count += 1
}

///|
/// Type-erased stateful lexer storing pure mode transitions.
pub struct StatefulLexer[T] {
  priv create_session : () -> LexerSession[T]
}

///|
/// Construct a stateful lexer whose step emits one or more tokens per chunk.
///
/// Only the entry boundary of a chunk is resumable (when `can_resume(mode)`
/// holds); interior tokens emitted in the same chunk are non-resumable, so
/// lookahead decisions over a line or prefix stay atomic without extra modes.
pub fn[T : TokenKinds, M : Eq] StatefulLexer::chunked(
  initial_mode~ : M,
  step~ : (StringView, M, LexEmitter[T]) -> M,
  can_resume~ : (M) -> Bool,
) -> StatefulLexer[T] {
  let create_session = fn() -> LexerSession[T] {
    let mut prev_tokens : Array[TokenInfo[T]] = []
    let mut prev_starts : Array[Int32] = []
    let mut prev_modes : Array[M?] = []
    let mut prev_diags : DiagnosticSet = DiagnosticSet::empty()
    let mut prev_total : Int32 = 0
    let lex_full = fn(
      source_id : @diagnostic.SourceId,
      source : String,
    ) -> SessionLexResult[T] {
      let tokens : Array[TokenInfo[T]] = []
      let starts : Array[Int32] = []
      let modes : Array[M?] = []
      let diags : Array[@diagnostic.Diagnostic] = []
      let total = source.length()
      let emitter : LexEmitter[T] = {
        pos: 0,
        total,
        source_id,
        tokens,
        starts,
        diags,
        count: 0,
      }
      let mut mode = initial_mode
      while emitter.pos < total {
        emitter.count = 0
        let entry_mode = mode
        mode = step(source[emitter.pos:], entry_mode, emitter)
        if emitter.count == 0 {
          break
        }
        modes.push(if can_resume(entry_mode) { Some(entry_mode) } else { None })
        for _ in 1..<emitter.count {
          modes.push(None)
        }
      }
      prev_tokens = tokens
      prev_starts = starts
      prev_modes = modes
      prev_diags = DiagnosticSet::from_array(diags)
      prev_total = total
      {
        tokens: prev_tokens[:],
        starts: prev_starts[:],
        diagnostics: prev_diags,
      }
    }
    let lex_incremental = fn(
      source_id : @diagnostic.SourceId,
      source : String,
      damage : DamageRange,
    ) -> (SessionLexResult[T], DamageRange) {
      let old_len = prev_tokens.length()
      let mut keep_count = find_keep_count(
        prev_tokens[:],
        prev_starts[:],
        damage.old_start,
      )
      // 1-token conservative lookback so boundary token merges are re-lexed.
      if keep_count > 0 {
        keep_count -= 1
      }
      while keep_count > 0 && prev_modes[keep_count] is None {
        keep_count -= 1
      }
      let relex_start = if keep_count < old_len {
        prev_starts[keep_count]
      } else {
        0
      }
      let mut mode = if keep_count < old_len {
        match prev_modes[keep_count] {
          Some(m) => m
          None => initial_mode
        }
      } else {
        initial_mode
      }
      let mid_tokens : Array[TokenInfo[T]] = []
      let mid_starts : Array[Int32] = []
      let mid_modes : Array[M?] = []
      let diags : Array[@diagnostic.Diagnostic] = []
      for d in prev_diags.items() {
        if diag_end(d) <= relex_start {
          diags.push(d)
        }
      }
      let total = source.length()
      let emitter : LexEmitter[T] = {
        pos: relex_start,
        total,
        source_id,
        tokens: mid_tokens,
        starts: mid_starts,
        diags,
        count: 0,
      }
      let mut converged_old_idx : Int32? = None
      while emitter.pos < total {
        if emitter.pos > damage.new_end && can_resume(mode) {
          let old_pos = emitter.pos - damage.delta
          match find_start_index(prev_starts[:], old_pos) {
            Some(old_idx) =>
              if prev_modes[old_idx] == Some(mode) {
                converged_old_idx = Some(old_idx)
                break
              }
            None => ()
          }
        }
        emitter.count = 0
        let entry_mode = mode
        mode = step(source[emitter.pos:], entry_mode, emitter)
        if emitter.count == 0 {
          break
        }
        mid_modes.push(
          if can_resume(entry_mode) {
            Some(entry_mode)
          } else {
            None
          },
        )
        for _ in 1..<emitter.count {
          mid_modes.push(None)
        }
      }
      match converged_old_idx {
        Some(old_idx) => {
          let old_conv_pos = prev_starts[old_idx]
          for d in prev_diags.items() {
            if diag_start(d) >= old_conv_pos {
              diags.push(shift_diagnostic(source_id, d, damage.delta))
            }
          }
        }
        None => ()
      }
      let eff_damage = compute_effective_damage_mid(
        prev_tokens[:],
        prev_starts[:],
        prev_total,
        mid_tokens,
        mid_starts,
        total,
        damage,
        keep_count,
        converged_old_idx,
      )
      let splice_end = match converged_old_idx {
        Some(old_idx) => old_idx
        None => old_len
      }
      splice_array_in_place(prev_tokens, keep_count, splice_end, mid_tokens)
      splice_starts_in_place(
        prev_starts,
        keep_count,
        splice_end,
        mid_starts,
        damage.delta,
      )
      splice_array_in_place(prev_modes, keep_count, splice_end, mid_modes)
      prev_diags = DiagnosticSet::from_array(diags)
      prev_total = total
      (
        {
          tokens: prev_tokens[:],
          starts: prev_starts[:],
          diagnostics: prev_diags,
        },
        eff_damage,
      )
    }
    { lex_full, lex_incremental, }
  }
  { create_session, }
}

///|
pub fn[T : TokenKinds, M : Eq] StatefulLexer::StatefulLexer(
  initial_mode~ : M,
  step~ : (StringView, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> StatefulLexer[T] {
  let resume_pred = can_resume.unwrap_or(fn(m) { m == initial_mode })
  StatefulLexer::chunked(
    initial_mode~,
    step=fn(view, mode, emit) {
      let (lex_step, next_mode) = step(view, mode)
      match lex_step {
        Token(tok, len~) => emit.token(tok, len~)
        Invalid(offset~, len~, message~) =>
          emit.invalid(offset~, len~, message~)
        Incomplete(expected~) => emit.incomplete(expected~)
        Done => ()
      }
      next_mode
    },
    can_resume=resume_pred,
  )
}

///|
/// Lexer strategy for a language.
pub(all) enum Lexer[T] {
  Stateless((StringView) -> LexStep[T])
  Stateful(StatefulLexer[T])
  Batch((@diagnostic.SourceId, String) -> LexResult[T])
}

///|
fn[T : TokenKinds] Lexer::open_session(self : Lexer[T]) -> LexerSession[T] {
  match self {
    Stateless(step) => open_stateless_session(step)
    Stateful(s) => (s.create_session)()
    Batch(f) => {
      let mut prev_tokens : ReadOnlyArray[TokenInfo[T]] = []
      let mut prev_starts : ReadOnlyArray[Int32] = []
      let mut prev_total : Int32 = 0
      {
        lex_full: fn(id, src) {
          let res = f(id, src)
          prev_tokens = res.tokens
          prev_starts = res.starts
          prev_total = src.length()
          {
            tokens: res.tokens[:],
            starts: res.starts[:],
            diagnostics: res.diagnostics,
          }
        },
        lex_incremental: fn(id, src, damage) {
          let res = f(id, src)
          let eff_damage = compute_effective_damage(
            prev_tokens,
            prev_starts,
            prev_total,
            res.tokens,
            res.starts,
            src.length(),
            damage,
            0,
            None,
          )
          prev_tokens = res.tokens
          prev_starts = res.starts
          prev_total = src.length()
          (
            {
              tokens: res.tokens[:],
              starts: res.starts[:],
              diagnostics: res.diagnostics,
            },
            eff_damage,
          )
        },
      }
    }
  }
}

///|
pub fn[T : TokenKinds] Lexer::lex(
  self : Lexer[T],
  source_id : @diagnostic.SourceId,
  source : String,
) -> LexResult[T] {
  let res = (self.open_session().lex_full)(source_id, source)
  {
    tokens: ReadOnlyArray::from_iter(res.tokens.iter()),
    starts: ReadOnlyArray::from_iter(res.starts.iter()),
    diagnostics: res.diagnostics,
  }
}
