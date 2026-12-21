///|
#derive(Eq)
priv enum LookaheadTestTok {
  Ident
  Space
  Err
  Eof
}

///|
impl Show for LookaheadTestTok with fn output(self, logger) {
  let name = match self {
    Ident => "Ident"
    Space => "Space"
    Err => "Err"
    Eof => "Eof"
  }
  logger.write_string(name)
}

///|
impl @seam.ToRawKind for LookaheadTestTok with fn to_raw(self) {
  match self {
    Ident => @seam.RawKind(0)
    Space => @seam.RawKind(1)
    Err => @seam.RawKind(2)
    Eof => @seam.RawKind(3)
  }
}

///|
impl TokenKinds for LookaheadTestTok with fn eof() {
  Eof
}

///|
impl TokenKinds for LookaheadTestTok with fn error() {
  Err
}

///|
impl TokenKinds for LookaheadTestTok with fn trivia() {
  [Space]
}

///|
priv enum LookaheadTestKind {
  Root
  Item
  Wrapped
  IdentTok
  ErrKind
}

///|
impl @seam.ToRawKind for LookaheadTestKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(10)
    Item => @seam.RawKind(11)
    Wrapped => @seam.RawKind(12)
    IdentTok => @seam.RawKind(13)
    ErrKind => @seam.RawKind(14)
  }
}

///|
impl SyntaxKinds for LookaheadTestKind with fn root() {
  Root
}

///|
impl SyntaxKinds for LookaheadTestKind with fn error() {
  ErrKind
}

///|
fn make_lookahead_test_ctx(
  source : String,
) -> SyntaxContext[LookaheadTestTok, LookaheadTestKind] {
  let tokens : Array[TokenInfo[LookaheadTestTok]] = []
  let mut i = 0
  while i < source.length() {
    let ch = source.code_unit_at(i).to_int()
    if ch == 0x20 {
      tokens.push(TokenInfo(Space, len=1))
    } else {
      tokens.push(TokenInfo(Ident, len=1))
    }
    i += 1
  }
  let lex = LexResult(tokens)
  SyntaxContext(
    @diagnostic.SourceId("lookahead-test"),
    source,
    {
      tokens: lex.tokens[:],
      starts: lex.starts[:],
      diagnostics: lex.diagnostics,
    },
    64,
    @seam.SyntaxPolicy(
      trivia_kinds=[@seam.RawKind(1)],
      error_kind=@seam.RawKind(14),
    ),
    [@seam.RawKind(1)],
    @seam.RawKind(3),
  )
}

///|
#derive(Debug)
priv enum LookaheadOp {
  Bump
  NodeWrap
  InsertEmpty
  EmitError
  NestedBump
}

///|
#derive(Debug)
priv struct LookaheadScenario {
  token_count : Int32
  ops : Array[LookaheadOp]
  backtrack_depth : Int32
}

///|
impl @cqc.Arbitrary for LookaheadScenario with fn arbitrary(size, rs) {
  let token_count = @cqc.int_range(2, 8, inclusive=true).run(size, rs)
  let op_count = @cqc.int_range(1, 6, inclusive=true).run(size, rs)
  let ops : Array[LookaheadOp] = []
  for _ in 0..<op_count {
    let op = @cqc.elements([
      LookaheadOp::Bump,
      NodeWrap,
      InsertEmpty,
      EmitError,
      NestedBump,
    ]).run(size, rs)
    ops.push(op)
  }
  let backtrack_depth = @cqc.int_range(1, 3, inclusive=true).run(size, rs)
  { token_count, ops, backtrack_depth, }
}

///|
impl @shrink.Shrink for LookaheadScenario with fn shrink(self) {
  let out : Array[LookaheadScenario] = []
  if self.ops.length() > 1 {
    out.push({ ..self, ops: self.ops[:self.ops.length() - 1].to_owned(), })
  }
  if self.token_count > 2 {
    out.push({ ..self, token_count: self.token_count - 1, })
  }
  if self.backtrack_depth > 1 {
    out.push({ ..self, backtrack_depth: self.backtrack_depth - 1, })
  }
  out.iter()
}

///|
fn make_spaced_letters(count : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<count {
    if i > 0 {
      sb.write_char(' ')
    }
    sb.write_char(Int32::unsafe_to_char('a'.to_int() + i % 26))
  }
  sb.to_string()
}

///|
test "property: SyntaxContext::lookahead suppresses events and diagnostics while tracking lookahead_end" {
  @qc.quick_check_fn(fn(sc : LookaheadScenario) {
    let source = make_spaced_letters(sc.token_count)
    let ctx = make_lookahead_test_ctx(source)
    let mut all_ok = true
    let mut max_seen = 0
    let outer = ctx.node(Root, () => {
      let first = ctx.node(Item, () => ctx.bump(IdentTok))
      let events_before = ctx.events.length()
      let diags_before = ctx.diagnostics.length()
      let pos_before = ctx.pos
      max_seen = pos_before
      let seen = ctx.lookahead(() => {
        for op in sc.ops {
          match op {
            Bump => if !ctx.at_eof() { ctx.bump(IdentTok) }
            NodeWrap => {
              let inner = ctx.node(Item, () => {
                if !ctx.at_eof() {
                  ctx.bump(IdentTok)
                }
              })
              let _ = ctx.wrap(inner, Wrapped, () => {
                if !ctx.at_eof() {
                  ctx.bump(IdentTok)
                }
              })
            }
            InsertEmpty => ctx.insert_empty(IdentTok)
            EmitError => ctx.error_at_current("suppressed")
            NestedBump =>
              ctx.lookahead(() => if !ctx.at_eof() { ctx.bump(IdentTok) })
          }
          if ctx.pos > max_seen {
            max_seen = ctx.pos
          }
          if ctx.events.length() != events_before ||
            ctx.diagnostics.length() != diags_before {
            all_ok = false
          }
        }
        ctx.pos
      })
      if seen > max_seen {
        max_seen = seen
      }
      if ctx.pos != pos_before ||
        ctx.lookahead_depth != 0 ||
        ctx.events.length() != events_before ||
        ctx.diagnostics.length() != diags_before {
        all_ok = false
      }
      // Wrapping the outer marker after lookahead still works untouched.
      let _ = ctx.wrap(first, Wrapped, () => {
        if !ctx.at_eof() {
          ctx.bump(IdentTok)
        }
      })
      while !ctx.at_eof() {
        ctx.bump(IdentTok)
      }
    })
    @qc.property(
      all_ok && outer.lookahead_end >= max_seen && ctx.diagnostics.is_empty(),
    )
    |> @qc.classify(
      sc.ops.iter().any(op => op is EmitError),
      "suppressed-error",
    )
    |> @qc.classify(
      sc.ops.iter().any(op => op is NestedBump),
      "nested-lookahead",
    )
  })
}

///|
test "property: SyntaxContext::lookahead restores depth and position on nested Backtrack" {
  @qc.quick_check_fn(fn(sc : LookaheadScenario) {
    let source = make_spaced_letters(sc.token_count)
    let ctx = make_lookahead_test_ctx(source)
    fn descend(depth : Int32) -> Unit raise Backtrack {
      ctx.lookahead(() => {
        if !ctx.at_eof() {
          ctx.bump(IdentTok)
        }
        if depth <= 1 {
          raise Backtrack
        }
        descend(depth - 1)
      })
    }
    let caught : Unit? = ctx.try_parse(() => descend(sc.backtrack_depth))
    @qc.property(
      caught is None &&
      ctx.pos == 0 &&
      ctx.lookahead_depth == 0 &&
      ctx.events.is_empty() &&
      ctx.diagnostics.is_empty(),
    )
    |> @qc.classify(sc.backtrack_depth >= 2, "nested-backtrack")
  })
}

///|
fn wbtest_step_word(view : StringView) -> LexStep[LookaheadTestTok] {
  if view.length() == 0 {
    return Done
  }
  if view.code_unit_at(0).to_int() == 0x20 {
    return Token(Space, len=1)
  }
  let mut len = 1
  while len < view.length() && view.code_unit_at(len).to_int() != 0x20 {
    len += 1
  }
  Token(Ident, len~)
}

///|
#derive(Debug)
priv struct WordEditStep {
  start_ratio : Int32
  del_len : Int32
  inserted : String
}

///|
#derive(Debug)
priv struct WordEditTrace {
  words : Array[String]
  steps : Array[WordEditStep]
}

///|
impl @cqc.Arbitrary for WordEditTrace with fn arbitrary(size, rs) {
  let word_count = @cqc.int_range(3, 7, inclusive=true).run(size, rs)
  let vocab = ["aa", "bb", "cc", "dd", "ee", "one", "two", "three"]
  let words : Array[String] = []
  for _ in 0..<word_count {
    words.push(@cqc.elements(vocab).run(size, rs))
  }
  let step_count = @cqc.int_range(1, 4, inclusive=true).run(size, rs)
  let replacements = ["", "z", "bbb", "x y", "  ", "longer_word", "a b c", "q"]
  let steps : Array[WordEditStep] = []
  for _ in 0..<step_count {
    let start_ratio = @cqc.int_range(0, 99, inclusive=true).run(size, rs)
    let del_len = @cqc.int_range(0, 5, inclusive=true).run(size, rs)
    let inserted = @cqc.elements(replacements).run(size, rs)
    steps.push({ start_ratio, del_len, inserted, })
  }
  { words, steps, }
}

///|
impl @shrink.Shrink for WordEditTrace with fn shrink(self) {
  let out : Array[WordEditTrace] = []
  if self.steps.length() > 1 {
    out.push({ ..self, steps: self.steps[:self.steps.length() - 1].to_owned(), })
  }
  if self.words.length() > 3 {
    out.push({ ..self, words: self.words[:self.words.length() - 1].to_owned(), })
  }
  out.iter()
}

///|
fn materialize_word_edit(
  src : String,
  step : WordEditStep,
) -> @text_change.ChangeSet raise {
  let len = src.length()
  let start = if len == 0 { 0 } else { step.start_ratio % (len + 1) }
  let max_del = len - start
  let delete_len = if step.del_len > max_del { max_del } else { step.del_len }
  @text_change.ChangeSet(source_length=len, changes=[
    @text_change.ReplaceRange(start~, delete_len~, inserted=step.inserted),
  ])
}

///|
test "property: Parser::apply_changes preserves physical_equal on untouched reused CST subtrees" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateless(wbtest_step_word)
  let language : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer~,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let _ = ctx.node(Item, () => ctx.bump(IdentTok))
      }
    },
    reuse_threshold=1,
  )
  @qc.quick_check_fn_error(fn(trace : WordEditTrace) raise {
    let words = if trace.words.length() < 4 {
      ["aa", "bb", "cc", "dd"]
    } else {
      trace.words
    }
    let src0 = words.join(" ")
    let parser = Parser(
      src0,
      language,
      source_id=@diagnostic.SourceId("reuse-id"),
    )
    let before = parser.snapshot()
    let before_children = before.syntax.cst_node().elements()
    let mid_start = words[0].length() + 1
    let mid_len = words[1].length()
    let inserted = if trace.steps[0].inserted.is_empty() {
      "z"
    } else {
      trace.steps[0].inserted
    }
    let cs = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(start=mid_start, delete_len=mid_len, inserted~),
    ])
    let after = parser.apply_changes(cs)
    let full = language.parse_once(
      after.source,
      source_id=@diagnostic.SourceId("reuse-id"),
    )
    let after_children = after.syntax.cst_node().elements()
    let first_shared = match (before_children[0], after_children[0]) {
      (@seam.CstElement::Node(a), @seam.CstElement::Node(b)) =>
        physical_equal(a, b)
      _ => false
    }
    let last_shared = match
      (
        before_children[before_children.length() - 1],
        after_children[after_children.length() - 1],
      ) {
      (@seam.CstElement::Node(a), @seam.CstElement::Node(b)) =>
        physical_equal(a, b)
      _ => false
    }
    let delta = inserted.length() - mid_len
    @qc.property(
      after.syntax == full.syntax &&
      after.reuse_count > 0 &&
      first_shared &&
      last_shared,
    )
    |> @qc.classify(delta > 0, "grow")
    |> @qc.classify(delta < 0, "shrink")
    |> @qc.classify(delta == 0, "same-len")
    |> @qc.classify(inserted.contains(" "), "token-split")
  })
}

///|
test "property: StatefulLexer in-place splice matches full lex across arbitrary edit sequences" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
    StatefulLexer(initial_mode=0, step=fn(view, mode) {
      (wbtest_step_word(view), mode)
    }),
  )
  let source_id = @diagnostic.SourceId("splice-test")
  @qc.quick_check_fn_error(fn(trace : WordEditTrace) raise {
    let session = lexer.open_session()
    let mut src = trace.words.join(" ")
    let _ = (session.lex_full)(source_id, src)
    let mut ok = true
    let mut hit_eof_edit = false
    for step in trace.steps {
      let cs = materialize_word_edit(src, step)
      match DamageRange::from_change_set(cs) {
        None => continue
        Some(damage) => {
          if damage.old_end == src.length() {
            hit_eof_edit = true
          }
          src = cs.apply(src).unwrap()
          let (inc, _) = (session.lex_incremental)(source_id, src, damage)
          let fresh = lexer.lex(src, source_id~)
          if inc.tokens.length() != fresh.tokens().length() ||
            inc.starts.length() != fresh.starts().length() {
            ok = false
            break
          }
          for i in 0..<inc.tokens.length() {
            if inc.tokens[i] != fresh.tokens()[i] ||
              inc.starts[i] != fresh.starts()[i] {
              ok = false
              break
            }
          }
          if !ok {
            break
          }
        }
      }
    }
    @qc.property(ok)
    |> @qc.classify(hit_eof_edit, "eof-boundary-edit")
    |> @qc.classify(trace.steps.length() >= 3, "multi-step")
  })
}

///|
test "property: StatefulLexer::chunked keeps prefix chunk non-resumable and resumes after chunk" {
  let source_id = @diagnostic.SourceId("chunked-test")
  @qc.quick_check_fn_error(fn(trace : WordEditTrace) raise {
    let words = if trace.words.length() < 5 {
      ["aa", "bb", "cc", "dd", "ee"]
    } else {
      trace.words
    }
    let step_starts : Array[Int32] = []
    let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
      StatefulLexer::chunked(
        initial_mode=0,
        step=fn(view, mode, emit) {
          step_starts.push(view.start_offset())
          let data = view.data()
          let start = view.start_offset()
          let total = data.length()
          if mode == 0 {
            let mut pos = start
            let mut emitted = 0
            while pos < total && emitted < 2 {
              match wbtest_step_word(data[pos:]) {
                Token(tok, len~) => {
                  emit.token(tok, len~)
                  pos += len
                  emitted += 1
                }
                _ => break
              }
            }
            1
          } else {
            match wbtest_step_word(view) {
              Token(tok, len~) => emit.token(tok, len~)
              _ => ()
            }
            1
          }
        },
        can_resume=fn(_) { true },
      ),
    )
    let session = lexer.open_session()
    let src0 = words.join(" ")
    let _ = (session.lex_full)(source_id, src0)

    // Edit 1: inside token 1 (the space after word 0) of the atomic prefix chunk -> must walk back to 0.
    step_starts.clear()
    let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
      @text_change.ReplaceRange(
        start=words[0].length(),
        delete_len=1,
        inserted="  ",
      ),
    ])
    let src1 = cs1.apply(src0).unwrap()
    let (inc1, _) = (session.lex_incremental)(
      source_id,
      src1,
      DamageRange::from_change_set(cs1).unwrap(),
    )
    let fresh1 = lexer.lex(src1, source_id~)
    let mut ok = step_starts.length() > 0 &&
      step_starts[0] == 0 &&
      inc1.tokens.length() == fresh1.tokens().length() &&
      inc1.starts.length() == fresh1.starts().length()
    if ok {
      for i in 0..<inc1.tokens.length() {
        if inc1.tokens[i] != fresh1.tokens()[i] ||
          inc1.starts[i] != fresh1.starts()[i] {
          ok = false
          break
        }
      }
    }

    // Edit 2: well after the prefix chunk (on the last word) -> must resume with step_starts[0] > 0.
    if ok {
      step_starts.clear()
      let last_word = words[words.length() - 1]
      let last_start = src1.length() - last_word.length()
      let replacement = if trace.steps[0].inserted.is_empty() {
        "zzzz"
      } else {
        trace.steps[0].inserted
      }
      let cs2 = @text_change.ChangeSet(source_length=src1.length(), changes=[
        @text_change.ReplaceRange(
          start=last_start,
          delete_len=last_word.length(),
          inserted=replacement,
        ),
      ])
      let src2 = cs2.apply(src1).unwrap()
      let (inc2, _) = (session.lex_incremental)(
        source_id,
        src2,
        DamageRange::from_change_set(cs2).unwrap(),
      )
      let fresh2 = lexer.lex(src2, source_id~)
      ok = step_starts.length() > 0 &&
        step_starts[0] > 0 &&
        inc2.tokens.length() == fresh2.tokens().length() &&
        inc2.starts.length() == fresh2.starts().length()
      if ok {
        for i in 0..<inc2.tokens.length() {
          if inc2.tokens[i] != fresh2.tokens()[i] ||
            inc2.starts[i] != fresh2.starts()[i] {
            ok = false
            break
          }
        }
      }
    }
    @qc.property(ok)
  })
}
