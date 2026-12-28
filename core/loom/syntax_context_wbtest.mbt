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
impl TokenKinds for LookaheadTestTok with fn eof() {
  Eof
}

///|
impl TokenKinds for LookaheadTestTok with fn error() {
  Err
}

///|
priv enum LookaheadTestKind {
  Root
  Item
  Wrapped
  IdentTok
  SpaceTok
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
    SpaceTok => @seam.RawKind(15)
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
impl SyntaxKinds for LookaheadTestKind with fn trivia_kinds() {
  [SpaceTok]
}

///|
fn lookahead_token_kind(tok : LookaheadTestTok) -> LookaheadTestKind {
  match tok {
    Ident => IdentTok
    Space => SpaceTok
    Err | Eof => ErrKind
  }
}

///|
fn make_lookahead_test_ctx(
  source : String,
) -> SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit] {
  let tokens = [
    for ch in source => {
      if ch == ' ' {
        TokenInfo(Space, len=1)
      } else {
        TokenInfo(Ident, len=1)
      }
    }
  ]
  let lex = LexResult(tokens)
  SyntaxContext(
    @diagnostic.SourceId("lookahead-test"),
    source,
    {
      tokens: lex.tokens[:],
      starts: lex.starts[:],
      diagnostics: lex.diagnostics,
    },
    (),
    64,
    None,
    @seam.SyntaxPolicy(trivia_kinds=[@seam.RawKind(15)], error_kinds=[
      @seam.RawKind(14),
    ]),
    SingleTrivia(@seam.RawKind(15)),
    fn(tok) { @seam.ToRawKind::to_raw(lookahead_token_kind(tok)) },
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
impl Shrink for LookaheadOp

///|
#derive(Debug)
priv struct LookaheadOpsCase {
  token_count : Int32
  ops : Array[LookaheadOp]
}

///|
impl Arbitrary for LookaheadOpsCase with fn arbitrary(size, rs) {
  let op_gen = elements([
    LookaheadOp::Bump,
    NodeWrap,
    InsertEmpty,
    EmitError,
    NestedBump,
  ])
  let ops_gen = int_range(1, 6, inclusive=true).flat_map(n => {
    op_gen.array_with_size(n)
  })
  int_range(2, 8, inclusive=true)
  .zip_with(ops_gen, (token_count, ops) => { token_count, ops, })
  .run(size, rs)
}

///|
impl Shrink for LookaheadOpsCase with fn shrink(self) {
  let shrink_ops = Shrink::shrink(self.ops)
    .filter(ops => !ops.is_empty())
    .map(ops => { ..self, ops, })
  let shrink_tokens = Shrink::shrink(self.token_count)
    .filter(n => n >= 2)
    .map(token_count => { ..self, token_count, })
  shrink_ops.concat(shrink_tokens)
}

///|
#derive(Debug)
priv struct LookaheadBacktrackCase {
  token_count : Int32
  backtrack_depth : Int32
}

///|
impl Arbitrary for LookaheadBacktrackCase with fn arbitrary(size, rs) {
  int_range(2, 8, inclusive=true)
  .zip_with(int_range(1, 3, inclusive=true), (token_count, backtrack_depth) => {
    token_count,
    backtrack_depth,
  })
  .run(size, rs)
}

///|
impl Shrink for LookaheadBacktrackCase with fn shrink(self) {
  let shrink_depth = Shrink::shrink(self.backtrack_depth)
    .filter(d => d >= 1)
    .map(backtrack_depth => { ..self, backtrack_depth, })
  let shrink_tokens = Shrink::shrink(self.token_count)
    .filter(n => n >= 2)
    .map(token_count => { ..self, token_count, })
  shrink_depth.concat(shrink_tokens)
}

///|
fn make_spaced_letters(count : Int32) -> String {
  [
    for i in 0..<count => {
      Int32::unsafe_to_char('a'.to_int() + i % 26).to_string()
    }
  ].join(" ")
}

///|
test "property: SyntaxContext::lookahead suppresses events and diagnostics while tracking lookahead_end" {
  check(
    (sc : LookaheadOpsCase) => {
      let ctx = make_lookahead_test_ctx(make_spaced_letters(sc.token_count))
      let mut invariant_ok = true
      let mut max_seen_offset = 0
      let outer = ctx.node(Root, () => {
        let first = ctx.node(Item, () => ctx.bump())
        let events_before = ctx.events.length()
        let diags_before = ctx.diagnostics.length()
        let pos_before = ctx.pos
        max_seen_offset = ctx.current_byte_offset()
        let seen_offset = ctx.lookahead(() => {
          for op in sc.ops {
            match op {
              Bump => if !ctx.at_eof() { ctx.bump() }
              NodeWrap => {
                let inner = ctx.node(Item, () => if !ctx.at_eof() { ctx.bump() })
                let _ = ctx.wrap(inner, Wrapped, () => {
                  if !ctx.at_eof() {
                    ctx.bump()
                  }
                })
              }
              InsertEmpty => ctx.insert_empty(IdentTok)
              EmitError => ctx.error_at_current("suppressed")
              NestedBump => ctx.lookahead(() => if !ctx.at_eof() { ctx.bump() })
            }
            max_seen_offset = @cmp.maximum(
              max_seen_offset,
              ctx.current_byte_offset(),
            )
            if ctx.events.length() != events_before ||
              ctx.diagnostics.length() != diags_before {
              invariant_ok = false
            }
          }
          ctx.current_byte_offset()
        })
        max_seen_offset = @cmp.maximum(max_seen_offset, seen_offset)
        if ctx.pos != pos_before ||
          ctx.lookahead_depth != 0 ||
          ctx.events.length() != events_before ||
          ctx.diagnostics.length() != diags_before {
          invariant_ok = false
        }
        let _ = ctx.wrap(first, Wrapped, () => if !ctx.at_eof() { ctx.bump() })
        while !ctx.at_eof() {
          ctx.bump()
        }
      })
      invariant_ok &&
      outer.lookahead_end >= max_seen_offset &&
      ctx.diagnostics.is_empty()
    },
    observe=sc => {
      [
        classify(sc.ops.iter().any(op => op is EmitError), "suppressed-error"),
        classify(sc.ops.iter().any(op => op is NestedBump), "nested-lookahead"),
      ]
    },
  )
}

///|
test "property: SyntaxContext::lookahead restores depth and position on nested Backtrack" {
  check(
    (sc : LookaheadBacktrackCase) => {
      let ctx = make_lookahead_test_ctx(make_spaced_letters(sc.token_count))
      fn descend(depth : Int32) -> Unit raise Backtrack {
        ctx.lookahead(() => {
          if !ctx.at_eof() {
            ctx.bump()
          }
          if depth <= 1 {
            raise Backtrack
          }
          descend(depth - 1)
        })
      }
      let caught : Unit? = ctx.try_parse(() => descend(sc.backtrack_depth))
      caught is None &&
      ctx.pos == 0 &&
      ctx.lookahead_depth == 0 &&
      ctx.events.is_empty() &&
      ctx.diagnostics.is_empty()
    },
    observe=sc => [classify(sc.backtrack_depth >= 2, "nested-backtrack")],
  )
}

///|
fn wbtest_step_word(cur : LexCursor) -> LexStep[LookaheadTestTok] {
  let raw = cur.at(0)
  if raw < 0 {
    return Done
  }
  if raw == ' ' {
    return Token(Space, len=1)
  }
  let len = cur.skip_while(1, ch => ch != ' ')
  Token(Ident, len~)
}

///|
#derive(Debug)
priv struct WordEditStep {
  start_pct : Int32
  del_len : Int32
  inserted : String
}

///|
impl Shrink for WordEditStep

///|
#derive(Debug)
priv struct WordEditTrace {
  words : Array[String]
  steps : Array[WordEditStep]
}

///|
impl Arbitrary for WordEditTrace with fn arbitrary(size, rs) {
  let vocab = ["aa", "bb", "cc", "dd", "ee", "one", "two", "three"]
  let replacements = ["", "z", "bbb", "x y", "  ", "longer_word", "a b c", "q"]
  let words_gen = int_range(5, 8, inclusive=true).flat_map(n => {
    elements(vocab).array_with_size(n)
  })
  let step_gen = int_range(0, 100, inclusive=true).zip_with3(
    int_range(0, 5, inclusive=true),
    elements(replacements),
    (start_pct, del_len, inserted) => { start_pct, del_len, inserted, },
  )
  let steps_gen = int_range(1, 4, inclusive=true).flat_map(n => {
    step_gen.array_with_size(n)
  })
  words_gen
  .zip_with(steps_gen, (words, steps) => { words, steps, })
  .run(size, rs)
}

///|
impl Shrink for WordEditTrace with fn shrink(self) {
  let shrink_steps = Shrink::shrink(self.steps)
    .filter(steps => !steps.is_empty())
    .map(steps => { ..self, steps, })
  let shrink_words = Shrink::shrink(self.words)
    .filter(words => words.length() >= 5)
    .map(words => { ..self, words, })
  shrink_steps.concat(shrink_words)
}

///|
fn materialize_word_edit(
  src : String,
  step : WordEditStep,
) -> @text_change.ChangeSet raise {
  let len = src.length()
  let start = step.start_pct * len / 100
  let delete_len = @cmp.minimum(step.del_len, len - start)
  @text_change.ChangeSet::without_source(old_length=len, edits=[
    { start, end: start + delete_len, text: step.inserted, },
  ])
}

///|
fn lex_slices_equal(
  inc : SessionLexResult[LookaheadTestTok],
  fresh : LexResult[LookaheadTestTok],
) -> Bool {
  inc.tokens.length() == fresh.tokens().length() &&
  inc.starts.length() == fresh.starts().length() &&
  inc.tokens.iter().zip(fresh.tokens().iter()).all(pair => pair.0 == pair.1) &&
  inc.starts.iter().zip(fresh.starts().iter()).all(pair => pair.0 == pair.1)
}

///|
test "property: Parser::apply_changes preserves physical_equal on untouched reused CST subtrees" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateless(wbtest_step_word)
  let language : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer~,
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let _ = ctx.node(Item, () => ctx.bump())
      }
    },
    reuse_threshold=1,
  )
  check(
    (trace : WordEditTrace) => {
      let src0 = trace.words.join(" ")
      let parser = Parser(
        src0,
        language,
        source_id=@diagnostic.SourceId("reuse-id"),
      )
      let before_children = parser.snapshot().syntax.cst_node().elements()
      let mid_start = trace.words[0].length() + 1
      let mid_len = trace.words[1].length()
      let inserted = if trace.steps[0].inserted.is_empty() {
        "z"
      } else {
        trace.steps[0].inserted
      }
      let cs = @text_change.ChangeSet::without_source(
        old_length=src0.length(),
        edits=[{ start: mid_start, end: mid_start + mid_len, text: inserted, }],
      )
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
      after.syntax == full.syntax &&
      after.reuse_count > 0 &&
      first_shared &&
      last_shared
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
/// Edits the word after a `Wrapped` node of three items while the root state
/// changes from 0 to `next_state`, and returns how many nodes were reused.
fn reuse_count_after_state_change(
  next_state~ : Int32,
  wrap : (
    SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
    Int32,
    () -> Unit,
  ) -> Unit,
) -> Int32 raise {
  let state = Ref(0)
  let item = (
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
  ) => ignore(ctx.node(Item, () => ctx.bump()))
  let language : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    initial_state=0,
    parse=(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
    ) => {
      wrap(ctx, state.val, () => {
        for _ in 0..<3 {
          item(ctx)
        }
      })
      ctx.bump()
    },
    reuse_threshold=1,
  )
  let parser = Parser(
    "aa bb cc dd",
    language,
    source_id=@diagnostic.SourceId("node-state"),
  )
  state.val = next_state
  parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=11, start=10, end=11, text="e"),
  ).reuse_count
}

///|
test "with_state covers a node and all descendants by Eq" {
  let scoped = (
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
    s : Int32,
    body : () -> Unit,
  ) => ctx.with_state(s, () => ignore(ctx.node(Wrapped, body)))
  assert_eq(reuse_count_after_state_change(next_state=0, scoped), 1)
  assert_eq(reuse_count_after_state_change(next_state=1, scoped), 0)
}

///|
test "with_state replaces rather than chains, so returning to a state reuses" {
  let outer_and_reset = (
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
    s : Int32,
    body : () -> Unit,
  ) => {
    ctx.with_state(s, () => {
      ignore(ctx.node(Wrapped, () => ctx.with_state(0, body)))
    })
  }
  // Same state: outer Wrapped is reused as 1 node.
  assert_eq(reuse_count_after_state_change(next_state=0, outer_and_reset), 1)
  // Different outer state: Wrapped reparses, but inner items reset to state 0 and all 3 reuse.
  assert_eq(reuse_count_after_state_change(next_state=1, outer_and_reset), 3)
}

///|
test "max_depth rejects reuse only when current depth + reach exceeds limit" {
  fn parse_nested(
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit],
  ) -> Unit {
    if ctx.at_eof() {
      return
    }
    if ctx.depth_exceeded() {
      ctx.error_at_current("too deep")
      ctx.bump()
      return
    }
    ignore(
      ctx.node(Wrapped, () => {
        ctx.bump()
        parse_nested(ctx)
      }),
    )
  }
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=parse_nested,
    reuse_threshold=1,
    max_depth=3,
  )
  // 2 nested nodes: depth checks reach 2. Prepending 1 keeps max depth 3 <= 3 (reused!).
  let p1 = Parser("a b", lang, source_id=@diagnostic.SourceId("depth-ok"))
  let s1 = p1.apply_changes(
    @text_change.ChangeSet::replace(old_length=3, start=0, end=0, text="x "),
  )
  let f1 = lang.parse_once(
    s1.source,
    source_id=@diagnostic.SourceId("depth-ok"),
  )
  assert_eq(s1.syntax, f1.syntax)
  assert_eq(s1.diagnostics, f1.diagnostics)
  assert_eq(s1.diagnostics.length(), 0)
  assert_eq(s1.reuse_count > 0, true)

  // Prepending 2 more pushes depth to 5 > 3: must reject reuse and emit diagnostics matching full parse.
  let s2 = p1.apply_changes(
    @text_change.ChangeSet::replace(old_length=5, start=0, end=0, text="y z "),
  )
  let f2 = lang.parse_once(
    s2.source,
    source_id=@diagnostic.SourceId("depth-ok"),
  )
  assert_eq(s2.syntax, f2.syntax)
  assert_eq(s2.diagnostics, f2.diagnostics)
  assert_eq(s2.diagnostics.length() > 0, true)
}

///|
test "property: StatefulLexer in-place splice matches full lex across arbitrary edit sequences" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
    StatefulLexer(initial_mode=0, step=fn(cur, mode) {
      (wbtest_step_word(cur), mode)
    }),
  )
  let source_id = @diagnostic.SourceId("splice-test")
  check(
    (trace : WordEditTrace) => {
      let session = lexer.open_session()
      let mut src = trace.words.join(" ")
      let _ = (session.lex_full)(source_id, src)
      for step in trace.steps {
        let cs = materialize_word_edit(src, step)
        match DamageRange::from_change_set(cs) {
          None => continue
          Some(damage) => {
            src = cs.apply(src)
            let (inc, _) = (session.lex_incremental)(source_id, src, damage)
            let fresh = lexer.lex(src, source_id~)
            guard lex_slices_equal(inc, fresh) else { return false }
          }
        }
      }
      true
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
test "property: StatefulLexer::chunked keeps prefix chunk non-resumable and resumes after chunk" {
  let source_id = @diagnostic.SourceId("chunked-test")
  check(
    (trace : WordEditTrace) => {
      let step_starts : Array[Int32] = []
      let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
        StatefulLexer::chunked(
          initial_mode=0,
          step=fn(cur, mode, emit) {
            step_starts.push(cur.base)
            if mode == 0 {
              let mut pos = 0
              let mut emitted = 0
              while emitted < 2 {
                let c = cur.at(pos)
                if c < 0 {
                  break
                }
                if c == ' ' {
                  emit.token(Space, len=1)
                  pos += 1
                } else {
                  let end = cur.skip_while(pos + 1, ch => ch != ' ')
                  emit.token(Ident, len=end - pos)
                  pos = end
                }
                emitted += 1
              }
              1
            } else {
              match wbtest_step_word(cur) {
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
      let src0 = trace.words.join(" ")
      let _ = (session.lex_full)(source_id, src0)

      // Edit 1: inside token 1 (the space after word 0) of the atomic prefix chunk -> walk back to 0.
      step_starts.clear()
      let cs1 = @text_change.ChangeSet::without_source(
        old_length=src0.length(),
        edits=[
          {
            start: trace.words[0].length(),
            end: trace.words[0].length() + 1,
            text: "  ",
          },
        ],
      )
      let src1 = cs1.apply(src0)
      let (inc1, _) = (session.lex_incremental)(
        source_id,
        src1,
        DamageRange::from_change_set(cs1).unwrap(),
      )
      let fresh1 = lexer.lex(src1, source_id~)
      guard !step_starts.is_empty() &&
        step_starts[0] == 0 &&
        lex_slices_equal(inc1, fresh1) else {
        return false
      }

      // Edit 2: on the last word after the prefix chunk -> resume with step_starts[0] > 0.
      step_starts.clear()
      let last_word = trace.words[trace.words.length() - 1]
      let replacement = if trace.steps[0].inserted.is_empty() {
        "zzzz"
      } else {
        trace.steps[0].inserted
      }
      let cs2 = @text_change.ChangeSet::without_source(
        old_length=src1.length(),
        edits=[
          {
            start: src1.length() - last_word.length(),
            end: src1.length(),
            text: replacement,
          },
        ],
      )
      let src2 = cs2.apply(src1)
      let (inc2, _) = (session.lex_incremental)(
        source_id,
        src2,
        DamageRange::from_change_set(cs2).unwrap(),
      )
      let fresh2 = lexer.lex(src2, source_id~)
      !step_starts.is_empty() &&
      step_starts[0] > 0 &&
      lex_slices_equal(inc2, fresh2)
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
test "depth_exceeded inside lookahead or try_parse prevents stale reuse at shallower depth" {
  let make_lang = (use_try_parse : Bool) => {
    fn go(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit],
    ) -> Unit {
      if ctx.at_eof() {
        return
      }
      let exceeded = if use_try_parse {
        ctx.try_parse(() => if ctx.depth_exceeded() { raise Backtrack }) is None
      } else {
        ctx.lookahead(() => ctx.depth_exceeded())
      }
      if exceeded {
        while !ctx.at_eof() {
          ctx.bump()
        }
        return
      }
      ignore(
        ctx.node(Wrapped, () => {
          ctx.bump()
          go(ctx)
        }),
      )
    }
    Language(
      lexer=Lexer::Stateless(wbtest_step_word),
      token_kind=lookahead_token_kind,
      parse=go,
      reuse_threshold=1,
      max_depth=3,
    )
  }
  for use_try_parse in [false, true] {
    let lang = make_lang(use_try_parse)
    let src = "aa bb cc dd ee ff gg"
    let parser = Parser(
      src,
      lang,
      source_id=@diagnostic.SourceId("depth-speculative"),
    )
    // Delete the leading word so previously depth-exceeded nodes move shallower.
    let inc = parser.apply_changes(
      @text_change.ChangeSet::replace(
        old_length=src.length(),
        start=0,
        end=3,
        text="",
      ),
    )
    let full = lang.parse_once(
      inc.source,
      source_id=@diagnostic.SourceId("depth-speculative"),
    )
    assert_eq(inc.syntax, full.syntax)
    assert_eq(inc.diagnostics, full.diagnostics)
  }
}

///|
test "with_state restores state on Backtrack and Recover" {
  let observed_after_backtrack = Ref(-1)
  let observed_after_recover = Ref(-1)
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    initial_state=10,
    parse=(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Int32, Unit],
    ) => {
      let _ : Unit? = ctx.try_parse(() => {
        ctx.with_state(20, () => raise Backtrack)
      })
      observed_after_backtrack.val = ctx.state()
      let _ = ctx.recover(Wrapped, sync_at=_ => true, () => {
        ctx.with_state(30, () => raise Recover)
      })
      observed_after_recover.val = ctx.state()
      while !ctx.at_eof() {
        ctx.bump()
      }
    },
  )
  ignore(lang.parse_once("aa bb"))
  assert_eq(observed_after_backtrack.val, 10)
  assert_eq(observed_after_recover.val, 10)
}

///|
test "node key? matches only its own node and does not leak to children" {
  let key = Ref(0)
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    initial_state=(),
    parse=(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Int32],
    ) => {
      ignore(
        ctx.node(Wrapped, key=key.val, () => {
          ignore(ctx.node(Item, () => ctx.bump()))
          ignore(ctx.node(Item, () => ctx.bump()))
        }),
      )
      ctx.bump()
    },
    reuse_threshold=1,
  )
  let parser = Parser("aa bb cc", lang, source_id=@diagnostic.SourceId("key"))
  let same = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=8, start=6, end=8, text="cx"),
  )
  assert_eq(same.reuse_count, 1)
  key.val = 1
  let diff = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=8, start=6, end=8, text="cy"),
  )
  assert_eq(diff.reuse_count, 2)
}

///|
test "recover forwards key? without leaking it to children" {
  let key = Ref(0)
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    initial_state=(),
    parse=(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Int32],
    ) => {
      ignore(
        ctx.recover(Wrapped, sync_at=_ => false, key=key.val, () => {
          ignore(ctx.node(Item, () => ctx.bump()))
          ignore(ctx.node(Item, () => ctx.bump()))
        }),
      )
      ctx.bump()
    },
    reuse_threshold=1,
  )
  let parser = Parser("aa bb cc", lang, source_id=@diagnostic.SourceId("rkey"))
  let same = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=8, start=6, end=8, text="cx"),
  )
  assert_eq(same.reuse_count, 1)
  key.val = 1
  let diff = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=8, start=6, end=8, text="cy"),
  )
  assert_eq(diff.reuse_count, 2)
}

///|
test "wrap preserves depth_check_reach across reuse" {
  fn parse_wrapped_chain(
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit],
  ) -> Unit {
    if ctx.at_eof() {
      return
    }
    if ctx.depth_exceeded() {
      ctx.error_at_current("too deep")
      ctx.bump()
      return
    }
    let lhs = ctx.node(Item, () => ctx.bump())
    if !ctx.at_eof() {
      ignore(ctx.wrap(lhs, Wrapped, () => parse_wrapped_chain(ctx)))
    }
  }
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=parse_wrapped_chain,
    reuse_threshold=1,
    max_depth=3,
  )
  let src0 = "a b c"
  let parser = Parser(src0, lang, source_id=@diagnostic.SourceId("wrap-depth"))
  let s1 = parser.apply_changes(
    @text_change.ChangeSet::replace(
      old_length=src0.length(),
      start=0,
      end=0,
      text="x y ",
    ),
  )
  let f1 = lang.parse_once(
    s1.source,
    source_id=@diagnostic.SourceId("wrap-depth"),
  )
  assert_eq(s1.syntax, f1.syntax)
  assert_eq(s1.diagnostics, f1.diagnostics)
  assert_true(s1.diagnostics.length() > 0)
}

///|
test "property: small max_depth incremental edits match full parse" {
  fn parse_nested(
    ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit],
  ) -> Unit {
    if ctx.at_eof() {
      return
    }
    if ctx.depth_exceeded() {
      ctx.error_at_current("too deep")
      while !ctx.at_eof() {
        ctx.bump()
      }
      return
    }
    ignore(
      ctx.node(Wrapped, () => {
        ctx.bump()
        parse_nested(ctx)
      }),
    )
  }
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=parse_nested,
    reuse_threshold=1,
    max_depth=4,
  )
  let id = @diagnostic.SourceId("small-max-depth-prop")
  check(
    (trace : WordEditTrace) => {
      let mut src = trace.words.join(" ")
      let parser = Parser(src, lang, source_id=id)
      for step in trace.steps {
        let cs = materialize_word_edit(src, step)
        let inc = parser.apply_changes(cs)
        src = inc.source
        let full = lang.parse_once(src, source_id=id)
        guard inc.syntax == full.syntax && inc.diagnostics == full.diagnostics else {
          return false
        }
      }
      true
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
test "StatefulLexer::chunked tracks cursor.max_read lookahead across chunk boundary" {
  let source_id = @diagnostic.SourceId("chunked-lookahead")
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
    StatefulLexer::chunked(
      initial_mode=0,
      step=fn(cur, mode, emit) {
        if mode == 0 {
          // Probe far ahead (offset 5) before emitting only a 2-unit chunk.
          let far = cur.at(5)
          let tok : LookaheadTestTok = if far == '!' { Err } else { Ident }
          emit.token(tok, len=1)
          if !cur.is_eof(1) {
            emit.token(Space, len=1)
          }
          1
        } else {
          let c = cur.at(0)
          if c < 0 {
            return 1
          }
          emit.token(Ident, len=1)
          1
        }
      },
      can_resume=fn(_) { true },
    ),
  )
  let session = lexer.open_session()
  let src0 = "a bcd!"
  let _ = (session.lex_full)(source_id, src0)
  // Edit offset 5 ('!' -> '?'): chunk 0 emitted [0, 2) but read offset 5,
  // so incremental lexing MUST rewind to chunk 0 and re-emit Word("plain").
  let cs = @text_change.ChangeSet::replace(
    old_length=src0.length(),
    start=5,
    end=6,
    text="?",
  )
  let src1 = cs.apply(src0)
  let (inc, _) = (session.lex_incremental)(
    source_id,
    src1,
    DamageRange::from_change_set(cs).unwrap(),
  )
  let fresh = lexer.lex(src1, source_id~)
  assert_true(lex_slices_equal(inc, fresh))
  assert_true(inc.tokens[0].token == Ident)
}

///|
test "try_parse rollback restores forward_parent after successful wrap and slot reuse" {
  let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      let _ : Unit? = ctx.try_parse(() => {
        ignore(ctx.wrap(lhs, Wrapped, () => ()))
        raise Backtrack
      })
      // Occupy the exact event slot that the rolled-back WrapStart used.
      ignore(ctx.node(Item, () => ctx.bump()))
    },
  )
  let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(ctx.node(Item, () => ctx.bump()))
      ignore(ctx.node(Item, () => ctx.bump()))
    },
  )
  let spec = lang_spec.parse_once("a b")
  let direct = lang_direct.parse_once("a b")
  assert_eq(spec.syntax, direct.syntax)
  assert_eq(spec.syntax.children_of(Item).count(), 2)
  assert_eq(spec.syntax.children_of(Wrapped).count(), 0)
}

///|
test "try_parse rollback allows retrying wrap on original marker" {
  let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      let _ : Unit? = ctx.try_parse(() => {
        ignore(ctx.wrap(lhs, Wrapped, () => ctx.bump()))
        raise Backtrack
      })
      ignore(ctx.wrap(lhs, Wrapped, () => ctx.bump()))
    },
  )
  let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      ignore(ctx.wrap(lhs, Wrapped, () => ctx.bump()))
    },
  )
  let spec = lang_spec.parse_once("a b")
  let direct = lang_direct.parse_once("a b")
  assert_eq(spec.syntax, direct.syntax)
  assert_eq(spec.syntax.children_of(Wrapped).count(), 1)
}

///|
test "nested try_parse: inner wrap succeeds then outer backtracks" {
  let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      let w0 = ctx.wrap(lhs, Wrapped, () => ctx.bump())
      let _ : Unit? = ctx.try_parse(() => {
        let inner = ctx.try_parse(() => {
          let w1 = ctx.wrap(w0, Wrapped, () => ctx.bump())
          ignore(ctx.wrap(w1, Wrapped, () => ()))
        })
        guard inner is Some(_) else { raise Backtrack }
        raise Backtrack
      })
      // Occupy rolled-back slots with a new node, then wrap w0 cleanly.
      ignore(ctx.wrap(w0, Wrapped, () => ctx.bump()))
    },
  )
  let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      let w0 = ctx.wrap(lhs, Wrapped, () => ctx.bump())
      ignore(ctx.wrap(w0, Wrapped, () => ctx.bump()))
    },
  )
  let spec = lang_spec.parse_once("a b c")
  let direct = lang_direct.parse_once("a b c")
  assert_eq(spec.syntax, direct.syntax)
}

///|
test "try_parse rollback restores forward_parent on Reuse event" {
  let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      let _ : Unit? = ctx.try_parse(() => {
        ignore(ctx.wrap(lhs, Wrapped, () => ctx.bump()))
        raise Backtrack
      })
      ignore(ctx.node(Item, () => ctx.bump()))
    },
    reuse_threshold=1,
  )
  let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(ctx.node(Item, () => ctx.bump()))
      ignore(ctx.node(Item, () => ctx.bump()))
    },
    reuse_threshold=1,
  )
  let id = @diagnostic.SourceId("reuse-wrap-backtrack")
  let parser = Parser("aa bb", lang_spec, source_id=id)
  let inc = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=5, start=3, end=5, text="cc"),
  )
  assert_true(inc.reuse_count >= 1)
  let direct = lang_direct.parse_once("aa cc", source_id=id)
  assert_eq(inc.syntax, direct.syntax)
  assert_eq(inc.syntax.children_of(Item).count(), 2)
  assert_eq(inc.syntax.children_of(Wrapped).count(), 0)
}

///|
test "empty wrap raising Recover cancels cleanly and restores forward_parent" {
  let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          let a = ctx.node(Item, () => ctx.bump())
          ignore(ctx.wrap(a, Wrapped, () => raise Recover))
        }),
      )
    },
  )
  let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          ignore(ctx.node(Item, () => ctx.bump()))
          raise Recover
        }),
      )
    },
  )
  let spec = lang_spec.parse_once("a b c")
  let direct = lang_direct.parse_once("a b c")
  assert_eq(spec.syntax, direct.syntax)
  assert_eq(spec.syntax.text(), "a b c")
  assert_eq(spec.syntax.children_of(Wrapped).count(), 0)
}

///|
test "panic wrap rejects CompletedMarker from outer open node" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let a = ctx.node(Item, () => ctx.bump())
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          ignore(
            ctx.wrap(a, Wrapped, () => {
              ctx.bump()
              raise Recover
            }),
          )
        }),
      )
    },
  )
  ignore(lang.parse_once("a b c"))
}

///|
test "Recover inside node preserves consumed tokens and partial node losslessly" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(ctx.node(Item, () => ctx.bump()))
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          ignore(
            ctx.node(Wrapped, () => {
              ctx.bump()
              raise Recover
            }),
          )
        }),
      )
    },
  )
  let snap = lang.parse_once("a b c")
  assert_eq(snap.syntax.text(), "a b c")
  let items = snap.syntax.children_of(Item).collect()
  assert_eq(items.length(), 2)
  assert_eq(items[0].text(), "a")
  assert_eq(items[1].text(), "b c")
  let partial = items[1].children_of(Wrapped).collect()
  assert_eq(partial.length(), 1)
  assert_eq(partial[0].text(), "b")
}

///|
test "Recover inside wrap preserves consumed tokens and partial Wrapped node losslessly" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          let a = ctx.node(Item, () => ctx.bump())
          ignore(
            ctx.wrap(a, Wrapped, () => {
              ctx.bump()
              raise Recover
            }),
          )
        }),
      )
    },
  )
  let snap = lang.parse_once("a b c")
  assert_eq(snap.syntax.text(), "a b c")
  let outer = snap.syntax.children_of(Item).collect()
  assert_eq(outer.length(), 1)
  assert_eq(outer[0].text(), "a b c")
  let wrapped = outer[0].children_of(Wrapped).collect()
  assert_eq(wrapped.length(), 1)
  assert_eq(wrapped[0].text(), "a b")
}

///|
test "Recover unwinding through nested node and wrap preserves all tokens" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(
        ctx.recover(Item, sync_at=_ => false, () => {
          ignore(
            ctx.node(Item, () => {
              let a = ctx.node(Item, () => ctx.bump())
              ignore(
                ctx.wrap(a, Wrapped, () => {
                  ignore(
                    ctx.node(Wrapped, () => {
                      ctx.bump()
                      raise Recover
                    }),
                  )
                }),
              )
            }),
          )
        }),
      )
    },
  )
  let snap = lang.parse_once("a b c")
  assert_eq(snap.syntax.text(), "a b c")
}

///|
test "Recover when sync_at matches already-consumed token does not rewind" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      ignore(
        ctx.recover(Item, sync_at=tok => tok == Ident, () => {
          let a = ctx.node(Item, () => ctx.bump())
          ignore(
            ctx.wrap(a, Wrapped, () => {
              ctx.bump()
              raise Recover
            }),
          )
        }),
      )
      if !ctx.at_eof() {
        ignore(ctx.node(Item, () => ctx.bump()))
      }
    },
  )
  let snap = lang.parse_once("a b c")
  assert_eq(snap.syntax.text(), "a b c")
  let items = snap.syntax.children_of(Item).collect()
  assert_eq(items.length(), 2)
  assert_eq(items[0].text(), "a b")
  assert_eq(items[1].text(), "c")
}

///|
test "incremental reuse after Recover with partial node and zero skipped tokens matches full parse" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    initial_state=(),
    parse=fn(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Int32],
    ) {
      ignore(ctx.node(Item, () => ctx.bump()))
      ignore(
        ctx.recover(Item, sync_at=tok => tok == Ident, key=1, () => {
          let b = ctx.node(Item, () => ctx.bump())
          ignore(
            ctx.wrap(b, Wrapped, () => {
              if !ctx.at_eof() {
                ctx.bump()
              }
              raise Recover
            }),
          )
        }),
      )
      while !ctx.at_eof() {
        ignore(ctx.node(Item, () => ctx.bump()))
      }
    },
    reuse_threshold=1,
  )
  let id = @diagnostic.SourceId("recover-lossless-reuse")
  let parser = Parser("aa bb cc dd", lang, source_id=id)
  let inc = parser.apply_changes(
    @text_change.ChangeSet::replace(old_length=11, start=9, end=11, text="ee"),
  )
  let full = lang.parse_once("aa bb cc ee", source_id=id)
  assert_eq(inc.syntax.text(), "aa bb cc ee")
  assert_eq(inc.syntax, full.syntax)
  assert_eq(inc.diagnostics, full.diagnostics)
  assert_true(inc.reuse_count >= 1)
}

///|
test "panic wrap rejects stale CompletedMarker after rollback and slot reuse (ABA)" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let escaped : Ref[CompletedMarker?] = Ref(None)
      let _ : Unit? = ctx.try_parse(() => {
        let m = ctx.node(Item, () => ctx.bump())
        escaped.val = Some(m)
        raise Backtrack
      })
      // Reuse the exact same event slot with a fresh node.
      ignore(ctx.node(Item, () => ctx.bump()))
      // Wrapping the escaped stale marker must abort rather than silently
      // attaching to the replacement node.
      ignore(ctx.wrap(escaped.val.unwrap(), Wrapped, () => ()))
    },
  )
  ignore(lang.parse_once("a"))
}

///|
test "panic wrap rejects already-wrapped CompletedMarker" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let lhs = ctx.node(Item, () => ctx.bump())
      ignore(ctx.wrap(lhs, Wrapped, () => ()))
      ignore(ctx.wrap(lhs, Wrapped, () => ()))
    },
  )
  ignore(lang.parse_once("a"))
}

///|
#derive(Debug)
priv enum SpecWrapStep {
  BacktrackWrap
  NestedInnerOkOuterBacktrack
  CommitWrap
  PlainNode
}

///|
impl Shrink for SpecWrapStep

///|
#derive(Debug)
priv struct SpecWrapCase {
  steps : Array[SpecWrapStep]
}

///|
impl Arbitrary for SpecWrapCase with fn arbitrary(size, rs) {
  let step_gen = elements([
    SpecWrapStep::BacktrackWrap,
    NestedInnerOkOuterBacktrack,
    CommitWrap,
    PlainNode,
  ])
  int_range(1, 8, inclusive=true)
  .flat_map(n => step_gen.array_with_size(n))
  .map(steps => { steps, })
  .run(size, rs)
}

///|
impl Shrink for SpecWrapCase with fn shrink(self) {
  Shrink::shrink(self.steps)
  .filter(steps => !steps.is_empty())
  .map(steps => { steps, })
}

///|
test "property: speculative wrap rollback matches non-speculative parse" {
  check((sc : SpecWrapCase) => {
    let token_count = 1 + sc.steps.length() * 2
    let src = make_spaced_letters(token_count)
    fn run_steps(
      ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Unit],
      speculative : Bool,
    ) -> Unit {
      let mut cur = ctx.node(Item, () => ctx.bump())
      for step in sc.steps {
        match step {
          BacktrackWrap =>
            if speculative {
              let _ : Unit? = ctx.try_parse(() => {
                ignore(ctx.wrap(cur, Wrapped, () => ctx.bump()))
                raise Backtrack
              })
            }
          NestedInnerOkOuterBacktrack =>
            if speculative {
              let _ : Unit? = ctx.try_parse(() => {
                let inner = ctx.try_parse(() => {
                  let w1 = ctx.wrap(cur, Wrapped, () => ctx.bump())
                  ignore(ctx.wrap(w1, Wrapped, () => ()))
                })
                guard inner is Some(_) else { raise Backtrack }
                raise Backtrack
              })
            }
          CommitWrap =>
            if speculative {
              if ctx.try_parse(() => ctx.wrap(cur, Wrapped, () => ctx.bump()))
                is Some(next) {
                cur = next
              }
            } else {
              cur = ctx.wrap(cur, Wrapped, () => ctx.bump())
            }
          PlainNode => cur = ctx.node(Item, () => ctx.bump())
        }
      }
      while !ctx.at_eof() {
        ctx.bump()
      }
    }
    let lang_spec : Language[LookaheadTestTok, LookaheadTestKind] = Language(
      lexer=Lexer::Stateless(wbtest_step_word),
      token_kind=lookahead_token_kind,
      parse=ctx => run_steps(ctx, true),
      reuse_threshold=1,
    )
    let lang_direct : Language[LookaheadTestTok, LookaheadTestKind] = Language(
      lexer=Lexer::Stateless(wbtest_step_word),
      token_kind=lookahead_token_kind,
      parse=ctx => run_steps(ctx, false),
      reuse_threshold=1,
    )
    let id = @diagnostic.SourceId("spec-wrap-prop")
    let spec = lang_spec.parse_once(src, source_id=id)
    let direct = lang_direct.parse_once(src, source_id=id)
    spec.syntax == direct.syntax &&
    spec.diagnostics == direct.diagnostics &&
    spec.syntax.text() == src
  })
}

///|
#derive(Debug)
priv enum RecoverStep {
  ConsumeThenRecover
  EmptyRecover
  NestedNodeRecover
  WrapConsumeRecover
  SpecBacktrackThenRecover
}

///|
impl Shrink for RecoverStep

///|
#derive(Debug)
priv struct RecoverLosslessCase {
  steps : Array[RecoverStep]
  sync_on_ident : Bool
}

///|
impl Arbitrary for RecoverLosslessCase with fn arbitrary(size, rs) {
  let step_gen = elements([
    RecoverStep::ConsumeThenRecover,
    EmptyRecover,
    NestedNodeRecover,
    WrapConsumeRecover,
    SpecBacktrackThenRecover,
  ])
  let steps_gen = int_range(1, 5, inclusive=true).flat_map(n => {
    step_gen.array_with_size(n)
  })
  steps_gen
  .zip_with(elements([false, true]), (steps, sync_on_ident) => {
    steps,
    sync_on_ident,
  })
  .run(size, rs)
}

///|
impl Shrink for RecoverLosslessCase with fn shrink(self) {
  Shrink::shrink(self.steps)
  .filter(steps => !steps.is_empty())
  .map(steps => { ..self, steps, })
}

///|
test "property: Recover unwinds through nested node/wrap stay lossless and match incremental parse" {
  check((sc : RecoverLosslessCase) => {
    let token_count = 2 + sc.steps.length() * 3
    let src0 = make_spaced_letters(token_count)
    let sync_at : (LookaheadTestTok) -> Bool = if sc.sync_on_ident {
      tok => tok == Ident
    } else {
      _ => false
    }
    let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language::stateful(
      lexer=Lexer::Stateless(wbtest_step_word),
      token_kind=lookahead_token_kind,
      initial_state=(),
      parse=fn(
        ctx : SyntaxContext[LookaheadTestTok, LookaheadTestKind, Unit, Int32],
      ) {
        for step in sc.steps {
          if ctx.at_eof() {
            break
          }
          ignore(
            ctx.recover(Item, sync_at~, key=1, () => {
              match step {
                ConsumeThenRecover =>
                  ignore(
                    ctx.node(Wrapped, () => {
                      ctx.bump()
                      raise Recover
                    }),
                  )
                EmptyRecover => ignore(ctx.node(Wrapped, () => raise Recover))
                NestedNodeRecover =>
                  ignore(
                    ctx.node(Item, () => {
                      ctx.bump()
                      ignore(
                        ctx.node(Wrapped, () => {
                          if !ctx.at_eof() {
                            ctx.bump()
                          }
                          raise Recover
                        }),
                      )
                    }),
                  )
                WrapConsumeRecover => {
                  let m = ctx.node(Item, () => ctx.bump())
                  ignore(
                    ctx.wrap(m, Wrapped, () => {
                      if !ctx.at_eof() {
                        ctx.bump()
                      }
                      raise Recover
                    }),
                  )
                }
                SpecBacktrackThenRecover => {
                  let m = ctx.node(Item, () => ctx.bump())
                  let _ : Unit? = ctx.try_parse(() => {
                    ignore(ctx.wrap(m, Wrapped, () => ctx.bump()))
                    raise Backtrack
                  })
                  ignore(
                    ctx.wrap(m, Wrapped, () => {
                      if !ctx.at_eof() {
                        ctx.bump()
                      }
                      raise Recover
                    }),
                  )
                }
              }
            }),
          )
        }
        while !ctx.at_eof() {
          ignore(ctx.node(Item, () => ctx.bump()))
        }
      },
      reuse_threshold=1,
    )
    let id = @diagnostic.SourceId("recover-lossless-prop")
    let parser = Parser(src0, lang, source_id=id)
    let s0 = parser.snapshot()
    guard s0.syntax.text() == src0 else { return false }
    let cs = @text_change.ChangeSet::replace(
      old_length=src0.length(),
      start=src0.length() - 1,
      end=src0.length(),
      text="z",
    )
    let inc = parser.apply_changes(cs)
    let full = lang.parse_once(inc.source, source_id=id)
    inc.syntax.text() == inc.source &&
    inc.syntax == full.syntax &&
    inc.diagnostics == full.diagnostics
  })
}

///|
test "panic wrap rejects CompletedMarker escaped from closed child node" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let inner : Ref[CompletedMarker?] = Ref(None)
      ignore(
        ctx.node(Item, () => inner.val = Some(ctx.node(Item, () => ctx.bump()))),
      )
      ignore(ctx.wrap(inner.val.unwrap(), Wrapped, () => ctx.bump()))
    },
  )
  ignore(lang.parse_once("a b"))
}

///|
test "panic wrap rejects earlier sibling marker after later sibling node completed" {
  let lang : Language[LookaheadTestTok, LookaheadTestKind] = Language(
    lexer=Lexer::Stateless(wbtest_step_word),
    token_kind=lookahead_token_kind,
    parse=fn(ctx) {
      let a = ctx.node(Item, () => ctx.bump())
      let b = ctx.node(Item, () => ctx.bump())
      ignore(ctx.wrap(a, Wrapped, () => ()))
      ignore(ctx.wrap(b, Wrapped, () => ctx.bump()))
    },
  )
  ignore(lang.parse_once("a b c"))
}
