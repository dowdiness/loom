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
impl @seam.ToRawKind for MinimalTok with fn to_raw(self) {
  match self {
    Word => @seam.RawKind(0)
    Eof => @seam.RawKind(1)
    Err => @seam.RawKind(2)
  }
}

///|
// Intentionally omits `trivia()` to exercise the `TokenKinds` default `[]`.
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
impl @loom.SyntaxKinds for MinimalKind with fn error() {
  ErrorNode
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
  parse=fn(ctx) {
    while !ctx.at_eof() {
      if ctx.at(Word) {
        ctx.bump(WordTok)
      } else {
        ctx.bump_as_error()
      }
    }
  },
)

///|
test "TokenKinds::trivia defaults to empty array" {
  let default_trivia : ReadOnlyArray[MinimalTok] = @loom.TokenKinds::trivia()
  assert_eq(default_trivia.length(), 0)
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
    lex_default.diagnostics().items()[0].labels()[0].span().source_id(),
    @diagnostic.SourceId("<input>"),
  )

  let lex_explicit = minimal_lexer.lex("!", source_id=explicit_id)
  assert_eq(
    lex_explicit.diagnostics().items()[0].labels()[0].span().source_id(),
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
    Some(resolved) => assert_eq(resolved.text(), "abc!def?")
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
  let rendered = snap.diagnostics.render_plain(snap)
  assert_eq(rendered.contains("err.min"), true)
  assert_eq(rendered.contains("unexpected char"), true)

  // Iterate diagnostics directly with `for .. in`
  let messages : Array[String] = []
  for diag in snap.diagnostics {
    messages.push(diag.message())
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
