///|
#derive(Eq, @debug.Debug)
enum MinimalTok {
  Word
  Eof
  Err
}

///|
impl Show for MinimalTok with fn output(self, logger) {
  logger.write_string(
    match self {
      Word => "Word"
      Eof => "Eof"
      Err => "Err"
    },
  )
}

///|
impl @loom.TokenKinds for MinimalTok with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for MinimalTok with fn error() {
  Err
}

///|
enum MinimalKind {
  Root
  ErrorNode
  WordTok
}

///|
impl @seam.ToRawKind for MinimalKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    ErrorNode => @seam.RawKind(1)
    WordTok => @seam.RawKind(2)
  }
}

///|
impl @loom.SyntaxKinds for MinimalKind with fn root() {
  Root
}

///|
// Intentionally omits `trivia_kinds()` and `incomplete()` to exercise defaults.
impl @loom.SyntaxKinds for MinimalKind with fn error() {
  ErrorNode
}

///|
fn minimal_token_kind(tok : MinimalTok) -> MinimalKind {
  match tok {
    Word => WordTok
    Eof | Err => ErrorNode
  }
}

///|
fn minimal_lex_step(view : StringView) -> @loom.LexStep[MinimalTok] {
  match view {
    [] => Done
    ['a'..<='z', ..] => {
      let mut len = 0
      for rest = view {
        match rest {
          ['a'..<='z', .. tail] => {
            len += 1
            continue tail
          }
          _ => break
        }
      }
      Token(Word, len~)
    }
    _ => Invalid(offset=0, len=1, message="unexpected char")
  }
}

///|
let minimal_lexer : @loom.Lexer[MinimalTok] = @loom.Lexer::Stateless(
  minimal_lex_step,
)

///|
let minimal_lang : @loom.Language[MinimalTok, MinimalKind] = @loom.Language(
  lexer=minimal_lexer,
  token_kind=minimal_token_kind,
  parse=fn(ctx) {
    while !ctx.at_eof() {
      if ctx.at(Word) {
        ctx.bump()
      } else {
        ctx.bump_as_error()
      }
    }
  },
)

///|
test "SyntaxKinds::trivia_kinds and incomplete defaults" {
  let default_trivia : ReadOnlyArray[MinimalKind] = @loom.SyntaxKinds::trivia_kinds()
  assert_eq(default_trivia.length(), 0)
  let default_incomplete : MinimalKind? = @loom.SyntaxKinds::incomplete()
  assert_true(default_incomplete is None)
}

///|
test "default and explicit source_id across parse_once, Parser, and Lexer::lex" {
  let snap_default = minimal_lang.parse_once("abc")
  assert_eq(snap_default.source_id, @loom.default_source_id)
  assert_eq(snap_default.diagnostics.is_empty(), true)

  let explicit_id = @diagnostic.SourceId("custom.min")
  let snap_explicit = minimal_lang.parse_once("abc", source_id=explicit_id)
  assert_eq(snap_explicit.source_id, explicit_id)

  let parser_default = @loom.Parser("abc", minimal_lang)
  assert_eq(parser_default.source_id(), @diagnostic.SourceId("<input>"))

  let parser_explicit = @loom.Parser("abc", minimal_lang, source_id=explicit_id)
  assert_eq(parser_explicit.source_id(), explicit_id)

  let lex_default = minimal_lexer.lex("!")
  assert_eq(lex_default.diagnostics().length(), 1)
  assert_eq(
    lex_default.diagnostics().items()[0].labels[0].span.source_id,
    @diagnostic.SourceId("<input>"),
  )

  let lex_explicit = minimal_lexer.lex("!", source_id=explicit_id)
  assert_eq(
    lex_explicit.diagnostics().items()[0].labels[0].span.source_id,
    explicit_id,
  )
}

///|
test "ParseSnapshot implements SourceResolver and DiagnosticSet supports for-in" {
  let snap = minimal_lang.parse_once(
    "abc!def?",
    source_id=@diagnostic.SourceId("err.min"),
  )
  // Trait-based resolution verified via `@diagnostic.SourceResolver`
  match @diagnostic.SourceResolver::resolve_source(snap, snap.source_id) {
    Some(resolved) => assert_eq(resolved.text, "abc!def?")
    None => fail("expected matching source_id to resolve")
  }
  assert_eq(
    @diagnostic.SourceResolver::resolve_source(
      snap,
      @diagnostic.SourceId("other.min"),
    )
    is None,
    true,
  )

  // Render diagnostics directly with the snapshot as resolver
  let rendered = snap.diagnostics.render(snap)
  assert_eq(rendered.contains("err.min"), true)
  assert_eq(rendered.contains("unexpected char"), true)

  // Iterate diagnostics directly with `for .. in`
  let messages : Array[String] = []
  for diag in snap.diagnostics {
    messages.push(diag.message)
  }
  assert_eq(messages, ["unexpected char", "unexpected char"])
}

///|
test "LexStep derives Eq and Debug" {
  let a : @loom.LexStep[MinimalTok] = Token(Word, len=3)
  let b : @loom.LexStep[MinimalTok] = Token(Word, len=3)
  let c : @loom.LexStep[MinimalTok] = Incomplete(expected="word")
  assert_eq(a, b)
  assert_not_eq(a, c)
  assert_eq(@debug.to_string(a).contains("Token"), true)
  assert_eq(@debug.to_string(c).contains("Incomplete"), true)
}

///|
#derive(Eq, @debug.Debug)
enum PayloadTriviaTok {
  Word
  Comment(String)
  Eof
  Err
}

///|
impl Show for PayloadTriviaTok with fn output(self, logger) {
  logger.write_string(
    match self {
      Word => "Word"
      Comment(text) => "Comment(" + text + ")"
      Eof => "Eof"
      Err => "Err"
    },
  )
}

///|
impl @loom.TokenKinds for PayloadTriviaTok with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for PayloadTriviaTok with fn error() {
  Err
}

///|
enum PayloadTriviaKind {
  Root
  ErrorNode
  WordTok
  CommentTok
}

///|
impl @seam.ToRawKind for PayloadTriviaKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    ErrorNode => @seam.RawKind(1)
    WordTok => @seam.RawKind(2)
    CommentTok => @seam.RawKind(3)
  }
}

///|
impl @loom.SyntaxKinds for PayloadTriviaKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for PayloadTriviaKind with fn error() {
  ErrorNode
}

///|
impl @loom.SyntaxKinds for PayloadTriviaKind with fn trivia_kinds() {
  [CommentTok]
}

///|
fn payload_trivia_token_kind(tok : PayloadTriviaTok) -> PayloadTriviaKind {
  match tok {
    Word => WordTok
    Comment(_) => CommentTok
    Eof | Err => ErrorNode
  }
}

///|
test "payload-carrying trivia is classified by SyntaxKind via token_kind" {
  let lang : @loom.Language[PayloadTriviaTok, PayloadTriviaKind] = @loom.Language(
    lexer=@loom.Lexer::Stateless(fn(view) {
      match view {
        [] => Done
        ['#', .. tail] => {
          let mut len = 1
          for rest = tail {
            match rest {
              [] | ['\n', ..] => break
              [_, .. next] => {
                len = view.length() - next.length()
                continue next
              }
            }
          }
          Token(Comment(view[0:len].to_owned()), len~)
        }
        ['\n', ..] => Token(Comment("\n"), len=1)
        ['a'..<='z', ..] => {
          let mut len = 0
          for rest = view {
            match rest {
              ['a'..<='z', .. tail] => {
                len += 1
                continue tail
              }
              _ => break
            }
          }
          Token(Word, len~)
        }
        _ => Invalid(offset=0, len=1, message="unexpected")
      }
    }),
    token_kind=payload_trivia_token_kind,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        if ctx.at(Word) {
          ctx.bump()
        } else {
          ctx.bump_as_error()
        }
      }
    },
  )
  let snap = lang.parse_once("#😀\nabc#bye")
  assert_eq(snap.diagnostics.is_empty(), true)
  assert_eq(snap.syntax.text(), "#😀\nabc#bye")
  let tokens = snap.syntax.tokens().collect()
  assert_eq(tokens.length(), 4)
  assert_eq(
    tokens[0].kind(),
    @seam.ToRawKind::to_raw(PayloadTriviaKind::CommentTok),
  )
  assert_eq(
    tokens[1].kind(),
    @seam.ToRawKind::to_raw(PayloadTriviaKind::CommentTok),
  )
  assert_eq(
    tokens[2].kind(),
    @seam.ToRawKind::to_raw(PayloadTriviaKind::WordTok),
  )
  assert_eq(
    tokens[3].kind(),
    @seam.ToRawKind::to_raw(PayloadTriviaKind::CommentTok),
  )
}

///|
test "no trivia skips mapping even if Word and Eof would share a kind" {
  let mut calls = 0
  let lang : @loom.Language[MinimalTok, MinimalKind] = @loom.Language(
    lexer=minimal_lexer,
    token_kind=fn(_) {
      calls += 1
      WordTok
    },
    parse=fn(ctx) {
      while !ctx.at_eof() {
        ctx.bump(kind=WordTok)
      }
    },
  )
  let snap = lang.parse_once("abc")
  assert_eq(snap.syntax.text(), "abc")
  assert_eq(calls, 0)
}

///|
test "Language::policy exposes SyntaxPolicy and detects bare error token via error_kinds" {
  let lang : @loom.Language[MinimalTok, MinimalKind] = @loom.Language(
    lexer=minimal_lexer,
    token_kind=fn(_) { WordTok },
    parse=fn(ctx) {
      if !ctx.at_eof() {
        ctx.insert_empty(ErrorNode)
        ctx.bump()
      }
    },
  )
  let policy = lang.policy()
  assert_true(policy.trivia_kinds().is_empty())
  assert_eq(policy.error_kinds(), [
    @seam.ToRawKind::to_raw(MinimalKind::ErrorNode),
  ])
  assert_eq(policy.incomplete_kind(), None)

  let snap = lang.parse_once("abc")
  assert_eq(snap.syntax.policy(), policy)
  assert_true(snap.syntax.contains_error())
}

///|
enum PartialErrorKindsKind {
  Root
  ErrorNode
  ErrorTok
  WordTok
}

///|
impl @seam.ToRawKind for PartialErrorKindsKind with fn to_raw(self) {
  match self {
    Root => @seam.RawKind(0)
    ErrorNode => @seam.RawKind(1)
    ErrorTok => @seam.RawKind(2)
    WordTok => @seam.RawKind(3)
  }
}

///|
impl @loom.SyntaxKinds for PartialErrorKindsKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for PartialErrorKindsKind with fn error() {
  ErrorNode
}

///|
impl @loom.SyntaxKinds for PartialErrorKindsKind with fn error_kinds() {
  [ErrorTok]
}

///|
test "Language::policy always includes K::error() even when error_kinds() omits it" {
  let lang : @loom.Language[MinimalTok, PartialErrorKindsKind] = @loom.Language(
    lexer=minimal_lexer,
    token_kind=fn(_) { WordTok },
    parse=fn(ctx) { if !ctx.at_eof() { ctx.bump_as_error() } },
  )
  let policy = lang.policy()
  assert_true(
    policy.is_error(@seam.ToRawKind::to_raw(PartialErrorKindsKind::ErrorNode)),
  )
  assert_true(
    policy.is_error(@seam.ToRawKind::to_raw(PartialErrorKindsKind::ErrorTok)),
  )
  let snap = lang.parse_once("abc")
  assert_true(snap.syntax.contains_error())
}

///|
test "incremental reuse excludes a bare secondary error token without diagnostics" {
  let parsed : Array[String] = []
  let lang : @loom.Language[MinimalTok, PartialErrorKindsKind] = @loom.Language(
    lexer=@loom.Lexer::Stateless(view => {
      if view.is_empty() {
        Done
      } else {
        Token(Word, len=1)
      }
    }),
    token_kind=fn(_) { WordTok },
    reuse_threshold=0,
    parse=fn(ctx) {
      while !ctx.at_eof() {
        let _ = ctx.node(WordTok, () => {
          let s = ctx.current_text().to_owned()
          parsed.push(s)
          if s == "b" {
            ctx.bump(kind=ErrorTok)
          } else {
            ctx.bump()
          }
        })
      }
    },
  )
  let parser = @loom.Parser("abcdef", lang)
  let before = parser.snapshot()
  assert_true(before.diagnostics.is_empty())
  assert_true(before.syntax.contains_error())
  assert_eq(before.syntax.policy(), lang.policy())
  assert_eq(parsed, ["a", "b", "c", "d", "e", "f"])
  parsed.clear()
  let edit = @text_change.ChangeSet::replace(
    old_length=6,
    start=5,
    end=6,
    text="z",
  )
  let after = parser.apply_changes(edit)
  assert_eq(after.syntax.text(), "abcdez")
  assert_true(after.diagnostics.is_empty())
  assert_true(after.syntax.contains_error())
  assert_true(after.reuse_count > 0)
  assert_false(parsed.contains("a"))
  assert_true(parsed.contains("b"))
  assert_false(parsed.contains("c"))
}

///|
test "no trivia maps on demand when bump omits kind" {
  let mut calls = 0
  let lang : @loom.Language[MinimalTok, MinimalKind] = @loom.Language(
    lexer=minimal_lexer,
    token_kind=fn(_) {
      calls += 1
      WordTok
    },
    parse=fn(ctx) {
      while !ctx.at_eof() {
        ctx.bump()
      }
    },
  )
  let snap = lang.parse_once("abc")
  assert_eq(snap.syntax.text(), "abc")
  assert_eq(calls, 1)
}

///|
test "at, eat, and expect support immediately=true without skipping trivia" {
  let seen : Array[Bool] = []
  let lang : @loom.Language[PayloadTriviaTok, PayloadTriviaKind] = @loom.Language(
    lexer=@loom.Lexer::Stateless(view => {
      if view.is_empty() {
        Done
      } else if view[0] == ' ' {
        Token(PayloadTriviaTok::Comment(" "), len=1)
      } else {
        Token(PayloadTriviaTok::Word, len=1)
      }
    }),
    token_kind=fn(tok) {
      match tok {
        Comment(_) => PayloadTriviaKind::CommentTok
        Word => PayloadTriviaKind::WordTok
        Eof => PayloadTriviaKind::Root
        Err => PayloadTriviaKind::ErrorNode
      }
    },
    parse=fn(ctx) {
      // Leading space before 'a': immediately=true sees Space, not Word
      seen.push(ctx.at(Word, immediately=true))
      seen.push(ctx.eat(Word, immediately=true))
      // Normal eat skips leading Space and consumes 'a'
      seen.push(ctx.eat(Word))
      // Now directly at 'b' with no trivia in between
      seen.push(ctx.at(Word, immediately=true))
      ctx.expect(Word, immediately=true)
      // Space before 'c': expect(..., immediately=true) records an error
      ctx.expect(Word, immediately=true)
      while !ctx.at_eof() {
        ctx.bump()
      }
      // At EOF, eat(Eof) returns false symmetrically for both modes
      seen.push(ctx.eat(PayloadTriviaTok::Eof))
      seen.push(ctx.eat(PayloadTriviaTok::Eof, immediately=true))
    },
  )
  let snap = lang.parse_once(" ab c")
  assert_eq(seen, [false, false, true, true, false, false])
  assert_eq(snap.diagnostics.length(), 1)
  assert_eq(snap.syntax.text(), " ab c")
}

///|
test "expect(Eof) succeeds at EOF and respects immediately=true for trailing trivia" {
  let make_lang = fn(
    immediately : Bool,
  ) -> @loom.Language[PayloadTriviaTok, PayloadTriviaKind] {
    @loom.Language(
      lexer=@loom.Lexer::Stateless(view => {
        if view.is_empty() {
          Done
        } else if view[0] == ' ' {
          Token(PayloadTriviaTok::Comment(" "), len=1)
        } else {
          Token(PayloadTriviaTok::Word, len=1)
        }
      }),
      token_kind=fn(tok) {
        match tok {
          Comment(_) => PayloadTriviaKind::CommentTok
          Word => PayloadTriviaKind::WordTok
          Eof => PayloadTriviaKind::Root
          Err => PayloadTriviaKind::ErrorNode
        }
      },
      parse=fn(ctx) {
        ctx.expect(PayloadTriviaTok::Word)
        ctx.expect(PayloadTriviaTok::Eof, immediately~)
      },
    )
  }
  let normal = make_lang(false)
  assert_true(normal.parse_once("a").diagnostics.is_empty())
  assert_true(normal.parse_once("a ").diagnostics.is_empty())
  assert_eq(normal.parse_once("ab").diagnostics.length(), 1)
  let strict = make_lang(true)
  assert_true(strict.parse_once("a").diagnostics.is_empty())
  assert_eq(strict.parse_once("a ").diagnostics.length(), 1)
}
