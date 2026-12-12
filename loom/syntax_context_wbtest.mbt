///|
#derive(Eq, Show)
priv enum LookaheadTestTok {
  Ident
  Space
  Err
  Eof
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
  SyntaxContext::new(
    @diagnostic.SourceId("lookahead-test"),
    source,
    lex,
    64,
    @seam.CstMetadataPolicy::new(
      [@seam.RawKind(1)],
      error_kind=Some(@seam.RawKind(14)),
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
