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
test "SyntaxContext::lookahead suppresses events and diagnostics while tracking lookahead_end" {
  let ctx = make_lookahead_test_ctx("a b c")
  let outer = ctx.node(Root, () => {
    let first = ctx.node(Item, () => ctx.bump(IdentTok))
    let events_before = ctx.events.length()
    let diags_before = ctx.diagnostics.length()
    let pos_before = ctx.pos
    let seen = ctx.lookahead(() => {
      let inner = ctx.node(Item, () => {
        ctx.bump(IdentTok)
        ctx.insert_empty(IdentTok)
        ctx.error_at_current("suppressed")
      })
      let _ = ctx.wrap(inner, Wrapped, () => ctx.bump(IdentTok))
      // Even during lookahead, no events or diagnostics are allocated.
      assert_eq(ctx.events.length(), events_before)
      assert_eq(ctx.diagnostics.length(), diags_before)
      ctx.pos
    })
    assert_eq(seen, 5)
    assert_eq(ctx.pos, pos_before)
    assert_eq(ctx.lookahead_depth, 0)
    assert_eq(ctx.events.length(), events_before)
    assert_eq(ctx.diagnostics.length(), diags_before)
    // Wrapping the outer marker after lookahead still works untouched.
    let _ = ctx.wrap(first, Wrapped, () => ctx.bump(IdentTok))
    ctx.bump(IdentTok)
  })
  assert_eq(outer.lookahead_end, 5)
  assert_eq(ctx.diagnostics.length(), 0)
}

///|
test "SyntaxContext::lookahead restores depth and position on error" {
  let ctx = make_lookahead_test_ctx("a b")
  let caught : Unit? = ctx.try_parse(() => {
    ctx.lookahead(() => {
      ctx.bump(IdentTok)
      ctx.lookahead(() => {
        ctx.bump(IdentTok)
        raise Backtrack
      })
    })
  })
  assert_true(caught is None)
  assert_eq(ctx.pos, 0)
  assert_eq(ctx.lookahead_depth, 0)
  assert_eq(ctx.events.length(), 0)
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
test "Parser::apply_changes preserves physical_equal on reused CST subtrees" {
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
  let src0 = "aa bb cc dd"
  let parser = Parser(
    src0,
    language,
    source_id=@diagnostic.SourceId("reuse-id"),
  )
  let before = parser.snapshot()
  let before_children = before.syntax.cst_node().elements()

  // Edit only "bb" -> "bbb" (grow)
  let cs1 = @text_change.ChangeSet(source_length=src0.length(), changes=[
    @text_change.ReplaceRange(start=3, delete_len=2, inserted="bbb"),
  ])
  let after1 = parser.apply_changes(cs1)
  assert_true(after1.reuse_count > 0)
  let after1_children = after1.syntax.cst_node().elements()
  match (before_children[0], after1_children[0]) {
    (@seam.CstElement::Node(a), @seam.CstElement::Node(b)) =>
      assert_true(physical_equal(a, b))
    _ => abort("expected leading Item node")
  }
  match
    (
      before_children[before_children.length() - 1],
      after1_children[after1_children.length() - 1],
    ) {
    (@seam.CstElement::Node(a), @seam.CstElement::Node(b)) =>
      assert_true(physical_equal(a, b))
    _ => abort("expected trailing Item node")
  }

  // Edit "bbb" -> "b" (shrink)
  let cs2 = @text_change.ChangeSet(source_length=after1.source.length(), changes=[
    @text_change.ReplaceRange(start=3, delete_len=3, inserted="b"),
  ])
  let after2 = parser.apply_changes(cs2)
  assert_eq(after2.source, "aa b cc dd")
  assert_true(after2.reuse_count > 0)

  // Edit "b" -> "z" (same token count, zero delta)
  let cs3 = @text_change.ChangeSet(source_length=after2.source.length(), changes=[
    @text_change.ReplaceRange(start=3, delete_len=1, inserted="z"),
  ])
  let after3 = parser.apply_changes(cs3)
  assert_eq(after3.source, "aa z cc dd")
  assert_true(after3.reuse_count > 0)

  // Edit "z" -> "x y" (token count grows) and back "x y" -> "q" (token count shrinks)
  let cs4 = @text_change.ChangeSet(source_length=after3.source.length(), changes=[
    @text_change.ReplaceRange(start=3, delete_len=1, inserted="x y"),
  ])
  let after4 = parser.apply_changes(cs4)
  assert_eq(after4.source, "aa x y cc dd")
  assert_eq(after4.syntax.text(), "aa x y cc dd")

  let cs5 = @text_change.ChangeSet(source_length=after4.source.length(), changes=[
    @text_change.ReplaceRange(start=3, delete_len=3, inserted="q"),
  ])
  let after5 = parser.apply_changes(cs5)
  assert_eq(after5.source, "aa q cc dd")
  assert_eq(after5.syntax.text(), "aa q cc dd")
}

///|
test "StatefulLexer in-place splice matches full lex across grow, shrink, and same-len edits" {
  let lexer : Lexer[LookaheadTestTok] = Lexer::Stateful(
    StatefulLexer(initial_mode=0, step=fn(view, mode) {
      (wbtest_step_word(view), mode)
    }),
  )
  let source_id = @diagnostic.SourceId("splice-test")
  let session = lexer.open_session()
  let mut src = "one two three four"
  let _ = (session.lex_full)(source_id, src)
  let edits = [
    @text_change.ReplaceRange(start=4, delete_len=3, inserted="two_longer"),
    @text_change.ReplaceRange(start=4, delete_len=10, inserted="a b c"),
    @text_change.ReplaceRange(start=4, delete_len=5, inserted="z"),
    @text_change.ReplaceRange(start=4, delete_len=1, inserted="w"),
  ]
  for edit in edits {
    let cs = @text_change.ChangeSet(source_length=src.length(), changes=[edit])
    let damage = DamageRange::from_change_set(cs).unwrap()
    src = cs.apply(src).unwrap()
    let (inc, _) = (session.lex_incremental)(source_id, src, damage)
    let fresh = lexer.lex(src, source_id~)
    assert_eq(inc.tokens.length(), fresh.tokens().length())
    assert_eq(inc.starts.length(), fresh.starts().length())
    for i in 0..<inc.tokens.length() {
      assert_true(inc.tokens[i] == fresh.tokens()[i])
      assert_eq(inc.starts[i], fresh.starts()[i])
    }
  }
}

///|
test "StatefulLexer::chunked keeps interior tokens non-resumable and resumes after chunk" {
  // Mode 0 = prefix chunk (emits first two tokens atomically, then switches to mode 1).
  // Mode 1 = single-token resumable mode (returns to mode 0 on newline).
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
          // Emit up to two space/word tokens as one atomic prefix chunk.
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
  let source_id = @diagnostic.SourceId("chunked-test")
  let session = lexer.open_session()
  let src = "aa bb cc dd ee"
  let _ = (session.lex_full)(source_id, src)

  // Edit inside token 1 (" ") of the atomic prefix chunk [0..2, 2..3]:
  // must walk back to chunk start (offset 0).
  step_starts.clear()
  let cs1 = @text_change.ChangeSet(source_length=src.length(), changes=[
    @text_change.ReplaceRange(start=2, delete_len=1, inserted="  "),
  ])
  let src1 = cs1.apply(src).unwrap()
  let (inc1, _) = (session.lex_incremental)(
    source_id,
    src1,
    DamageRange::from_change_set(cs1).unwrap(),
  )
  let fresh1 = lexer.lex(src1, source_id~)
  assert_eq(step_starts[0], 0)
  assert_eq(inc1.tokens.length(), fresh1.tokens().length())

  // Edit after the prefix chunk ("dd" -> "dddd"):
  // must resume mid-line without re-lexing from offset 0.
  step_starts.clear()
  let dd_offset = src1.find("dd").unwrap()
  let cs2 = @text_change.ChangeSet(source_length=src1.length(), changes=[
    @text_change.ReplaceRange(start=dd_offset, delete_len=2, inserted="dddd"),
  ])
  let src2 = cs2.apply(src1).unwrap()
  let (inc2, _) = (session.lex_incremental)(
    source_id,
    src2,
    DamageRange::from_change_set(cs2).unwrap(),
  )
  let fresh2 = lexer.lex(src2, source_id~)
  assert_true(step_starts[0] > 0)
  assert_eq(inc2.tokens.length(), fresh2.tokens().length())
  for i in 0..<inc2.tokens.length() {
    assert_true(inc2.tokens[i] == fresh2.tokens()[i])
    assert_eq(inc2.starts[i], fresh2.starts()[i])
  }
}
