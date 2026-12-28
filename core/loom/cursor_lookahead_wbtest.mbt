///|
#derive(Eq, @debug.Debug)
priv enum CursorTestTok {
  Kw10
  Merge4
  AtEof
  NotEof
  Letter
  CursorSpace
  Err
  Eof
}

///|
impl Show for CursorTestTok with fn output(self, logger) {
  let s = match self {
    Kw10 => "Kw10"
    Merge4 => "Merge4"
    AtEof => "AtEof"
    NotEof => "NotEof"
    Letter => "Letter"
    CursorSpace => "CursorSpace"
    Err => "Err"
    Eof => "Eof"
  }
  logger.write_string(s)
}

///|
impl TokenKinds for CursorTestTok with fn eof() {
  Eof
}

///|
impl TokenKinds for CursorTestTok with fn error() {
  Err
}

///|
fn assert_session_matches_full(
  lexer : Lexer[CursorTestTok],
  old_src : String,
  start : Int32,
  end : Int32,
  text : String,
) -> Unit raise {
  let sid = @diagnostic.SourceId("cursor-wbtest")
  let new_src = old_src[:start].to_owned() + text + old_src[end:].to_owned()
  let delta = text.length() - (end - start)
  let damage : DamageRange = {
    old_start: start,
    old_end: end,
    new_start: start,
    new_end: start + text.length(),
    delta,
  }
  let full = lexer.lex(new_src, source_id=sid)

  // 1. Direct lex_incremental
  let session = lexer.open_session()
  ignore((session.lex_full)(sid, old_src))
  let (inc, _) = (session.lex_incremental)(sid, new_src, damage)
  assert_eq(inc.tokens.length(), full.tokens().length())
  for i in 0..<inc.tokens.length() {
    assert_eq(inc.tokens[i], full.tokens()[i])
    assert_eq(inc.starts[i], full.starts()[i])
  }
  assert_eq(inc.diagnostics, full.diagnostics())

  // 2. Draft + commit
  let draft_session = lexer.open_session()
  ignore((draft_session.lex_full)(sid, old_src))
  let (draft, _, commit) = (draft_session.lex_draft)(sid, new_src, damage)
  assert_eq(draft.tokens.length(), full.tokens().length())
  for i in 0..<draft.tokens.length() {
    assert_eq(draft.tokens[i], full.tokens()[i])
    assert_eq(draft.starts[i], full.starts()[i])
  }
  assert_eq(draft.diagnostics, full.diagnostics())
  commit()
}

///|
test "find_extra_rewind binary search handles non-monotonic read_end via prefix_max" {
  let extras : Array[ExtraLookahead] = [
    { tok_idx: 2, read_end: 10, prefix_max_read_end: 10, },
    { tok_idx: 5, read_end: 8, prefix_max_read_end: 10, },
    { tok_idx: 9, read_end: 15, prefix_max_read_end: 15, },
  ]
  assert_eq(find_extra_rewind(extras[:], 10, 9), 2)
  assert_eq(find_extra_rewind(extras[:], 10, 10), 9)
  assert_eq(find_extra_rewind(extras[:], 10, 14), 9)
  assert_eq(find_extra_rewind(extras[:], 10, 15), 10)
  assert_eq(find_extra_rewind(extras[:], 6, 11), 6)
  assert_eq(find_extra_rewind(extras[:], 6, 9), 2)
  assert_eq(find_extra_rewind(extras[:], 2, 0), 2)
  assert_eq(find_extra_rewind(([] : Array[ExtraLookahead])[:], 5, 0), 5)
}

///|
test "LexCursor: synthetic 10-char lookahead keyword completion" {
  let step = fn(cur : LexCursor) -> LexStep[CursorTestTok] {
    let raw = cur.at(0)
    if raw < 0 {
      return Done
    }
    if raw == ' ' {
      return Token(CursorSpace, len=1)
    }
    if cur.starts_with("abcdefghij") {
      return Token(Kw10, len=10)
    }
    Invalid(offset=0, len=1, message="bad")
  }
  let lexer = Lexer::Stateless(step)
  assert_session_matches_full(lexer, "abcdefghi", 9, 9, "j")
  assert_session_matches_full(lexer, "   abcdefghi", 12, 12, "j")
  assert_session_matches_full(lexer, "abcdefghij", 9, 10, "")
}

///|
test "LexCursor: synthetic EOF-sensitive lexer" {
  let step = fn(cur : LexCursor) -> LexStep[CursorTestTok] {
    let raw = cur.at(0)
    if raw < 0 {
      return Done
    }
    if raw == ' ' {
      return Token(CursorSpace, len=1)
    }
    if cur.is_eof(1) {
      Token(AtEof, len=1)
    } else {
      Token(NotEof, len=1)
    }
  }
  let lexer = Lexer::Stateless(step)
  assert_session_matches_full(lexer, "x", 1, 1, "y")
  assert_session_matches_full(lexer, "a x", 3, 3, "!")
  assert_session_matches_full(lexer, "xy", 1, 2, "")
}

///|
test "LexCursor: normal-token merge (a,b,c -> abcd)" {
  let step = fn(cur : LexCursor) -> LexStep[CursorTestTok] {
    let raw = cur.at(0)
    if raw < 0 {
      return Done
    }
    if cur.starts_with("abcd") {
      return Token(Merge4, len=4)
    }
    Token(Letter, len=1)
  }
  let lexer = Lexer::Stateless(step)
  assert_session_matches_full(lexer, "abc", 3, 3, "d")
  assert_session_matches_full(lexer, "xxabc", 5, 5, "d")
  assert_session_matches_full(lexer, "xxabcd", 5, 6, "")
}

///|
test "LexCursor: pathological 200 multi-char lookahead errors rewind accurately" {
  let step = fn(cur : LexCursor) -> LexStep[CursorTestTok] {
    let raw = cur.at(0)
    if raw < 0 {
      return Done
    }
    if raw == ' ' {
      return Token(CursorSpace, len=1)
    }
    if cur.starts_with("abcdefghij") {
      return Token(Kw10, len=10)
    }
    Invalid(offset=0, len=1, message="bad")
  }
  let buf = StringBuilder()
  for _ in 0..<200 {
    buf.write_string("abcdefghi ")
  }
  let src = buf.to_string()
  let lexer = Lexer::Stateless(step)
  // Complete the final 9-char prefix into the 10-char keyword.
  let pos = src.length() - 1
  assert_session_matches_full(lexer, src, pos, pos, "j")
}

///|
test "LexCursor: StatefulLexer shares unified extra_lookaheads rewind" {
  let lexer : Lexer[CursorTestTok] = Lexer::Stateful(
    StatefulLexer(
      initial_mode=0,
      step=fn(cur, mode) {
        let raw = cur.at(0)
        if raw < 0 {
          return (Done, mode)
        }
        if raw == ' ' {
          return (Token(CursorSpace, len=1), mode)
        }
        if cur.starts_with("abcdefghij") {
          return (Token(Kw10, len=10), mode)
        }
        (Invalid(offset=0, len=1, message="bad"), mode)
      },
      can_resume=_ => true,
    ),
  )
  assert_session_matches_full(lexer, "abcdefghi", 9, 9, "j")
  assert_session_matches_full(lexer, "   abcdefghi", 12, 12, "j")
  assert_session_matches_full(lexer, "abcdefghij", 9, 10, "")
}

///|
test "LexCursor: overflow-safe at/is_eof/note_read at Int32 max" {
  let cur = LexCursor("ab", base=1)
  assert_eq(cur.is_eof(2147483647), true)
  assert_eq(cur.at(2147483647), -1)
  // Saturated to rem + 1 = (2 - 1) + 1 = 2 (preserves EOF dependency, no overflow).
  assert_eq(cur.max_read(), 2)
  assert_eq(cur.at(-1), -1)
  assert_eq(cur.is_eof(-1), true)
}

///|
test "LexCursor: range_equals and text track max_read without leaking StringView" {
  let cur = LexCursor("xxwhile!", base=2)
  assert_eq(cur.range_equals(0, 5, "while"), true)
  assert_eq(cur.max_read(), 5)
  assert_eq(cur.range_equals(0, 5, "where"), false)
  // Out-of-bounds end saturates max_read to rem + 1 without panicking.
  assert_eq(cur.range_equals(0, 2147483647, "x"), false)
  assert_eq(cur.max_read(), 7)
  let cur2 = LexCursor("xxwhile!", base=2)
  assert_eq(cur2.text(0, 5), "while")
  assert_eq(cur2.max_read(), 5)
}

///|
test "LexCursor: empty range_equals at distant offset tracks length/EOF dependency" {
  let c1 = LexCursor("abcd")
  assert_eq(c1.range_equals(5, 5, ""), false)
  assert_eq(c1.max_read(), 5)
  let c2 = LexCursor("abcde")
  assert_eq(c2.range_equals(5, 5, ""), true)
  assert_eq(c2.max_read(), 5)
  let c0 = LexCursor("abcd")
  assert_eq(c0.range_equals(0, 0, ""), true)
  assert_eq(c0.max_read(), 0)
  let step = fn(cur : LexCursor) -> LexStep[CursorTestTok] {
    let raw = cur.at(0)
    if raw < 0 {
      return Done
    }
    if raw == 'a' && cur.range_equals(5, 5, "") {
      return Token(AtEof, len=1)
    }
    Token(Letter, len=1)
  }
  let lexer = Lexer::Stateless(step)
  assert_session_matches_full(lexer, "abcd", 4, 4, "e")
  assert_session_matches_full(lexer, "abcde", 4, 5, "")
}

///|
test "LexCursor::skip_while handles huge start offset without Int32 overflow" {
  let cur = LexCursor("abcd", base=2)
  assert_eq(cur.skip_while(2147483647, _ => true), 2147483647)
  assert_eq(cur.max_read(), 3)
}
