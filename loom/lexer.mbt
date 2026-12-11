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
fn find_start_index(starts : ReadOnlyArray[Int32], target : Int32) -> Int32? {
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
priv struct LexerSession[T] {
  lex_full : (@diagnostic.SourceId, String) -> LexResult[T]
  lex_incremental : (@diagnostic.SourceId, String, DamageRange) -> (
    LexResult[T],
    DamageRange,
  )
}

///|
fn[T : TokenKinds] open_stateless_session(
  step : (StringView) -> LexStep[T],
) -> LexerSession[T] {
  let mut prev_tokens : ReadOnlyArray[TokenInfo[T]] = []
  let mut prev_starts : ReadOnlyArray[Int32] = []
  let mut prev_diags : DiagnosticSet = DiagnosticSet::empty()
  let mut prev_total : Int32 = 0
  let lex_full = fn(
    source_id : @diagnostic.SourceId,
    source : String,
  ) -> LexResult[T] {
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
    prev_tokens = ReadOnlyArray::from_array(tokens)
    prev_starts = ReadOnlyArray::from_array(starts)
    prev_diags = DiagnosticSet::from_array(diags)
    prev_total = total
    { tokens: prev_tokens, starts: prev_starts, diagnostics: prev_diags, }
  }
  let lex_incremental = fn(
    source_id : @diagnostic.SourceId,
    source : String,
    damage : DamageRange,
  ) -> (LexResult[T], DamageRange) {
    let old_len = prev_tokens.length()
    let mut keep_count = 0
    while keep_count < old_len &&
          prev_starts[keep_count] + prev_tokens[keep_count].len <
          damage.old_start {
      keep_count += 1
    }
    // 1-token conservative lookback so boundary token merges are re-lexed.
    if keep_count > 0 {
      keep_count -= 1
    }
    let relex_start = if keep_count < old_len {
      prev_starts[keep_count]
    } else {
      0
    }
    let tokens : Array[TokenInfo[T]] = Array(capacity=old_len + 8)
    let starts : Array[Int32] = Array(capacity=old_len + 8)
    let diags : Array[@diagnostic.Diagnostic] = []
    for i = 0; i < keep_count; i = i + 1 {
      tokens.push(prev_tokens[i])
      starts.push(prev_starts[i])
    }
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
        match find_start_index(prev_starts, old_pos) {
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
          tokens,
          starts,
          diags,
        ) {
        Some(next_pos) => pos = next_pos
        None => break
      }
    }
    match converged_old_idx {
      Some(old_idx) => {
        let old_conv_pos = prev_starts[old_idx]
        for i = old_idx; i < old_len; i = i + 1 {
          tokens.push(prev_tokens[i])
          starts.push(prev_starts[i] + damage.delta)
        }
        for d in prev_diags.items() {
          if diag_start(d) >= old_conv_pos {
            diags.push(shift_diagnostic(source_id, d, damage.delta))
          }
        }
      }
      None => ()
    }
    let next_tokens = ReadOnlyArray::from_array(tokens)
    let next_starts = ReadOnlyArray::from_array(starts)
    let eff_damage = compute_effective_damage(
      prev_tokens, prev_starts, prev_total, next_tokens, next_starts, total, damage,
      keep_count, converged_old_idx,
    )
    prev_tokens = next_tokens
    prev_starts = next_starts
    prev_diags = DiagnosticSet::from_array(diags)
    prev_total = total
    (
      { tokens: prev_tokens, starts: prev_starts, diagnostics: prev_diags, },
      eff_damage,
    )
  }
  { lex_full, lex_incremental, }
}

///|
/// Type-erased stateful lexer storing pure mode transitions.
pub struct StatefulLexer[T] {
  priv create_session : () -> LexerSession[T]
}

///|
pub fn[T : TokenKinds, M : Eq] StatefulLexer::StatefulLexer(
  initial_mode~ : M,
  step~ : (StringView, M) -> (LexStep[T], M),
  can_resume? : (M) -> Bool,
) -> StatefulLexer[T] {
  let resume_pred = can_resume.unwrap_or(fn(m) { m == initial_mode })
  let create_session = fn() -> LexerSession[T] {
    let mut prev_tokens : ReadOnlyArray[TokenInfo[T]] = []
    let mut prev_starts : ReadOnlyArray[Int32] = []
    let mut prev_modes : ReadOnlyArray[M] = []
    let mut prev_diags : DiagnosticSet = DiagnosticSet::empty()
    let mut prev_total : Int32 = 0
    let lex_full = fn(
      source_id : @diagnostic.SourceId,
      source : String,
    ) -> LexResult[T] {
      let tokens : Array[TokenInfo[T]] = []
      let starts : Array[Int32] = []
      let modes : Array[M] = []
      let diags : Array[@diagnostic.Diagnostic] = []
      let mut pos = 0
      let mut mode = initial_mode
      let total = source.length()
      while pos < total {
        modes.push(mode)
        let (lex_step, next_mode) = step(source[pos:], mode)
        mode = next_mode
        match
          apply_lex_step(lex_step, pos, total, source_id, tokens, starts, diags) {
          Some(next_pos) => pos = next_pos
          None => break
        }
      }
      prev_tokens = ReadOnlyArray::from_array(tokens)
      prev_starts = ReadOnlyArray::from_array(starts)
      prev_modes = ReadOnlyArray::from_array(modes)
      prev_diags = DiagnosticSet::from_array(diags)
      prev_total = total
      { tokens: prev_tokens, starts: prev_starts, diagnostics: prev_diags, }
    }
    let lex_incremental = fn(
      source_id : @diagnostic.SourceId,
      source : String,
      damage : DamageRange,
    ) -> (LexResult[T], DamageRange) {
      let old_len = prev_tokens.length()
      let mut keep_count = 0
      while keep_count < old_len &&
            prev_starts[keep_count] + prev_tokens[keep_count].len <
            damage.old_start {
        keep_count += 1
      }
      // 1-token conservative lookback so boundary token merges are re-lexed.
      if keep_count > 0 {
        keep_count -= 1
      }
      while keep_count > 0 && !resume_pred(prev_modes[keep_count]) {
        keep_count -= 1
      }
      let relex_start = if keep_count < old_len {
        prev_starts[keep_count]
      } else {
        0
      }
      let mut mode = if keep_count < old_len {
        prev_modes[keep_count]
      } else {
        initial_mode
      }
      let tokens : Array[TokenInfo[T]] = Array(capacity=old_len + 8)
      let starts : Array[Int32] = Array(capacity=old_len + 8)
      let modes : Array[M] = Array(capacity=old_len + 8)
      let diags : Array[@diagnostic.Diagnostic] = []
      for i = 0; i < keep_count; i = i + 1 {
        tokens.push(prev_tokens[i])
        starts.push(prev_starts[i])
        modes.push(prev_modes[i])
      }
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
          match find_start_index(prev_starts, old_pos) {
            Some(old_idx) =>
              if prev_modes[old_idx] == mode && resume_pred(mode) {
                converged_old_idx = Some(old_idx)
                break
              }
            None => ()
          }
        }
        modes.push(mode)
        let (lex_step, next_mode) = step(source[pos:], mode)
        mode = next_mode
        match
          apply_lex_step(lex_step, pos, total, source_id, tokens, starts, diags) {
          Some(next_pos) => pos = next_pos
          None => break
        }
      }
      match converged_old_idx {
        Some(old_idx) => {
          let old_conv_pos = prev_starts[old_idx]
          for i = old_idx; i < old_len; i = i + 1 {
            tokens.push(prev_tokens[i])
            starts.push(prev_starts[i] + damage.delta)
            modes.push(prev_modes[i])
          }
          for d in prev_diags.items() {
            if diag_start(d) >= old_conv_pos {
              diags.push(shift_diagnostic(source_id, d, damage.delta))
            }
          }
        }
        None => ()
      }
      let next_tokens = ReadOnlyArray::from_array(tokens)
      let next_starts = ReadOnlyArray::from_array(starts)
      let eff_damage = compute_effective_damage(
        prev_tokens, prev_starts, prev_total, next_tokens, next_starts, total, damage,
        keep_count, converged_old_idx,
      )
      prev_tokens = next_tokens
      prev_starts = next_starts
      prev_modes = ReadOnlyArray::from_array(modes)
      prev_diags = DiagnosticSet::from_array(diags)
      prev_total = total
      (
        { tokens: prev_tokens, starts: prev_starts, diagnostics: prev_diags, },
        eff_damage,
      )
    }
    { lex_full, lex_incremental, }
  }
  { create_session, }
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
          res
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
          (res, eff_damage)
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
  (self.open_session().lex_full)(source_id, source)
}
