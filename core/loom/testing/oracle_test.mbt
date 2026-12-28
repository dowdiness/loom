///|
#derive(Eq)
enum MiniToken {
  Let
  Ident
  IntLit
  Eq
  Plus
  Semi
  LParen
  RParen
  LBrace
  RBrace
  Arrow
  Ws
  Err
  Eof
}

///|
impl Show for MiniToken with fn output(self, logger) {
  let s = match self {
    Let => "'let'"
    Ident => "identifier"
    IntLit => "integer"
    Eq => "'='"
    Plus => "'+'"
    Semi => "';'"
    LParen => "'('"
    RParen => "')'"
    LBrace => "'{'"
    RBrace => "'}'"
    Arrow => "'=>'"
    Ws => "whitespace"
    Err => "error"
    Eof => "EOF"
  }
  logger.write_string(s)
}

///|
impl @loom.TokenKinds for MiniToken with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for MiniToken with fn error() {
  Err
}

///|
enum MiniKind {
  Root
  LetStmt
  BlockStmt
  BinaryExpr
  LambdaParams
  IdentTok
  IntTok
  KeywordTok
  PunctTok
  WsTok
  ErrKind
}

///|
impl @seam.ToRawKind for MiniKind with fn to_raw(self) {
  let n = match self {
    Root => 100
    LetStmt => 101
    BlockStmt => 108
    BinaryExpr => 102
    LambdaParams => 103
    IdentTok => 104
    IntTok => 105
    KeywordTok => 106
    PunctTok => 107
    WsTok => 109
    ErrKind => 11
  }
  @seam.RawKind(n)
}

///|
impl @loom.SyntaxKinds for MiniKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for MiniKind with fn error() {
  ErrKind
}

///|
impl @loom.SyntaxKinds for MiniKind with fn trivia_kinds() {
  [WsTok]
}

///|
fn mini_token_kind(tok : MiniToken) -> MiniKind {
  match tok {
    Let => KeywordTok
    Ident => IdentTok
    IntLit => IntTok
    Eq | Plus | Semi | LParen | RParen | LBrace | RBrace | Arrow => PunctTok
    Ws => WsTok
    Err | Eof => ErrKind
  }
}

///|
fn is_space(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_digit(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_alpha(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn step_mini(cur : @loom.LexCursor) -> @loom.LexStep[MiniToken] {
  let raw = cur.at(0)
  if raw < 0 {
    return Done
  }
  let c = raw.to_uint16()
  if is_space(c) {
    return Token(Ws, len=cur.skip_while(1, is_space))
  }
  if is_digit(c) {
    return Token(IntLit, len=cur.skip_while(1, is_digit))
  }
  if is_alpha(c) {
    let i = cur.skip_while(1, ch => is_alpha(ch) || is_digit(ch))
    if cur.range_equals(0, i, "let") {
      return Token(Let, len=i)
    }
    return Token(Ident, len=i)
  }
  if c == '=' {
    if cur.at(1) == '>' {
      return Token(Arrow, len=2)
    }
    return Token(Eq, len=1)
  }
  if c == '+' {
    return Token(Plus, len=1)
  }
  if c == ';' {
    return Token(Semi, len=1)
  }
  if c == '(' {
    return Token(LParen, len=1)
  }
  if c == ')' {
    return Token(RParen, len=1)
  }
  if c == '{' {
    return Token(LBrace, len=1)
  }
  if c == '}' {
    return Token(RBrace, len=1)
  }
  Invalid(offset=0, len=1, message="unexpected character")
}

///|
fn parse_atom(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> @loom.CompletedMarker {
  if ctx.at(IntLit) {
    ctx.node(IntTok, () => ctx.bump())
  } else if ctx.at(Ident) {
    ctx.node(IdentTok, () => ctx.bump())
  } else {
    ctx.node(ErrKind, () => {
      ctx.error_expected("expression")
      if !ctx.at_eof() && !ctx.at(Semi) && !ctx.at(RBrace) {
        ctx.bump_as_error()
      }
    })
  }
}

///|
fn parse_expr(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, BinaryExpr, () => {
      ctx.bump()
      let _ = parse_atom(ctx)
    })
  }
  lhs
}

///|
fn parse_lambda_params(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    ctx.node(LambdaParams, () => {
      guard ctx.eat(LParen) else { raise @loom.Backtrack }
      guard ctx.eat(Ident) else { raise @loom.Backtrack }
      guard ctx.eat(RParen) else { raise @loom.Backtrack }
      guard ctx.at(Arrow) else { raise @loom.Backtrack }
    })
  })
}

///|
fn parse_block(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> Unit {
  let _ = ctx.node(BlockStmt, () => {
    ctx.expect(LBrace)
    while !ctx.at_eof() && !ctx.at(RBrace) {
      parse_stmt(ctx)
    }
    ctx.expect(RBrace)
  })
}

///|
fn parse_stmt(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> Unit {
  if ctx.at(Let) {
    let _ = ctx.recover(LetStmt, sync_at=t => t == Semi, () => {
      ctx.bump()
      if !ctx.eat(Ident) {
        ctx.error_expected(Show::to_string(Ident))
        raise @loom.Recover
      }
      if !ctx.eat(Eq) {
        ctx.error_expected(Show::to_string(Eq))
        raise @loom.Recover
      }
      let _ = parse_expr(ctx)
      let _ = ctx.eat(Semi)
    })
  } else if ctx.at(LBrace) {
    parse_block(ctx)
  } else if ctx.at(LParen) {
    match parse_lambda_params(ctx) {
      Some(_) => {
        ctx.bump()
        let _ = parse_expr(ctx)
        let _ = ctx.eat(Semi)
      }
      None => {
        ctx.error_at_current("unexpected '('")
        let _ = ctx.skip_until(t => t == Semi)
        let _ = ctx.eat(Semi)
      }
    }
  } else {
    let _ = parse_expr(ctx)
    let _ = ctx.eat(Semi)
  }
}

///|
fn parse_root(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind, Unit, Unit],
) -> Unit {
  while !ctx.at_eof() {
    if ctx.at(RBrace) {
      ctx.error_at_current("unexpected '}'")
      ctx.bump_as_error()
    } else {
      parse_stmt(ctx)
    }
  }
}

///|
let mini_language : @loom.Language[MiniToken, MiniKind] = @loom.Language(
  lexer=Stateless(step_mini),
  token_kind=mini_token_kind,
  parse=parse_root,
  reuse_threshold=4,
)

///|
test "Parser::apply_changes rolls back on SourceMismatch" {
  let id = @diagnostic.SourceId("test.mini")
  let src0 = "let x = 1 + 2; (a) => a + 1;"
  let parser = @loom.Parser(src0, mini_language, source_id=id)
  let snap0 = parser.snapshot()
  assert_true(snap0.diagnostics.is_empty())
  assert_eq(snap0.revision, 0)

  let mut caught = false
  let wrong_len = @text_change.ChangeSet::without_source(old_length=1, edits=[
    { start: 0, end: 1, text: "x", },
  ])
  try {
    let _ = parser.apply_changes(wrong_len)
  } catch {
    @loom.SourceMismatch => caught = true
  }
  assert_true(caught)
  assert_eq(parser.snapshot(), snap0)
}

///|
test "max_errors caps diagnostics without raising" {
  let id = @diagnostic.SourceId("caps.mini")
  let capped_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    token_kind=mini_token_kind,
    parse=parse_root,
    max_errors=2,
  )
  let snap = capped_lang.parse_once(
    "let = ; let = ; let = ; let = ;",
    source_id=id,
  )
  assert_eq(snap.diagnostics.length(), 3)
}

///|
test "assert_changes_match_full_parse works with default source_id" {
  let src = "let alpha = 1000000000000000; let beta = 2;"
  let changes = @text_change.ChangeSet::without_source(
    old_length=src.length(),
    edits=[{ start: 41, end: 42, text: "3", }],
  )
  let _ = @testing.assert_changes_match_full_parse(src, changes, mini_language)
}

///|
test "regression: incremental reuse preserves diagnostic emitted between node and wrap" {
  let id = @diagnostic.SourceId("between-node-wrap.mini")
  let lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    token_kind=mini_token_kind,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let mut lhs = ctx.node(BinaryExpr, () => ctx.bump())
        while ctx.at(Plus) || ctx.at(Ident) {
          ctx.expect(Plus)
          lhs = ctx.wrap(lhs, BinaryExpr, () => ctx.expect(Ident))
        }
        ignore(ctx.eat(Semi))
      }
    },
    reuse_threshold=4,
  )
  let src0 = "alpha beta; gamma;"
  let parser = @loom.Parser(src0, lang, source_id=id)
  assert_eq(parser.snapshot().diagnostics.length(), 1)
  let start = src0.find("gamma").unwrap()
  let cs = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    { start, end: start + 5, text: "delta", },
  ])
  let snap1 = parser.apply_changes(cs)
  let full1 = lang.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_eq(snap1.diagnostics, full1.diagnostics)
  assert_eq(snap1.diagnostics.length(), 1)
}

///|
test "regression: incremental reuse preserves diagnostic emitted inside wrap body" {
  let id = @diagnostic.SourceId("inside-wrap.mini")
  let lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    token_kind=mini_token_kind,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let mut lhs = ctx.node(BinaryExpr, () => ctx.bump())
        while ctx.at(Plus) {
          lhs = ctx.wrap(lhs, BinaryExpr, () => {
            ctx.bump()
            ctx.expect(Ident)
          })
        }
        ignore(ctx.eat(Semi))
      }
    },
    reuse_threshold=4,
  )
  let src0 = "alpha + ; gamma;"
  let parser = @loom.Parser(src0, lang, source_id=id)
  assert_eq(parser.snapshot().diagnostics.length(), 1)
  let start = src0.find("gamma").unwrap()
  let cs = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    { start, end: start + 5, text: "delta", },
  ])
  let snap1 = parser.apply_changes(cs)
  let full1 = lang.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_eq(snap1.diagnostics, full1.diagnostics)
  assert_eq(snap1.diagnostics.length(), 1)
}

///|
test "regression: unclosed block preserves missing-brace diagnostic while reusing clean inner stmt" {
  let id = @diagnostic.SourceId("unclosed-block-diag.mini")
  let src0 = "{ let first = 111; } { let second = 222;"
  let parser = @loom.Parser(src0, mini_language, source_id=id)
  assert_eq(parser.snapshot().diagnostics.length(), 1)
  let start = src0.find("111").unwrap()
  let cs = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    { start, end: start + 3, text: "999", },
  ])
  let snap1 = parser.apply_changes(cs)
  let full1 = mini_language.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_eq(snap1.diagnostics, full1.diagnostics)
  assert_eq(snap1.diagnostics.length(), 1)
  assert_true(snap1.reuse_count >= 1)
}

///|
test "regression: diagnostic suppressed by max_errors revives when earlier error is fixed" {
  let id = @diagnostic.SourceId("max-errors-revive.mini")
  let capped_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    token_kind=mini_token_kind,
    parse=parse_root,
    reuse_threshold=4,
    max_errors=1,
  )
  let src0 = "let = 1; { let tail = 222;"
  let parser = @loom.Parser(src0, capped_lang, source_id=id)
  // Fix the earlier malformed let; the trailing unclosed block must not be reused
  // and must now surface its missing '}' diagnostic.
  let cs = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    { start: 4, end: 4, text: "head ", },
  ])
  let snap1 = parser.apply_changes(cs)
  let full1 = capped_lang.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_eq(snap1.diagnostics, full1.diagnostics)
  assert_eq(snap1.diagnostics.length(), 1)
}

///|
test "lookahead oracle keeps a prefix that ends inside a surrogate pair" {
  // The step reads only the leading surrogate, so no suffix can change it.
  let max_read = @testing.assert_stateless_lookahead_sound(
    cur => {
      if cur.at(0) < 0 {
        @loom.LexStep::Done
      } else if cur.at(0) >= 0xD800 {
        Invalid(offset=0, len=1, message="bad char")
      } else {
        Token(Ident, len=1)
      }
    },
    "😀",
  )
  assert_eq(max_read, 1)
}

///|
test "snapshot check rejects a lexer that splits a surrogate pair" {
  // One lexer reports the halves as errors, the other as ordinary tokens, so
  // the second has no diagnostic range to find.
  let split_steps : Array[(@loom.LexCursor) -> @loom.LexStep[MiniToken]] = [
    _ => Invalid(offset=0, len=1, message="bad char"),
    _ => Token(Ident, len=1),
  ]
  for step in split_steps {
    let language : @loom.Language[MiniToken, MiniKind] = @loom.Language(
      lexer=Stateless(cur => if cur.at(0) < 0 { Done } else { step(cur) }),
      token_kind=mini_token_kind,
      parse=ctx => {
        while !ctx.at_eof() {
          ctx.bump()
        }
      },
    )
    @testing.assert_snapshot_covers_source(language.parse_once("ab"))
    let message = try {
      @testing.assert_snapshot_covers_source(language.parse_once("a😀b"))
      "accepted"
    } catch {
      Failure(message) => message
      _ => "other error"
    }
    assert_true(message.contains("token boundary 2 splits a surrogate pair"))
  }
}

///|
test "snapshot check covers only diagnostic labels of its own source" {
  let own = @diagnostic.SourceId("main")
  let check = (source_id : @diagnostic.SourceId) => {
    let language : @loom.Language[MiniToken, MiniKind] = @loom.Language(
      lexer=Stateless(cur => {
        if cur.at(0) < 0 {
          Done
        } else {
          Token(Ident, len=cur.next_cu_len(0))
        }
      }),
      token_kind=mini_token_kind,
      parse=ctx => {
        let range = @diagnostic.TextRange::from_offsets(0, 1) catch {
          _ => abort("unreachable: valid range")
        }
        ctx.report(
          @diagnostic.Diagnostic(
            origin=DiagnosticOrigin("parser"),
            severity=Error,
            message="half a character",
            labels=[
              @diagnostic.DiagnosticLabel(Primary, SourceSpan(source_id, range)),
            ],
          ),
        )
        while !ctx.at_eof() {
          ctx.bump()
        }
      },
    )
    try {
      @testing.assert_snapshot_covers_source(
        language.parse_once("😀", source_id=own),
      )
      true
    } catch {
      _ => false
    }
  }
  assert_true(check(SourceId("other")))
  assert_false(check(own))
}
