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
impl @seam.ToRawKind for MiniToken with fn to_raw(self) {
  let n = match self {
    Let => 1
    Ident => 2
    IntLit => 3
    Eq => 4
    Plus => 5
    Semi => 6
    LParen => 7
    RParen => 8
    LBrace => 13
    RBrace => 14
    Arrow => 9
    Ws => 10
    Err => 11
    Eof => 12
  }
  @seam.RawKind(n)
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
impl @loom.TokenKinds for MiniToken with fn trivia() {
  [Ws]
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
fn step_mini(src : StringView) -> @loom.LexStep[MiniToken] {
  if src.length() == 0 {
    return Done
  }
  let c = src[0]
  if is_space(c) {
    let mut i = 1
    while i < src.length() && is_space(src[i]) {
      i += 1
    }
    return Token(Ws, len=i)
  }
  if is_digit(c) {
    let mut i = 1
    while i < src.length() && is_digit(src[i]) {
      i += 1
    }
    return Token(IntLit, len=i)
  }
  if is_alpha(c) {
    let mut i = 1
    while i < src.length() && (is_alpha(src[i]) || is_digit(src[i])) {
      i += 1
    }
    if src[:i] == "let" {
      return Token(Let, len=i)
    }
    return Token(Ident, len=i)
  }
  if c == '=' {
    if src.length() >= 2 && src[1] == '>' {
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
  ctx : @loom.SyntaxContext[MiniToken, MiniKind],
) -> @loom.CompletedMarker {
  if ctx.at(IntLit) {
    ctx.node(IntTok, () => ctx.bump(IntTok))
  } else if ctx.at(Ident) {
    ctx.node(IdentTok, () => ctx.bump(IdentTok))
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
  ctx : @loom.SyntaxContext[MiniToken, MiniKind],
) -> @loom.CompletedMarker {
  let mut lhs = parse_atom(ctx)
  while ctx.at(Plus) {
    lhs = ctx.wrap(lhs, BinaryExpr, () => {
      ctx.bump(PunctTok)
      let _ = parse_atom(ctx)
    })
  }
  lhs
}

///|
fn parse_lambda_params(
  ctx : @loom.SyntaxContext[MiniToken, MiniKind],
) -> @loom.CompletedMarker? {
  ctx.try_parse(() => {
    ctx.node(LambdaParams, () => {
      guard ctx.eat(LParen, as_=PunctTok) else { raise @loom.Backtrack }
      guard ctx.eat(Ident, as_=IdentTok) else { raise @loom.Backtrack }
      guard ctx.eat(RParen, as_=PunctTok) else { raise @loom.Backtrack }
      guard ctx.at(Arrow) else { raise @loom.Backtrack }
    })
  })
}

///|
fn parse_block(ctx : @loom.SyntaxContext[MiniToken, MiniKind]) -> Unit {
  let _ = ctx.node(BlockStmt, () => {
    ctx.expect(LBrace, as_=PunctTok)
    while !ctx.at_eof() && !ctx.at(RBrace) {
      parse_stmt(ctx)
    }
    ctx.expect(RBrace, as_=PunctTok)
  })
}

///|
fn parse_stmt(ctx : @loom.SyntaxContext[MiniToken, MiniKind]) -> Unit {
  if ctx.at(Let) {
    let _ = ctx.recover(LetStmt, sync_at=t => t == Semi, () => {
      ctx
      ..bump(KeywordTok)
      ..expect_or_recover(Ident, as_=IdentTok)
      .expect_or_recover(Eq, as_=PunctTok)
      let _ = parse_expr(ctx)
      let _ = ctx.eat(Semi, as_=PunctTok)
    })
  } else if ctx.at(LBrace) {
    parse_block(ctx)
  } else if ctx.at(LParen) {
    match parse_lambda_params(ctx) {
      Some(_) => {
        ctx.bump(PunctTok)
        let _ = parse_expr(ctx)
        let _ = ctx.eat(Semi, as_=PunctTok)
      }
      None => {
        ctx.error_at_current("unexpected '('")
        let _ = ctx.skip_until(t => t == Semi)
        let _ = ctx.eat(Semi, as_=PunctTok)
      }
    }
  } else {
    let _ = parse_expr(ctx)
    let _ = ctx.eat(Semi, as_=PunctTok)
  }
}

///|
fn parse_root(ctx : @loom.SyntaxContext[MiniToken, MiniKind]) -> Unit {
  while !ctx.at_eof() {
    parse_stmt(ctx)
  }
}

///|
let mini_language : @loom.Language[MiniToken, MiniKind] = @loom.Language(
  lexer=Stateless(step_mini),
  parse=parse_root,
  reuse_threshold=4,
)

///|
test "end-to-end parse, wrap, recover, try_parse, and SourceMismatch rollback" {
  let id = @diagnostic.SourceId("test.mini")
  let src0 = "let x = 1 + 2; (a) => a + 1;"
  let parser = @loom.Parser(src0, mini_language, source_id=id)
  let snap0 = parser.snapshot()
  assert_true(snap0.diagnostics.is_empty())
  assert_eq(snap0.revision, 0)
  assert_eq(snap0.syntax.text(), src0)

  let cs1 = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    @text_change.Edit::{ start: 8, end: 9, text: "10", },
  ])
  let snap1 = parser.apply_changes(cs1)
  assert_true(snap1.diagnostics.is_empty())
  assert_eq(snap1.revision, 1)
  assert_eq(snap1.source, "let x = 10 + 2; (a) => a + 1;")

  let mut caught = false
  let wrong_len = @text_change.ChangeSet::without_source(old_length=1, edits=[
    @text_change.Edit::{ start: 0, end: 1, text: "x", },
  ])
  try {
    let _ = parser.apply_changes(wrong_len)
  } catch {
    @loom.SourceMismatch => caught = true
  }
  assert_true(caught)
  assert_eq(parser.snapshot(), snap1)

  let broken = parser.replace_source("let = 1; let y = 2;")
  assert_false(broken.diagnostics.is_empty())
  assert_eq(broken.syntax.text(), "let = 1; let y = 2;")
}

///|
test "incremental subtree reuse fires and matches full parse" {
  let id = @diagnostic.SourceId("reuse.mini")
  let src = "let first = 1 + 2; let second = 3 + 4; let third = 5 + 6;"
  let single = @text_change.ChangeSet::without_source(old_length=src.length(), edits=[
    @text_change.Edit::{ start: 32, end: 33, text: "300", },
  ])
  let reused = @testing.assert_changes_match_full_parse(
    src,
    single,
    mini_language,
    source_id=id,
    label="middle stmt edit",
  )
  assert_true(reused >= 2)

  let cs = @text_change.ChangeSet::without_source(old_length=src.length(), edits=[
    @text_change.Edit::{ start: 32, end: 33, text: "30", },
    @text_change.Edit::{ start: 36, end: 37, text: "40", },
  ])
  let reused_multi = @testing.assert_changes_match_full_parse(
    src,
    cs,
    mini_language,
    source_id=id,
    label="multi edit reuse",
  )
  assert_true(reused_multi >= 2)
}

///|
test "stateful lexer incremental re-lex matches full parse" {
  let id = @diagnostic.SourceId("stateful.mini")
  let stateful_lexer = @loom.StatefulLexer(
    initial_mode=0,
    step=fn(src, depth) {
      let step = step_mini(src)
      let next_depth = match step {
        Token(LBrace, ..) => depth + 1
        Token(RBrace, ..) => if depth > 0 { depth - 1 } else { 0 }
        _ => depth
      }
      (step, next_depth)
    },
    can_resume=depth => depth == 0,
  )
  let lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateful(stateful_lexer),
    parse=parse_root,
    reuse_threshold=4,
  )
  let src = "let a = 1; { let b = 2; } let c = 3;"
  let cs = @text_change.ChangeSet::without_source(old_length=src.length(), edits=[
    @text_change.Edit::{ start: 21, end: 22, text: "22", },
  ])
  let reused = @testing.assert_changes_match_full_parse(
    src,
    cs,
    lang,
    source_id=id,
    label="stateful edit",
  )
  assert_true(reused >= 2)
}

///|
test "automatic lookahead tracking prevents false reuse when peeked token changes" {
  let id = @diagnostic.SourceId("lookahead.mini")
  let lookahead_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      let _ = ctx.node(LetStmt, () => {
        ctx
        ..bump(KeywordTok)
        ..expect(Ident, as_=IdentTok)
        ..expect(Eq, as_=PunctTok)
        ..expect(IntLit, as_=IntTok)
        .expect(Semi, as_=PunctTok)
        if ctx.at(Let) {
          ctx.insert_empty(KeywordTok)
        }
      })
      while !ctx.at_eof() {
        parse_stmt(ctx)
      }
    },
    reuse_threshold=4,
  )
  let src = "let a = 1; let b = 2;"
  let cs = @text_change.ChangeSet::without_source(old_length=src.length(), edits=[
    @text_change.Edit::{ start: 11, end: 16, text: "b +", },
  ])
  let _ = @testing.assert_changes_match_full_parse(
    src,
    cs,
    lookahead_lang,
    source_id=id,
    label="lookahead invalidation",
  )
}

///|
test "max_errors caps diagnostics without raising and CstFold memoizes" {
  let id = @diagnostic.SourceId("caps.mini")
  let capped_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=parse_root,
    max_errors=2,
  )
  let snap = capped_lang.parse_once(
    "let = ; let = ; let = ; let = ;",
    source_id=id,
  )
  assert_eq(snap.diagnostics.length(), 3)

  let fold : @loom.CstFold[Int32] = @loom.CstFold(fn(node, recurse) {
    let mut count = 1
    for child in node.children() {
      count += recurse(child)
    }
    count
  })
  let s1 = mini_language.parse_once("let x = 1 + 2;", source_id=id)
  let c1 = fold.fold(s1.syntax.cst_node())
  assert_true(c1 > 1)
  assert_eq(fold.stats().reused, 0)
  let c2 = fold.fold(s1.syntax.cst_node())
  assert_eq(c1, c2)
  assert_eq(fold.stats().reused, 1)
  // Root cache hit must not evict descendant entries for subsequent edits.
  let s2 = mini_language.parse_once("let x = 1 + 2; let y = 3;", source_id=id)
  let c3 = fold.fold(s2.syntax.cst_node())
  assert_true(c3 > c1)
  assert_true(fold.stats().reused > 0)
}

///|
test "Parser::apply_changes short-circuits empty ChangeSet without false damage" {
  let id = @diagnostic.SourceId("empty-change.mini")
  let src = "let a = 1 + 2; let b = 3 + 4;"
  let parser = @loom.Parser(src, mini_language, source_id=id)
  let s0 = parser.snapshot()
  let empty = @text_change.ChangeSet::empty(src.length())
  let s1 = parser.apply_changes(empty)
  assert_eq(s1.revision, 1)
  assert_eq(s1.reuse_count, 1)
  assert_eq(s1.syntax, s0.syntax)
  assert_eq(s1.diagnostics, s0.diagnostics)
}

///|
test "SyntaxContext::wrap records reuse metadata for left-recursive nodes" {
  let expr_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let mut lhs = ctx.node(BinaryExpr, () => {
          if ctx.at(Ident) {
            ctx.bump(IdentTok)
          } else {
            ctx.bump(IntTok)
          }
        })
        while ctx.at(Plus) {
          lhs = ctx.wrap(lhs, BinaryExpr, () => {
            ctx.bump(PunctTok)
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            } else {
              ctx.bump(IntTok)
            }
          })
        }
        ignore(ctx.eat(Semi, as_=PunctTok))
      }
    },
    reuse_threshold=4,
  )
  let id = @diagnostic.SourceId("wrap-reuse.mini")
  let old_src = "alpha + beta + gamma; delta + epsilon;"
  let cs = @text_change.ChangeSet::without_source(old_length=old_src.length(), edits=[
    @text_change.Edit::{ start: 30, end: 37, text: "zeta", },
  ])
  let reused = @testing.assert_changes_match_full_parse(
    old_src,
    cs,
    expr_lang,
    source_id=id,
    label="wrap reuse",
  )
  assert_true(reused > 0)
}

///|
test "SyntaxContext::try_parse rolls back recorded_meta on Backtrack" {
  let spec_lang : @loom.Language[MiniToken, MiniKind] = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        // Speculatively build a BlockStmt node, then always backtrack unless Arrow follows.
        let matched = ctx.try_parse(fn() raise @loom.Backtrack {
          let _ = ctx.node(BlockStmt, () => {
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            }
          })
          if !ctx.at(Arrow) {
            raise @loom.Backtrack
          }
          ctx.bump(PunctTok)
        })
        if matched is None {
          let _ = ctx.node(BinaryExpr, () => {
            if ctx.at(Ident) {
              ctx.bump(IdentTok)
            } else {
              ctx.bump_as_error()
            }
          })
        }
        ignore(ctx.eat(Semi, as_=PunctTok))
      }
    },
    reuse_threshold=2,
  )
  let id = @diagnostic.SourceId("spec-rollback.mini")
  let old_src = "alpha; beta;"
  // Turn "alpha;" into "alpha =>; beta;" so the speculative BlockStmt path succeeds on edit.
  // If the failed speculative BlockStmt metadata from revision 0 had leaked into reuse metadata,
  // try_reuse_node(BlockStmt) would falsely reuse the 5-char speculative node without Arrow check.
  let cs = @text_change.ChangeSet::without_source(old_length=old_src.length(), edits=[
    @text_change.Edit::{ start: 5, end: 5, text: " =>", },
  ])
  let _ = @testing.assert_changes_match_full_parse(
    old_src,
    cs,
    spec_lang,
    source_id=id,
    label="speculative meta rollback",
  )
}

///|
test "reuse cursor resolves flat heterogeneous and balanced repeat_group children across edits" {
  let lang = mini_language
  let id = @diagnostic.SourceId("mixed-and-grouped.mini")
  // 1) Heterogeneous flat siblings (alternating LetStmt and BlockStmt):
  //    @seam leaves these flat because consecutive kinds differ.
  let hetero = StringBuilder()
  for i = 0; i < 20; i = i + 1 {
    hetero.write_string("let a" + i.to_string() + " = 100;\n")
    hetero.write_string("{ let b" + i.to_string() + " = 200; }\n")
  }
  let hetero_src = hetero.to_string()
  let parser = @loom.Parser(hetero_src, lang, source_id=id)
  let edit_idx = match hetero_src.find("let a10 = 100;") {
    Some(i) => i
    None => fail("expected target statement")
  }
  let cs1 = @text_change.ChangeSet::without_source(
    old_length=hetero_src.length(),
    edits=[
      @text_change.Edit::{
        start: edit_idx + 10,
        end: edit_idx + 10 + 3,
        text: "999",
      },
    ],
  )
  let snap1 = parser.apply_changes(cs1)
  let full1 = lang.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_true(snap1.reuse_count >= 30)
  // Second edit on reused MetaNode tree verifies offset lookup persistence across revisions.
  let edit_idx2 = match snap1.source.find("let b15 = 200;") {
    Some(i) => i
    None => fail("expected second target statement")
  }
  let cs2 = @text_change.ChangeSet::without_source(
    old_length=snap1.source.length(),
    edits=[
      @text_change.Edit::{
        start: edit_idx2 + 10,
        end: edit_idx2 + 10 + 3,
        text: "777",
      },
    ],
  )
  let snap2 = parser.apply_changes(cs2)
  let full2 = lang.parse_once(snap2.source, source_id=id)
  assert_eq(snap2.syntax, full2.syntax)
  assert_true(snap2.reuse_count >= 30)

  // 2) Homogeneous siblings (30 LetStmt nodes):
  //    @seam indexes parents with > 8 children via child_ends binary search.
  let homo = StringBuilder()
  for i = 0; i < 30; i = i + 1 {
    homo.write_string("let item" + i.to_string() + " = 12345;\n")
  }
  let homo_src = homo.to_string()
  let h_parser = @loom.Parser(homo_src, lang, source_id=id)
  let h_idx = match homo_src.find("let item15 = 12345;") {
    Some(i) => i
    None => fail("expected homogeneous target statement")
  }
  let h_cs = @text_change.ChangeSet::without_source(
    old_length=homo_src.length(),
    edits=[
      @text_change.Edit::{
        start: h_idx + 13,
        end: h_idx + 13 + 5,
        text: "67890",
      },
    ],
  )
  let h_snap = h_parser.apply_changes(h_cs)
  let h_full = lang.parse_once(h_snap.source, source_id=id)
  assert_eq(h_snap.syntax, h_full.syntax)
  assert_true(h_snap.reuse_count >= 25)
}

///|
test "reuse alignment holds across SyntheticZeroWidth tokens and wrapped Reuse nodes" {
  // Preceding SyntheticZeroWidth token must occupy a child slot so later siblings stay
  // aligned with CstNode::children(), and wrap() over a reused node must preserve
  // child alignment across subsequent revisions.
  let aligned_lang = @loom.Language(
    lexer=Stateless(step_mini),
    parse=fn(ctx) {
      while !ctx.at_eof() {
        if ctx.at(Let) {
          ctx.insert_empty(KeywordTok)
          let inner = ctx.node(LetStmt, fn() {
            ctx.bump(KeywordTok)
            ignore(ctx.eat(Ident, as_=IdentTok))
            ignore(ctx.eat(Eq, as_=PunctTok))
            ignore(ctx.eat(IntLit, as_=IntTok))
            ignore(ctx.eat(Semi, as_=PunctTok))
          })
          if ctx.at(Plus) {
            ignore(
              ctx.wrap(inner, BlockStmt, fn() {
                ctx.bump(PunctTok)
                ignore(ctx.eat(IntLit, as_=IntTok))
                ignore(ctx.eat(Semi, as_=PunctTok))
              }),
            )
          }
        } else {
          ctx.bump_as_error()
        }
      }
    },
    reuse_threshold=4,
  )
  let id = @diagnostic.SourceId("aligned-reuse.mini")
  let src0 = "let a = 111; + 222;\nlet b = 333;\nlet c = 444;\n"
  let parser = @loom.Parser(src0, aligned_lang, source_id=id)
  // Edit 1: modify trailing "+ 222;" -> "+ 999;" so inner `let a = 111;` is reused AND wrapped by BlockStmt,
  // while `let b = 333;` and `let c = 444;` (preceded by SyntheticZeroWidth tokens) are reused directly.
  let idx1 = match src0.find("222") {
    Some(i) => i
    None => fail("expected 222")
  }
  let cs1 = @text_change.ChangeSet::without_source(old_length=src0.length(), edits=[
    @text_change.Edit::{ start: idx1, end: idx1 + 3, text: "999", },
  ])
  let snap1 = parser.apply_changes(cs1)
  let full1 = aligned_lang.parse_once(snap1.source, source_id=id)
  assert_eq(snap1.syntax, full1.syntax)
  assert_true(snap1.reuse_count >= 3)
  // Edit 2: modify `let c = 444;` -> `let c = 555;`; the wrapped BlockStmt and `let b = 333;` must both be reused.
  let idx2 = match snap1.source.find("444") {
    Some(i) => i
    None => fail("expected 444")
  }
  let cs2 = @text_change.ChangeSet::without_source(
    old_length=snap1.source.length(),
    edits=[@text_change.Edit::{ start: idx2, end: idx2 + 3, text: "555", }],
  )
  let snap2 = parser.apply_changes(cs2)
  let full2 = aligned_lang.parse_once(snap2.source, source_id=id)
  assert_eq(snap2.syntax, full2.syntax)
  assert_true(snap2.reuse_count >= 2)
}

///|
test "assert_changes_match_full_parse works with default source_id" {
  let src = "let alpha = 1000000000000000; let beta = 2;"
  let changes = @text_change.ChangeSet::without_source(
    old_length=src.length(),
    edits=[@text_change.Edit::{ start: 41, end: 42, text: "3", }],
  )
  let _ = @testing.assert_changes_match_full_parse(src, changes, mini_language)
}
