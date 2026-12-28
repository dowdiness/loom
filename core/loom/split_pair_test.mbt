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
/// Splits a surrogate pair into two one-unit steps.
fn split_step(
  half : @loom.LexStep[StmtTok],
) -> (@loom.LexCursor) -> @loom.LexStep[StmtTok] {
  cur => if cur.at(0) >= 0x80 { half } else { stmt_lex_stateless_step(cur) }
}

///|
fn split_pair_languages() -> Array[@loom.Language[StmtTok, StmtKind]] {
  let as_error = split_step(Invalid(offset=0, len=1, message="half"))
  let as_trivia = split_step(Token(Space, len=1))
  [
    make_stmt_lang(@loom.Lexer::stateless(as_error)),
    make_stmt_lang(@loom.Lexer::stateless(as_trivia)),
    make_stmt_lang(
      @loom.Lexer::stateful(initial_mode=Normal, step=(cur, mode) => {
        (as_error(cur), mode)
      }),
    ),
    make_stmt_lang(
      @loom.Lexer::whole_source((source, emit) => {
        for info in @loom.Lexer::stateless(as_error).lex(source).tokens() {
          emit.token(info.token, len=info.len)
        }
      }),
    ),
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
    lexer=@loom.Lexer::stateless(split_step(Token(Ident, len=1))),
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
/// Emits the source as one token, except that it emits nothing at `!`.
fn silent_chunk_lexer() -> @loom.Lexer[StmtTok] {
  @loom.Lexer::chunked(
    initial_mode=Normal,
    step=(cur, mode, emit) => {
      if cur.at(0) != '!' {
        emit.token(Ident, len=cur.skip_while(1, c => c != '!'))
      }
      mode
    },
    can_resume=_ => true,
  )
}

///|
test "panic a chunked step must emit a token" {
  ignore(silent_chunk_lexer().lex("ab!"))
}

///|
test "panic a chunked step must emit a token in an incremental parse" {
  let parser = @loom.Parser("ab", make_stmt_lang(silent_chunk_lexer()))
  ignore(
    parser.apply_changes(
      @text_change.ChangeSet::insert(old_length=2, at=1, text="!"),
    ),
  )
}

///|
test "panic a chunked step must emit a token in a draft parse" {
  let parser = @loom.Parser("ab", make_stmt_lang(silent_chunk_lexer()))
  ignore(
    parser.draft_changes(
      @text_change.ChangeSet::insert(old_length=2, at=1, text="!"),
    ),
  )
}

///|
test "panic an incomplete token must not be empty" {
  let lexer : @loom.Lexer[StmtTok] = @loom.Lexer::chunked(
    initial_mode=Normal,
    step=(_, mode, emit) => {
      emit.token(Ident, len=2)
      emit.incomplete(expected="x")
      mode
    },
    can_resume=_ => true,
  )
  ignore(lexer.lex("ab"))
}

///|
test "UnexpectedChar covers one whole character and names it" {
  let half = "😀".unsafe_substring(start=0, end=1)
  let step : (@loom.LexCursor) -> @loom.LexStep[StmtTok] = _ => {
    UnexpectedChar(message="odd")
  }
  let lexers : Array[@loom.Lexer[StmtTok]] = [
    @loom.Lexer::stateless(step),
    @loom.Lexer::stateful(initial_mode=Normal, step=(cur, mode) => {
      (step(cur), mode)
    }),
  ]
  for lexer in lexers {
    let result = lexer.lex("a😀" + half)
    let starts : ReadOnlyArray[Int32] = [0, 1, 3]
    assert_eq(result.starts(), starts)
    let messages = result.diagnostics().items().map(d => d.message)
    assert_true(messages == ["odd: a", "odd: 😀", "odd: " + half])
  }
}

///|
test "LexCursor::text keeps a half pair" {
  assert_eq(@loom.LexCursor("😀").text(0, 1).length(), 1)
  assert_eq(@loom.LexCursor("😀", base=1).text(0, 1).length(), 1)
  assert_true(@loom.LexCursor("a😀").text(1, 3) == "😀")
}
