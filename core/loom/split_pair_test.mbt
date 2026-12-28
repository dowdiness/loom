///|
/// Every token covers the code units its lexer gave it, so the token lengths
/// add up to the source length and the texts concatenate to the source.
fn assert_lossless(snapshot : @loom.ParseSnapshot) -> Unit raise {
  let cst = snapshot.syntax.cst_node()
  let mut total = 0
  for token in cst.tokens() {
    total += token.text_len()
  }
  assert_eq(total, snapshot.source.length())
  assert_eq(cst.text_len(), snapshot.source.length())
  assert_true(cst.text() == snapshot.source)
}

///|
/// Splits a surrogate pair into two trivia tokens instead of two errors.
fn split_trivia_step(cur : @loom.LexCursor) -> @loom.LexStep[StmtTok] {
  if cur.at(0) >= 0x80 {
    Token(Space, len=1)
  } else {
    stmt_lex_stateless_step(cur)
  }
}

///|
fn split_pair_languages() -> Array[@loom.Language[StmtTok, StmtKind]] {
  [
    make_stmt_lang(Stateless(stmt_lex_stateless_step)),
    make_stmt_lang(
      Stateful(
        StatefulLexer(initial_mode=Normal, step=stmt_lex_stateful_step, can_resume=m => {
          m == Normal
        }),
      ),
    ),
    make_stmt_lang(make_batch_lexer(Ref(0))),
    make_stmt_lang(Stateless(split_trivia_step)),
  ]
}

///|
test "full parse keeps both halves of a split surrogate pair" {
  for language in split_pair_languages() {
    for source in ["😀", "a😀b;", "😀😁;🤣", "a; 😀"] {
      assert_lossless(language.parse_once(source))
      assert_lossless(@loom.Parser(source, language).snapshot())
    }
  }
}

///|
test "incremental and draft parses match a full parse around split pairs" {
  let source = "a1; 😀😁 b; c d; e🤣; f g;"
  let edits = [
    (0, 1, ""),
    (0, 0, "z "),
    (3, 4, ""),
    (4, 6, "🤣"),
    (12, 13, "😀"),
  ]
  for language in split_pair_languages() {
    let mut reused = 0
    for edit in edits {
      let (start, end, text) = edit
      let changes = @text_change.ChangeSet::replace(
        old_length=source.length(),
        start~,
        end~,
        text~,
      )
      let incremental = @loom.Parser(source, language).apply_changes(changes)
      let drafted = @loom.Parser(source, language)
        .draft_changes(changes)
        .commit()
      let full = language.parse_once(incremental.source)
      assert_lossless(incremental)
      assert_lossless(drafted)
      assert_true(incremental.syntax == full.syntax)
      assert_true(drafted.syntax == full.syntax)
      assert_eq(incremental.diagnostics, full.diagnostics)
      reused += incremental.reuse_count
    }
    assert_true(reused > 0)
  }
}

///|
test "current_text covers exactly the current token when it is half a pair" {
  let lengths : Array[Int32] = []
  let language : @loom.Language[StmtTok, StmtKind] = @loom.Language(
    lexer=Stateless(stmt_lex_stateless_step),
    token_kind=stmt_token_kind,
    parse=ctx => {
      while !ctx.at_eof() {
        lengths.push(ctx.current_text().length())
        ctx.bump()
      }
    },
  )
  ignore(language.parse_once("a😀b"))
  assert_eq(lengths, [1, 1, 1, 1])
}

///|
test "panic batch lexer tokens must not run past the source" {
  let language = make_stmt_lang(
    Batch((source, _) => {
      @loom.LexResult([@loom.TokenInfo(Ident, len=source.length() + 1)])
    }),
  )
  ignore(language.parse_once("abc"))
}

///|
test "LexCursor::text keeps a half pair" {
  assert_eq(@loom.LexCursor("😀").text(0, 1).length(), 1)
  assert_eq(@loom.LexCursor("😀", base=1).text(0, 1).length(), 1)
  assert_true(@loom.LexCursor("a😀").text(1, 3) == "😀")
}

///|
/// The sum of these lengths wraps around to 2, which lies inside the source.
test "panic batch lexer token lengths must not overflow" {
  let max = 0x7FFF_FFFF
  let lengths = [10, max - 9, max, 3]
  ignore(@loom.LexResult(lengths.map(len => @loom.TokenInfo(Ident, len~))))
}

///|
test "panic a token length must not overflow the lexer position" {
  let language = make_stmt_lang(
    Stateless(cur => {
      Token(Ident, len=if cur.at(1) < 0 { 0x7FFF_FFFF } else { 1 })
    }),
  )
  ignore(language.parse_once("ab"))
}
