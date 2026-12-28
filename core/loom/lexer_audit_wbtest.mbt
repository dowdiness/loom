///|
/// Whitebox tests for unified opaque `Lexer[T]`, coordinate-frame-pure
/// `LexEmitter::{zero_token, diagnostic}`, `Lexer::whole_source`, and
/// `IncrementalSession` invariants around zero-length tokens and diagnostic
/// boundaries.

///|
#derive(Eq)
priv enum AuditTok {
  Word
  AuditSpace
  Semi
}

///|
test "panic LexEmitter::diagnostic rejects negative offset" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.diagnostic(offset=-1, len=0, message="bad offset")
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic LexEmitter::diagnostic rejects negative len" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.diagnostic(offset=2, len=-1, message="bad len")
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic LexEmitter::diagnostic rejects span past remaining source" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Word, len=2)
    emit.diagnostic(offset=0, len=2, message="past eof")
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic Lexer::whole_source rejects incomplete source coverage" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Word, len=2)
  })
  ignore(lexer.lex("abc"))
}

///|
test "Lexer::chunked emits cursor-relative diagnostic via LexEmitter::diagnostic" {
  let lexer : Lexer[AuditTok] = Lexer::chunked(
    initial_mode=0,
    step=fn(cur, mode, emit) {
      if cur.at(0) == '!' {
        emit.diagnostic(
          offset=0,
          len=1,
          message="bang",
          code=@diagnostic.DiagnosticCode("E_BANG"),
        )
      }
      emit.token(Word, len=1)
      mode
    },
    can_resume=fn(_) { true },
  )
  let res = lexer.lex("ab!c", source_id=@diagnostic.SourceId("chunk-diag"))
  assert_eq(res.tokens().length(), 4)
  assert_eq(res.diagnostics().length(), 1)
  let diag = res.diagnostics().items()[0]
  assert_eq(diag_start(diag), 2)
  assert_eq(diag_end(diag), 3)
  assert_eq(diag.code.unwrap().0, "E_BANG")
}

///|
test "find_start_index returns first index for duplicate zero-length offsets" {
  let starts : Array[Int32] = [0, 3, 3, 3, 6]
  assert_eq(find_start_index(starts[:], 0), Some(0))
  assert_eq(find_start_index(starts[:], 3), Some(1))
  assert_eq(find_start_index(starts[:], 6), Some(4))
  assert_eq(find_start_index(starts[:], 2), None)
  assert_eq(find_start_index(starts[:], 7), None)
  let empty : Array[Int32] = []
  assert_eq(find_start_index(empty[:], 0), None)
  let leading_dups : Array[Int32] = [0, 0, 0, 4]
  assert_eq(find_start_index(leading_dups[:], 0), Some(0))
  assert_eq(find_start_index(leading_dups[:], 4), Some(3))
}

///|
test "find_keep_count includes zero-length tokens sitting at old_start" {
  let tokens : Array[TokenInfo[AuditTok]] = [
    TokenInfo(Word, len=2),
    TokenInfo(Word, len=1),
    TokenInfo(Semi, len=0),
    TokenInfo(Word, len=3),
  ]
  let starts : Array[Int32] = [0, 2, 3, 3]
  assert_eq(find_keep_count(tokens[:], starts[:], 3), 1)

  let tokens2 : Array[TokenInfo[AuditTok]] = [
    TokenInfo(Word, len=2),
    TokenInfo(Semi, len=0),
    TokenInfo(Word, len=3),
  ]
  let starts2 : Array[Int32] = [0, 2, 2]
  assert_eq(find_keep_count(tokens2[:], starts2[:], 2), 0)
  assert_eq(find_keep_count(tokens2[:], starts2[:], 3), 2)
  assert_eq(find_keep_count(tokens2[:], starts2[:], 6), 3)
}

///|
test "compute_effective_damage handles zero-length tokens at boundaries and empty input" {
  let empty_prev : TokenStreamView[AuditTok] = {
    tokens: [],
    starts: [],
    total: 0,
  }
  let non_empty_mid : TokenStreamView[AuditTok] = {
    tokens: [TokenInfo(Word, len=3), TokenInfo(Semi, len=0)][:],
    starts: [0, 3][:],
    total: 3,
  }
  let eff_empty = compute_effective_damage(empty_prev, non_empty_mid, {
    old_start: 0,
    old_end: 0,
    new_start: 0,
    new_end: 3,
    delta: 3,
  })
  assert_eq(eff_empty.old_start, 0)
  assert_eq(eff_empty.old_end, 0)
  assert_eq(eff_empty.new_end, 3)

  let eff_clear = compute_effective_damage(non_empty_mid, empty_prev, {
    old_start: 0,
    old_end: 3,
    new_start: 0,
    new_end: 0,
    delta: -3,
  })
  assert_eq(eff_clear.old_start, 0)
  assert_eq(eff_clear.old_end, 3)
  assert_eq(eff_clear.new_end, 0)

  let prev_no_semi : TokenStreamView[AuditTok] = {
    tokens: [TokenInfo(Word, len=2), TokenInfo(Word, len=2)][:],
    starts: [0, 2][:],
    total: 4,
  }
  let mid_with_semi : TokenStreamView[AuditTok] = {
    tokens: [
      TokenInfo(Word, len=2),
      TokenInfo(Semi, len=0),
      TokenInfo(Word, len=2),
    ][:],
    starts: [0, 2, 2][:],
    total: 4,
  }
  let eff_same = compute_effective_damage(prev_no_semi, mid_with_semi, {
    old_start: 2,
    old_end: 2,
    new_start: 2,
    new_end: 2,
    delta: 0,
  })
  assert_eq(eff_same.old_start, 2)
  assert_eq(eff_same.old_end, 2)
}

///|
test "Lexer::whole_source handles empty input and zero-length tokens at start, middle, and EOF" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(src, emit) {
    let total = src.length()
    if total == 0 {
      return
    }
    emit.zero_token(Semi)
    let mut pos : Int32 = 0
    while pos < total {
      if src[pos] == ' ' {
        emit.token(AuditSpace, len=1)
        emit.zero_token(Semi)
      } else {
        emit.token(Word, len=1)
      }
      pos += 1
    }
    emit.zero_token(Semi)
  })
  let session = lexer.open_session()
  let sid = @diagnostic.SourceId("ws-zero-test")
  let empty_res = (session.lex_full)(sid, "")
  assert_eq(empty_res.tokens.length(), 0)
  assert_eq(empty_res.starts.length(), 0)

  let (res1, _) = (session.lex_incremental)(sid, "a b", {
    old_start: 0,
    old_end: 0,
    new_start: 0,
    new_end: 3,
    delta: 3,
  })
  // [Semi@0, Word@0, Space@1, Semi@2, Word@2, Semi@3]
  assert_eq(res1.tokens.length(), 6)
  assert_eq(res1.starts[0], 0)
  assert_eq(res1.tokens[0].len, 0)
  assert_eq(res1.starts[3], 2)
  assert_eq(res1.tokens[3].len, 0)
  assert_eq(res1.starts[5], 3)
  assert_eq(res1.tokens[5].len, 0)

  let (res2, _) = (session.lex_incremental)(sid, "", {
    old_start: 0,
    old_end: 3,
    new_start: 0,
    new_end: 0,
    delta: -3,
  })
  assert_eq(res2.tokens.length(), 0)
}

///|
test "Lexer::chunked terminates cleanly when step emits nothing or only zero_token" {
  let source_id = @diagnostic.SourceId("chunked-non-advancing")
  let noop_calls : Ref[Int32] = Ref(0)
  let noop_lexer : Lexer[AuditTok] = Lexer::chunked(
    initial_mode=0,
    step=fn(_cur, mode, _emit) {
      noop_calls.val += 1
      mode
    },
    can_resume=fn(_) { true },
  )
  assert_eq(noop_lexer.lex("abc", source_id~).tokens.length(), 0)
  assert_eq(noop_calls.val, 1)

  let zero_calls : Ref[Int32] = Ref(0)
  let zero_only_lexer : Lexer[AuditTok] = Lexer::chunked(
    initial_mode=0,
    step=fn(_cur, mode, emit) {
      zero_calls.val += 1
      emit.zero_token(Semi)
      mode
    },
    can_resume=fn(_) { true },
  )
  let res = zero_only_lexer.lex("abc", source_id~)
  assert_eq(res.tokens.length(), 1)
  assert_eq(zero_calls.val, 1)

  // Follow-up incremental edit must stay in bounds (prev_modes.length() == prev_tokens.length()).
  let session = zero_only_lexer.open_session()
  let r0 = (session.lex_full)(source_id, "abc")
  assert_eq(r0.tokens.length(), 1)
  let (r1, _) = (session.lex_incremental)(source_id, "abdc", {
    old_start: 2,
    old_end: 2,
    new_start: 2,
    new_end: 3,
    delta: 1,
  })
  assert_eq(r1.tokens.length(), 1)
}

///|
test "collect_prefix_diagnostics excludes point diagnostics at relex_start without dropping non-empty ones" {
  let source_id = @diagnostic.SourceId("diag-boundary")
  let non_empty_ending_at_2 = make_diagnostic(
    source_id, "lexer", 0, 2, "span 0..2",
  )
  let point_at_0 = make_diagnostic(source_id, "lexer", 0, 0, "point at 0")
  let point_at_2 = make_diagnostic(source_id, "lexer", 2, 2, "point at 2")
  let point_at_5 = make_diagnostic(source_id, "lexer", 5, 5, "point at 5")
  let prev_diags = DiagnosticSet([
    non_empty_ending_at_2, point_at_0, point_at_2, point_at_5,
  ])

  // At relex_start == 0, nothing is kept in prefix (prevents [0, 0) duplication).
  assert_eq(collect_prefix_diagnostics(prev_diags, 0).length(), 0)

  // At relex_start == 2, [0, 2) and [0, 0) are kept; [2, 2) and [5, 5) are excluded.
  let prefix = collect_prefix_diagnostics(prev_diags, 2)
  assert_eq(prefix.length(), 2)

  // Even if relex_start == old_conv_pos == 2, [2, 2) is collected once (from suffix).
  let prev_starts : Array[Int32] = [0, 2, 5]
  append_shifted_suffix_diagnostics(
    prefix,
    prev_diags,
    source_id,
    prev_starts[:],
    Some(1),
    0,
  )
  let count_at_2 = prefix
    .iter()
    .filter(d => diag_start(d) == 2 && diag_end(d) == 2)
    .count()
  assert_eq(count_at_2, 1)
}

///|
test "Lexer::whole_source does not duplicate zero-length diagnostic at offset 0 on incremental edit" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(src, emit) {
    emit.diagnostic(
      offset=0,
      len=0,
      message="at-zero",
      code=@diagnostic.DiagnosticCode("E0"),
    )
    if src.length() > 0 {
      emit.token(Word, len=src.length())
    }
  })
  let session = lexer.open_session()
  let sid = @diagnostic.SourceId("ws-diag-zero")
  let r0 = (session.lex_full)(sid, "a")
  assert_eq(r0.diagnostics.length(), 1)
  let (r1, _) = (session.lex_incremental)(sid, "ab", {
    old_start: 0,
    old_end: 1,
    new_start: 0,
    new_end: 2,
    delta: 1,
  })
  assert_eq(r1.diagnostics.length(), 1)
  assert_eq(r1.diagnostics.items()[0].code.unwrap().0, "E0")
}

///|
test "panic LexEmitter::diagnostic rejects Int32 overflow in offset" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Word, len=1)
    emit.diagnostic(offset=2147483647, len=0, message="overflow offset")
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic LexEmitter::diagnostic rejects Int32 overflow in len" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Word, len=1)
    emit.diagnostic(offset=0, len=2147483647, message="overflow len")
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic LexEmitter::token rejects Int32 overflow in len" {
  let lexer : Lexer[AuditTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Word, len=1)
    emit.token(Word, len=2147483647)
  })
  ignore(lexer.lex("abc"))
}

///|
test "panic Lexer::chunked rejects diagnostic extending past emitted chunk span" {
  let lexer : Lexer[AuditTok] = Lexer::chunked(
    initial_mode=0,
    step=fn(_cur, mode, emit) {
      emit.diagnostic(offset=1, len=2, message="future span")
      emit.token(Word, len=1)
      mode
    },
    can_resume=fn(_) { true },
  )
  ignore(lexer.lex("abcdef"))
}

///|
test "panic LexEmitter::invalid rejects Int32 overflow in offset" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::whole_source(fn(_src, emit) {
    emit.token(Ident, len=1)
    emit.invalid(offset=2147483647, len=1, message="overflow invalid")
  })
  ignore(lexer.lex("abc"))
}
