///|
#derive(Eq, @debug.Debug)
enum NodeAsTok {
  Word
  Bang
  Semi
  Space
  Eof
  Err
}

///|
impl Show for NodeAsTok with fn output(self, logger) {
  logger.write_string(
    match self {
      Word => "Word"
      Bang => "Bang"
      Semi => "Semi"
      Space => "Space"
      Eof => "Eof"
      Err => "Err"
    },
  )
}

///|
impl @loom.TokenKinds for NodeAsTok with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for NodeAsTok with fn error() {
  Err
}

///|
#derive(Eq, @debug.Debug)
enum NodeAsKind {
  Root
  ErrorNode
  WordTok
  BangTok
  SemiTok
  SpaceTok
  PlainNode
  PromotedNode
  WrappedNode
}

///|
impl @seam.ToRawKind for NodeAsKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    ErrorNode => @seam.RawKind(1)
    WordTok => @seam.RawKind(2)
    BangTok => @seam.RawKind(3)
    SemiTok => @seam.RawKind(4)
    SpaceTok => @seam.RawKind(5)
    PlainNode => @seam.RawKind(6)
    PromotedNode => @seam.RawKind(7)
    WrappedNode => @seam.RawKind(8)
  }
}

///|
impl @loom.SyntaxKinds for NodeAsKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for NodeAsKind with fn error() {
  ErrorNode
}

///|
impl @loom.SyntaxKinds for NodeAsKind with fn trivia_kinds() {
  [SpaceTok]
}

///|
fn node_as_token_kind(tok : NodeAsTok) -> NodeAsKind {
  match tok {
    Word => WordTok
    Bang => BangTok
    Semi => SemiTok
    Space => SpaceTok
    Eof | Err => ErrorNode
  }
}

///|
fn node_as_lex_step(cur : @loom.LexCursor) -> @loom.LexStep[NodeAsTok] {
  let c = cur.at(0).to_uint16()
  if c >= 'a' && c <= 'z' {
    let len = cur.skip_while(1, ch => ch >= 'a' && ch <= 'z')
    return Token(Word, len~)
  }
  if c == '!' {
    return Token(Bang, len=1)
  }
  if c == ';' {
    return Token(Semi, len=1)
  }
  if c == ' ' {
    let len = cur.skip_while(1, ch => ch == ' ')
    return Token(Space, len~)
  }
  UnexpectedChar(message="unexpected char")
}

///|
let node_as_lexer : @loom.Lexer[NodeAsTok] = @loom.Lexer::stateless(
  node_as_lex_step,
)

///|
let node_as_candidates : FixedArray[NodeAsKind] = [PlainNode, PromotedNode]

///|
test "SyntaxContext::node_as reuses promoted second-candidate node without running body" {
  let body_calls : Ref[Int32] = { val: 0, }
  let lang : @loom.Language[NodeAsTok, NodeAsKind] = @loom.Language(
    lexer=node_as_lexer,
    token_kind=node_as_token_kind,
    reuse_threshold=0,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let _ = ctx.node_as(node_as_candidates[:], () => {
          body_calls.val += 1
          ctx.bump()
          if ctx.eat(Bang) {
            ignore(ctx.eat(Semi))
            PromotedNode
          } else {
            ignore(ctx.eat(Semi))
            PlainNode
          }
        })
      }
    },
  )
  let initial = "alpha; beta!; gamma!;"
  let parser = @loom.Parser(initial, lang)
  let snap1 = parser.snapshot()
  assert_eq(body_calls.val, 3)
  let kinds1 = snap1.syntax.children().map(fn(child) { child.kind() }).collect()
  assert_eq(kinds1, [
    @seam.ToRawKind::to_raw(PlainNode),
    @seam.ToRawKind::to_raw(PromotedNode),
    @seam.ToRawKind::to_raw(PromotedNode),
  ])

  // Edit only the first item ("alpha" -> "omega"); both PromotedNode items must
  // be reused via the second candidate without running `body`.
  body_calls.val = 0
  let edit = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=0,
    end=5,
    text="omega",
  )
  let snap2 = try! parser.apply_changes(edit)
  assert_eq(body_calls.val, 1)
  assert_eq(snap2.reuse_count, 2)
  let kinds2 = snap2.syntax.children().map(fn(child) { child.kind() }).collect()
  assert_eq(kinds2, [
    @seam.ToRawKind::to_raw(PlainNode),
    @seam.ToRawKind::to_raw(PromotedNode),
    @seam.ToRawKind::to_raw(PromotedNode),
  ])
}

///|
test "SyntaxContext::node_as restores events and state on Backtrack" {
  let rolled_back_ok : Ref[Bool] = { val: false, }
  let state_restored_ok : Ref[Bool] = { val: false, }
  let lang : @loom.Language[NodeAsTok, NodeAsKind] = @loom.Language::stateful(
    lexer=node_as_lexer,
    token_kind=node_as_token_kind,
    initial_state=(0 : Int32),
    parse=fn(ctx : @loom.SyntaxContext[NodeAsTok, NodeAsKind, Int32, Unit]) {
      let state_before = ctx.state()
      let rolled_back = ctx.try_parse(fn() raise @loom.Backtrack {
        ctx.with_state(42, fn() raise @loom.Backtrack {
          let _ = ctx.node_as(node_as_candidates[:], fn() raise @loom.Backtrack {
            ctx.bump()
            raise @loom.Backtrack
          })
        })
      })
      rolled_back_ok.val = rolled_back is None
      state_restored_ok.val = ctx.state() == state_before
      let _ = ctx.node_as(node_as_candidates[:], () => {
        ctx.bump()
        if ctx.eat(Bang) {
          PromotedNode
        } else {
          PlainNode
        }
      })
    },
  )
  let snap = lang.parse_once("hello!")
  assert_true(rolled_back_ok.val)
  assert_true(state_restored_ok.val)
  let children = snap.syntax.children().collect()
  assert_eq(children.length(), 1)
  assert_eq(children[0].kind(), @seam.ToRawKind::to_raw(PromotedNode))
  assert_eq(children[0].text(), "hello!")
}

///|
test "SyntaxContext::node_as works inside lookahead and supports wrap after promotion" {
  let saw_promoted_in_lookahead : Ref[Bool] = { val: false, }
  let lang : @loom.Language[NodeAsTok, NodeAsKind] = @loom.Language(
    lexer=node_as_lexer,
    token_kind=node_as_token_kind,
    parse=fn(ctx) {
      saw_promoted_in_lookahead.val = ctx.lookahead(() => {
        let mut promoted = false
        let _ = ctx.node_as(node_as_candidates[:], () => {
          ctx.bump()
          if ctx.eat(Bang) {
            promoted = true
            PromotedNode
          } else {
            PlainNode
          }
        })
        promoted
      })
      let cm = ctx.node_as(node_as_candidates[:], () => {
        ctx.bump()
        if ctx.eat(Bang) {
          PromotedNode
        } else {
          PlainNode
        }
      })
      if ctx.at(Semi) {
        let _ = ctx.wrap(cm, WrappedNode, () => ctx.bump())
      }
    },
  )
  let snap = lang.parse_once("hi!;")
  assert_true(saw_promoted_in_lookahead.val)
  let top = snap.syntax.children().collect()
  assert_eq(top.length(), 1)
  assert_eq(top[0].kind(), @seam.ToRawKind::to_raw(WrappedNode))
  let inner = top[0].children().collect()
  assert_eq(inner.length(), 1)
  assert_eq(inner[0].kind(), @seam.ToRawKind::to_raw(PromotedNode))
  assert_eq(inner[0].text(), "hi!")
  assert_eq(top[0].text(), "hi!;")
}
