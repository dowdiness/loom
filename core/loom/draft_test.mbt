///|
#derive(Eq, @debug.Debug)
enum StmtTok {
  Ident
  Str
  Semi
  Space
  Eof
  Err
}

///|
impl Show for StmtTok with fn output(self, logger) {
  logger.write_string(
    match self {
      Ident => "Ident"
      Str => "Str"
      Semi => "Semi"
      Space => "Space"
      Eof => "Eof"
      Err => "Err"
    },
  )
}

///|
impl @loom.TokenKinds for StmtTok with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for StmtTok with fn error() {
  Err
}

///|
enum StmtKind {
  Root
  Stmt
  ErrorNode
  IdentTok
  StrTok
  SemiTok
  SpaceTok
}

///|
impl @seam.ToRawKind for StmtKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    Stmt => @seam.RawKind(1)
    ErrorNode => @seam.RawKind(2)
    IdentTok => @seam.RawKind(3)
    StrTok => @seam.RawKind(4)
    SemiTok => @seam.RawKind(5)
    SpaceTok => @seam.RawKind(6)
  }
}

///|
impl @loom.SyntaxKinds for StmtKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for StmtKind with fn error() {
  ErrorNode
}

///|
impl @loom.SyntaxKinds for StmtKind with fn trivia_kinds() {
  [SpaceTok]
}

///|
fn stmt_token_kind(tok : StmtTok) -> StmtKind {
  match tok {
    Ident => IdentTok
    Str => StrTok
    Semi => SemiTok
    Space => SpaceTok
    Eof | Err => ErrorNode
  }
}

///|
fn stmt_lex_stateless_step(cur : @loom.LexCursor) -> @loom.LexStep[StmtTok] {
  let c = cur.at(0).to_uint16()
  if c == ' ' {
    return Token(Space, len=1)
  }
  if c == ';' {
    return Token(Semi, len=1)
  }
  if c == '"' {
    let mut len : Int32 = 1
    while true {
      let ch = cur.at(len)
      if ch < 0 {
        break
      }
      len += 1
      if ch == '"' {
        break
      }
    }
    return Token(Str, len~)
  }
  if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
    let len = cur.skip_while(1, ch => {
      (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
    })
    return Token(Ident, len~)
  }
  UnexpectedChar(message="bad char")
}

///|
#derive(Eq)
enum QuoteMode {
  Normal
  InQuote
}

///|
fn stmt_lex_stateful_step(
  cur : @loom.LexCursor,
  mode : QuoteMode,
) -> (@loom.LexStep[StmtTok], QuoteMode) {
  let raw = cur.at(0)
  match mode {
    Normal =>
      if raw == '"' {
        (Token(Str, len=1), InQuote)
      } else {
        (stmt_lex_stateless_step(cur), Normal)
      }
    InQuote =>
      if raw == '"' {
        (Token(Str, len=1), Normal)
      } else {
        let len = cur.skip_while(1, ch => ch != '"')
        (Token(Str, len~), InQuote)
      }
  }
}

///|
fn parse_stmts(
  ctx : @loom.SyntaxContext[StmtTok, StmtKind, Unit, Unit],
) -> Unit {
  while !ctx.at_eof() {
    let _ = ctx.node(Stmt, () => {
      while !ctx.at_eof() && !ctx.at(Semi) {
        if ctx.at(Ident) {
          ctx.bump()
        } else if ctx.at(Str) {
          ctx.bump()
        } else {
          ctx.bump_as_error()
        }
      }
      if ctx.at(Semi) {
        ctx.bump()
      }
    })
  }
}

///|
fn make_stmt_lang(
  lexer : @loom.Lexer[StmtTok],
) -> @loom.Language[StmtTok, StmtKind] {
  @loom.Language(
    lexer~,
    token_kind=stmt_token_kind,
    parse=parse_stmts,
    reuse_threshold=1,
  )
}

///|
fn make_whole_source_lexer(counter : Ref[Int32]) -> @loom.Lexer[StmtTok] {
  @loom.Lexer::whole_source(fn(src, emit) {
    counter.val += 1
    let mut pos : Int32 = 0
    let total = src.length()
    while pos < total {
      let cursor = @loom.LexCursor(src, base=pos)
      match stmt_lex_stateless_step(cursor) {
        @loom.LexStep::Token(tok, len~) => {
          emit.token(tok, len~)
          pos += len
        }
        @loom.LexStep::Invalid(offset~, len~, message~) => {
          emit.invalid(offset~, len~, message~)
          pos += offset + len
        }
        @loom.LexStep::Incomplete(expected~) => {
          emit.incomplete(expected~)
          pos = total
        }
        @loom.LexStep::UnexpectedChar(message~) => {
          let len = cursor.next_cu_len(0)
          emit.invalid(offset=0, len~, message~)
          pos += len
        }
      }
    }
  })
}

///|
fn assert_draft_commit_matches_apply(
  lang : @loom.Language[StmtTok, StmtKind],
  initial : String,
  edits : Array[@text_change.ChangeSet],
  followup : @text_change.ChangeSet,
) -> Unit raise Error {
  let draft_parser = @loom.Parser(initial, lang)
  let apply_parser = @loom.Parser(initial, lang)
  for edit in edits {
    let prev = draft_parser.snapshot()
    let draft = draft_parser.draft_changes(edit)
    // Drafting must not mutate committed state.
    assert_eq(draft_parser.snapshot(), prev)
    assert_eq(draft.base_revision, prev.revision)
    assert_true(draft.reuse_count > 0)

    let committed_draft = draft.commit()
    let committed_apply = apply_parser.apply_changes(edit)
    assert_eq(committed_draft, committed_apply)
    assert_eq(draft_parser.snapshot(), committed_apply)
  }
  // Subsequent incremental apply_changes must reuse identically after commit.
  let next_from_draft = draft_parser.apply_changes(followup)
  let next_from_apply = apply_parser.apply_changes(followup)
  assert_eq(next_from_draft, next_from_apply)
  assert_true(next_from_draft.reuse_count > 0)
}

///|
test "draft_changes + commit matches apply_changes across stateless, stateful, and whole_source lexers" {
  let initial = "alpha beta; gamma delta; epsilon zeta;"
  let edit1 = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=12,
    end=17,
    text="omega",
  )
  let s1 = try! edit1.apply(initial)
  let edit2 = try! @text_change.ChangeSet::replace(
    old_length=s1.length(),
    start=0,
    end=5,
    text="prime",
  )
  let s2 = try! edit2.apply(s1)
  let followup = try! @text_change.ChangeSet::replace(
    old_length=s2.length(),
    start=s2.length() - 5,
    end=s2.length() - 1,
    text="last",
  )

  // 1. Stateless lexer
  assert_draft_commit_matches_apply(
    make_stmt_lang(@loom.Lexer::stateless(stmt_lex_stateless_step)),
    initial,
    [edit1, edit2],
    followup,
  )

  // 2. Stateful lexer (with mode switches)
  let stateful_initial = "alpha \"one\"; beta \"two\"; gamma \"three\";"
  let st_edit1 = try! @text_change.ChangeSet::replace(
    old_length=stateful_initial.length(),
    start=19,
    end=22,
    text="updated",
  )
  let st_s1 = try! st_edit1.apply(stateful_initial)
  let st_edit2 = try! @text_change.ChangeSet::replace(
    old_length=st_s1.length(),
    start=7,
    end=10,
    text="first",
  )
  let st_s2 = try! st_edit2.apply(st_s1)
  let st_followup = try! @text_change.ChangeSet::replace(
    old_length=st_s2.length(),
    start=st_s2.length() - 7,
    end=st_s2.length() - 2,
    text="final",
  )
  let stateful_lexer = @loom.Lexer::stateful(
    initial_mode=Normal,
    step=stmt_lex_stateful_step,
    can_resume=m => m == Normal,
  )
  assert_draft_commit_matches_apply(
    make_stmt_lang(stateful_lexer),
    stateful_initial,
    [st_edit1, st_edit2],
    st_followup,
  )

  // 3. whole_source lexer (and verify commit does NOT re-lex)
  let lex_calls : Ref[Int32] = Ref(0)
  let whole_source_lang = make_stmt_lang(make_whole_source_lexer(lex_calls))
  assert_draft_commit_matches_apply(
    whole_source_lang,
    initial,
    [edit1, edit2],
    followup,
  )
  // initial(1) + edit1(1) + edit2(1) + followup(1) = 4 per parser = 8 total (zero extra on commit).
  assert_eq(lex_calls.val, 8)
}

///|
test "concurrent drafts stay isolated and stale commits raise StaleDraft" {
  let stateful_lexer = @loom.Lexer::stateful(
    initial_mode=Normal,
    step=stmt_lex_stateful_step,
    can_resume=m => m == Normal,
  )
  let lang = make_stmt_lang(stateful_lexer)
  let initial = "alpha \"one\"; beta \"two\"; gamma \"three\";"
  let parser = @loom.Parser(initial, lang)
  let oracle = @loom.Parser(initial, lang)

  let edit_a = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=0,
    end=5,
    text="first",
  )
  let edit_b = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=19,
    end=22,
    text="second",
  )

  let draft_a = try! parser.draft_changes(edit_a)
  let draft_b = try! parser.draft_changes(edit_b)

  // Committed parser is still at rev 0.
  assert_eq(parser.snapshot().revision, 0)
  assert_eq(parser.snapshot().source, initial)
  assert_eq(draft_a.source, try! edit_a.apply(initial))
  assert_eq(draft_b.source, try! edit_b.apply(initial))

  // Commit draft_b; draft_a becomes stale and double-committing draft_b is stale.
  let committed_b = try! draft_b.commit()
  let oracle_b = try! oracle.apply_changes(edit_b)
  assert_eq(committed_b, oracle_b)

  let stale_ensure = try {
    draft_a.ensure_fresh()
    None
  } catch {
    @loom.StaleDraft(base_revision~, current_revision~) =>
      Some((base_revision, current_revision))
  }
  assert_eq(stale_ensure, Some((0, 1)))

  let stale_commit_a = try {
    ignore(draft_a.commit())
    None
  } catch {
    @loom.StaleDraft(base_revision~, current_revision~) =>
      Some((base_revision, current_revision))
  }
  assert_eq(stale_commit_a, Some((0, 1)))

  let double_commit_b = try {
    ignore(draft_b.commit())
    None
  } catch {
    @loom.StaleDraft(base_revision~, current_revision~) =>
      Some((base_revision, current_revision))
  }
  assert_eq(double_commit_b, Some((0, 1)))

  // Follow-up edit on parser still matches oracle identically.
  let next_src = committed_b.source
  let edit_c = try! @text_change.ChangeSet::replace(
    old_length=next_src.length(),
    start=0,
    end=5,
    text="third",
  )
  assert_eq(
    try! parser.apply_changes(edit_c),
    try! oracle.apply_changes(edit_c),
  )
}

///|
test "discarded drafts do not pollute committed parser state" {
  let lang = make_stmt_lang(@loom.Lexer::stateless(stmt_lex_stateless_step))
  let initial = "alpha beta; gamma delta; epsilon zeta;"
  let parser = @loom.Parser(initial, lang)
  let oracle = @loom.Parser(initial, lang)

  let bad_edit = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=6,
    end=10,
    text="!!!",
  )
  let discarded = try! parser.draft_changes(bad_edit)
  assert_true(!discarded.diagnostics.is_empty())
  assert_eq(parser.snapshot().source, initial)
  assert_eq(parser.snapshot().diagnostics.is_empty(), true)

  let good_edit = try! @text_change.ChangeSet::replace(
    old_length=initial.length(),
    start=12,
    end=17,
    text="omega",
  )
  assert_eq(
    try! parser.apply_changes(good_edit),
    try! oracle.apply_changes(good_edit),
  )
}

///|
test "empty ChangeSet draft advances revision with reuse_count 1" {
  let lang = make_stmt_lang(@loom.Lexer::stateless(stmt_lex_stateless_step))
  let initial = "alpha beta;"
  let parser = @loom.Parser(initial, lang)
  let empty = try! @text_change.ChangeSet::empty(initial.length())
  let draft = try! parser.draft_changes(empty)
  assert_eq(draft.source, initial)
  assert_eq(draft.reuse_count, 1)
  assert_eq(draft.base_revision, 0)
  let committed = try! draft.commit()
  assert_eq(committed.revision, 1)
  assert_eq(committed.reuse_count, 1)
}

///|
test "Draft read-only pattern matching, SourceResolver, and error Show impls" {
  let source_id = @diagnostic.SourceId("draft.stmt")
  let lang = make_stmt_lang(@loom.Lexer::stateless(stmt_lex_stateless_step))
  let parser = @loom.Parser("alpha beta;", lang, source_id~)
  let edit = try! @text_change.ChangeSet::replace(
    old_length=11,
    start=6,
    end=10,
    text="!",
  )
  let draft = try! parser.draft_changes(edit)
  // Read-only struct pattern matching works outside core/loom.
  let { source, base_revision, diagnostics, .. } = draft
  assert_eq(source, "alpha !;")
  assert_eq(base_revision, 0)
  assert_eq(diagnostics.length(), 1)
  // Draft implements SourceResolver.
  let rendered = try! diagnostics.render(draft)
  assert_true(rendered.contains("draft.stmt"))
  assert_true(rendered.contains("bad char"))

  // SourceMismatch Show / to_string
  let mismatch_msg = try {
    ignore(
      parser.draft_changes(
        try! @text_change.ChangeSet::insert(old_length=99, at=0, text="x"),
      ),
    )
    ""
  } catch {
    err => err.to_string()
  }
  assert_true(mismatch_msg.contains("SourceMismatch"))

  // StaleDraft Show / to_string
  ignore(try! draft.commit())
  let stale_msg = try {
    ignore(draft.commit())
    ""
  } catch {
    err => err.to_string()
  }
  assert_true(stale_msg.contains("StaleDraft"))
  assert_true(stale_msg.contains("base_revision=0"))
  assert_true(stale_msg.contains("current_revision=1"))
}
