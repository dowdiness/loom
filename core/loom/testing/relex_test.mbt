// `SyntaxContext::relex` in a small script language whose lexer cannot tell on
// its own what some of the source is:
//
// - `/` divides or starts a regular expression,
// - `>>` is a shift or closes two type arguments,
// - the text of a template stands between code,
// - `[ ... ]` holds words of another language.

///|
#derive(Eq, Debug)
priv enum Tok {
  Name
  Loud
  Num
  Str
  Punct(Char)
  Shift
  Regex
  Text
  Hole
  TextEnd
  Word
  Mark
  Space
  Bad
  End
}

///|
impl Show for Tok with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
impl @loom.TokenKinds for Tok with fn eof() {
  End
}

///|
impl @loom.TokenKinds for Tok with fn error() {
  Bad
}

///|
priv enum Kind {
  Root
  Stmt
  Binary
  Operand
  Type
  Template
  Words
  WordGroup
  Leaf
  RegexLeaf
  LoudLeaf
  Blank
  Wrong
}

///|
impl @seam.ToRawKind for Kind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      Root => 0
      Stmt => 1
      Binary => 2
      Operand => 3
      Type => 4
      Template => 5
      Words => 6
      WordGroup => 7
      Leaf => 8
      RegexLeaf => 9
      LoudLeaf => 10
      Blank => 11
      Wrong => 12
    },
  )
}

///|
impl @loom.SyntaxKinds for Kind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for Kind with fn error() {
  Wrong
}

///|
impl @loom.SyntaxKinds for Kind with fn trivia_kinds() {
  [Blank]
}

///|
fn is_name(cu : UInt16) -> Bool {
  cu >= 'a' && cu <= 'z'
}

///|
fn script_step(cur : @loom.LexCursor) -> @loom.LexStep[Tok] {
  let cu = cur.at(0)
  if cu == ' ' || cu == '\n' {
    Token(Space, len=cur.skip_while(0, cu => cu == ' ' || cu == '\n'))
  } else if cu >= 'a' && cu <= 'z' {
    Token(Name, len=cur.skip_while(0, is_name))
  } else if cu >= '0' && cu <= '9' {
    Token(Num, len=cur.skip_while(0, cu => cu >= '0' && cu <= '9'))
  } else if cu == '"' {
    let end = cur.skip_while(1, cu => cu != '"' && cu != '\n')
    if cur.at(end) == '"' {
      Token(Str, len=end + 1)
    } else {
      Invalid(offset=0, len=end, message="unterminated string")
    }
  } else if cu == '>' && cur.at(1) == '>' {
    Token(Shift, len=2)
  } else {
    match cu.to_char() {
      Some(
        '/'
        | '+'
        | '<'
        | '>'
        | ','
        | ';'
        | '['
        | ']'
        | '`'
        | '}'
        | '('
        | ')' as ch,
      ) => Token(Punct(ch), len=1)
      _ => UnexpectedChar(message="unexpected character")
    }
  }
}

///|
/// The same language, but `#` switches between two ways to read names.
fn moody_step(cur : @loom.LexCursor, loud : Bool) -> (@loom.LexStep[Tok], Bool) {
  if cur.at(0) == '#' {
    return (Token(Space, len=1), !loud)
  }
  match script_step(cur) {
    Token(Name, len~) if loud => (Token(Loud, len~), loud)
    step => (step, loud)
  }
}

///|
let regex : @loom.Lexer[Tok] = @loom.Lexer::stateless(cur => {
  let end = cur.skip_while(1, cu => cu != '/' && cu != '\n')
  if cur.at(end) == '/' {
    Token(Regex, len=end + 1)
  } else {
    Invalid(offset=0, len=end, message="unterminated regular expression")
  }
})

///|
let single_close : @loom.Lexer[Tok] = @loom.Lexer::stateless(_ => {
  Token(Punct('>'), len=1)
})

///|
let template_text : @loom.Lexer[Tok] = @loom.Lexer::stateless(cur => {
  if cur.at(0) == '`' {
    Token(TextEnd, len=1)
  } else if cur.at(0) == '$' && cur.at(1) == '{' {
    Token(Hole, len=2)
  } else {
    Token(Text, len=cur.skip_while(1, cu => cu != '`' && cu != '$'))
  }
})

///|
fn word_step(cur : @loom.LexCursor) -> @loom.LexStep[Tok] {
  let cu = cur.at(0)
  if cu == ' ' || cu == '\n' {
    Token(Space, len=1)
  } else if cu == '?' {
    Invalid(offset=0, len=1, message="no questions")
  } else if cu == '/' || cu == '"' || cu == '#' || cu == '~' {
    Token(Mark, len=1)
  } else {
    Token(
      Word,
      len=cur.skip_while(1, cu => {
        !(cu is (' ' | '\n' | '?' | '/' | '"' | '#' | '~'))
      }),
    )
  }
}

///|
/// From one `~` to the next, blanks and all.
let quoted : @loom.Lexer[Tok] = @loom.Lexer::stateless(cur => {
  let end = cur.skip_while(1, cu => cu != '~')
  if cur.at(end) == '~' {
    Token(Str, len=end + 1)
  } else {
    Incomplete(expected="~")
  }
})

///|
let words : @loom.Lexer[Tok] = @loom.Lexer::stateless(word_step)

///|
/// Behind a `+`, words are marks until the next `+`. The script lexer reads the
/// words the same way in both cases, so only the reader's mode tells them apart.
let moody_words : @loom.Lexer[Tok] = @loom.Lexer::stateful(
  initial_mode=false,
  step=(cur, marked) => {
    if cur.at(0) == '+' {
      return (Token(Mark, len=1), !marked)
    }
    match word_step(cur) {
      Token(Word, len~) if marked => (Token(Mark, len~), marked)
      step => (step, marked)
    }
  },
  can_resume=_ => true,
)

///|
/// A word is a mark if a `+` follows within the next 12 code units, far behind
/// the tokens that the parser looks at.
let far_words : @loom.Lexer[Tok] = @loom.Lexer::stateless(cur => {
  if cur.at(0) == '+' {
    return Token(Mark, len=1)
  }
  match word_step(cur) {
    Token(Word, len~) => {
      for i in 0..<12 {
        if cur.at(len + i) == '+' {
          return Token(Mark, len~)
        }
      }
      Token(Word, len~)
    }
    step => step
  }
})

///|
let whole_words : @loom.Lexer[Tok] = @loom.Lexer::whole_source((source, emit) => {
  for info in words.lex(source).tokens() {
    emit.token(info.token, len=info.len)
  }
})

///|
type Ctx = @loom.SyntaxContext[Tok, Kind, Unit, Unit]

///|
fn parse_type(ctx : Ctx) -> Unit {
  ignore(
    ctx.node(Type, () => {
      guard ctx.at(Name) || ctx.at(Loud) else {
        ctx.error_expected("type")
        return
      }
      ctx.bump()
      guard ctx.eat(Punct('<')) else { return }
      parse_type(ctx)
      while ctx.eat(Punct(',')) {
        parse_type(ctx)
      }
      if ctx.at(Shift) {
        ctx.relex(single_close)
      }
      ctx.expect(Punct('>'))
    }),
  )
}

///|
fn parse_words(ctx : Ctx, lexer : @loom.Lexer[Tok]) -> Unit {
  let is_whole = physical_equal(lexer, whole_words)
  ignore(
    ctx.node(Words, () => {
      ctx.expect(Punct('['))
      ctx.relex(lexer, until=token => token is Punct(']'))
      while ctx.peek() is (Word | Mark | Str | Bad) {
        if ctx.current_text() == "~" && !is_whole {
          ctx.relex(quoted)
        }
        ignore(
          ctx.node(WordGroup, () => {
            ctx.bump()
            while ctx.at(Word) {
              ctx.bump()
            }
          }),
        )
      }
      ctx.expect(Punct(']'))
    }),
  )
}

///|
fn parse_template(ctx : Ctx, embedded : @loom.Lexer[Tok]) -> Unit {
  ignore(
    ctx.node(Template, () => {
      ctx.expect(Punct('`'))
      while true {
        ctx.relex(template_text, immediately=true)
        match ctx.peek() {
          Text => ctx.bump()
          Hole => {
            ctx.bump()
            parse_binary(ctx, embedded)
            // What follows the code is read as text again, blanks included.
            guard ctx.at(Punct('}')) else {
              ctx.error_expected("}")
              break
            }
            ctx.bump()
          }
          TextEnd => {
            ctx.bump()
            break
          }
          _ => {
            ctx.error_expected("`")
            break
          }
        }
      }
    }),
  )
}

///|
fn parse_operand(ctx : Ctx, embedded : @loom.Lexer[Tok]) -> Unit {
  match ctx.peek() {
    Punct('`') => parse_template(ctx, embedded)
    Punct('[') => parse_words(ctx, embedded)
    _ =>
      ignore(
        ctx.node(Operand, () => {
          match ctx.peek() {
            Punct('/') => {
              ctx.relex(regex)
              ctx.bump(kind=RegexLeaf)
            }
            Punct('(') => {
              ctx.bump()
              parse_binary(ctx, embedded)
              ctx.expect(Punct(')'))
            }
            Name | Loud => {
              // A call with type arguments, or a comparison.
              let is_call = ctx.lookahead(() => {
                parse_type(ctx)
                ctx.at(Punct('('))
              })
              if is_call {
                parse_type(ctx)
              } else {
                ctx.bump()
              }
            }
            Num | Str | Bad => ctx.bump()
            _ => ctx.error_expected("operand")
          }
        }),
      )
  }
}

///|
fn parse_binary(ctx : Ctx, embedded : @loom.Lexer[Tok]) -> Unit {
  ignore(
    ctx.node(Binary, () => {
      parse_operand(ctx, embedded)
      while ctx.peek() is (Punct('/' | '+' | '<' | '>' | '(') | Shift) {
        if !ctx.at(Punct('(')) {
          ctx.bump()
        }
        parse_operand(ctx, embedded)
      }
    }),
  )
}

///|
fn parse_script(ctx : Ctx, embedded : @loom.Lexer[Tok]) -> Unit {
  while !ctx.at_eof() {
    ignore(
      ctx.node(Stmt, () => {
        parse_binary(ctx, embedded)
        ignore(ctx.skip_until(token => token is Punct(';')))
        ignore(ctx.eat(Punct(';')))
      }),
    )
  }
}

///|
fn script(
  lexer : @loom.Lexer[Tok],
  embedded~ : @loom.Lexer[Tok] = words,
) -> @loom.Language[Tok, Kind] {
  @loom.Language(
    lexer~,
    token_kind=token => {
      match token {
        Space => Blank
        Bad => Wrong
        Loud => LoudLeaf
        _ => Leaf
      }
    },
    parse=ctx => parse_script(ctx, embedded),
    reuse_threshold=1,
    max_errors=1000,
  )
}

///|
let plain : @loom.Lexer[Tok] = @loom.Lexer::stateless(script_step)

///|
let moody : @loom.Lexer[Tok] = @loom.Lexer::stateful(
  initial_mode=false,
  step=moody_step,
  can_resume=_ => true,
)

///|
/// Cannot resume where names are loud.
let shy : @loom.Lexer[Tok] = @loom.Lexer::stateful(
  initial_mode=false,
  step=moody_step,
)

///|
/// The tokens of the tree, without blanks.
fn leaves(
  source : String,
  language~ : @loom.Language[Tok, Kind] = script(plain),
) -> Array[String] raise {
  let snapshot = language.parse_once(source)
  @testing.assert_snapshot_covers_source(snapshot)
  let blank = @seam.ToRawKind::to_raw(Kind::Blank)
  snapshot.syntax
  .tokens()
  .iter()
  .filter(token => token.kind() != blank)
  .map(token => token.text().to_owned())
  .collect()
}

///|
fn messages(
  source : String,
  language~ : @loom.Language[Tok, Kind] = script(plain),
) -> Array[String] {
  [
    for d in language.parse_once(source).diagnostics.items() => d.message
  ]
}

///|
test "the parser decides whether a slash divides or starts a regular expression" {
  @debug.assert_eq(leaves("a / b / c;"), ["a", "/", "b", "/", "c", ";"])
  @debug.assert_eq(leaves("a + /b c/ / d;"), ["a", "+", "/b c/", "/", "d", ";"])
}

///|
test "the interrupted lexer goes on behind a token that ended elsewhere" {
  // To the script lexer alone, `"/ + b;` is an open string.
  @debug.assert_eq(leaves("/\"/ + b; c;"), ["/\"/", "+", "b", ";", "c", ";"])
  // Its string would even take the closing quote of a later one.
  @debug.assert_eq(leaves("/\"/ + \"x\";"), ["/\"/", "+", "\"x\"", ";"])
}

///|
test "diagnostics of dropped tokens are dropped with them" {
  @debug.assert_eq(messages("/\"/ + b;"), [])
  @debug.assert_eq(messages("/\"b;"), ["unterminated regular expression"])
  @debug.assert_eq(messages("a + \"b;"), ["unterminated string"])
  @debug.assert_eq(messages("[a ? b];"), ["no questions"])
}

///|
test "a token can be split" {
  @debug.assert_eq(leaves("a<b<c>>(d);"), [
    "a", "<", "b", "<", "c", ">", ">", "(", "d", ")", ";",
  ])
  @debug.assert_eq(leaves("a >> b;"), ["a", ">>", "b", ";"])
}

///|
test "text and code can alternate" {
  @debug.assert_eq(leaves("`it's \"${a / /`}/ + `x${b}`} done`;"), [
    "`", "it's \"", "${", "a", "/", "/`}/", "+", "`", "x", "${", "b", "}", "`", "}",
    " done", "`", ";",
  ])
}

///|
test "a range is a whole source to the lexer that reads it" {
  for embedded in [words, whole_words] {
    // The script lexer sees `/`, a string and `]` here.
    @debug.assert_eq(
      leaves("[it's/me 7up \"x\"] / b;", language=script(plain, embedded~)),
      ["[", "it's", "/", "me", "7up", "\"", "x", "\"", "]", "/", "b", ";"],
    )
    @debug.assert_eq(leaves("[];", language=script(plain, embedded~)), [
      "[", "]", ";",
    ])
    // The range ends with the source.
    @debug.assert_eq(leaves("[a b", language=script(plain, embedded~)), [
      "[", "a", "b",
    ])
  }
}

///|
test "another lexer can be interrupted in turn" {
  @debug.assert_eq(leaves("[a ~b / c~ d/e] / f;"), [
    "[", "a", "~b / c~", "d", "/", "e", "]", "/", "f", ";",
  ])
  // The source ends for the inner lexer where it ends for the outer one.
  @debug.assert_eq(leaves("[a ~b] / f;"), ["[", "a", "~b", "]", "/", "f", ";"])
  @debug.assert_eq(messages("[a ~b] / f;"), ["incomplete token: expected ~"])
}

///|
test "the interrupted lexer goes on in its mode" {
  let names = (source : String, lexer : @loom.Lexer[Tok]) => {
    let seen : Array[Tok] = []
    let language : @loom.Language[Tok, Kind] = @loom.Language(
      lexer~,
      token_kind=token => if token is Space { Blank } else { Leaf },
      parse=ctx => {
        while !ctx.at_eof() {
          if ctx.at(Punct('/')) {
            ctx.relex(regex)
          }
          seen.push(ctx.peek())
          ctx.bump()
        }
      },
    )
    ignore(language.parse_once(source))
    seen
  }
  for lexer in [moody, shy] {
    @debug.assert_eq(names("a /\"/ b # c /\"#/ d # e", lexer), [
      Name,
      Regex,
      Name,
      Loud,
      Regex,
      Loud,
      Name,
    ])
    // The `#` was dropped, although the lexer itself had counted it.
    @debug.assert_eq(names("a /#/ b c # d", lexer), [
      Name,
      Regex,
      Name,
      Name,
      Loud,
    ])
  }
}

///|
test "a rollback takes the other lexer back" {
  let seen : Array[Tok] = []
  let language : @loom.Language[Tok, Kind] = @loom.Language(
    lexer=plain,
    token_kind=token => if token is Space { Blank } else { Leaf },
    parse=ctx => {
      let look = () => {
        ctx.relex(regex)
        seen.push(ctx.peek())
        ctx.bump()
        // Sees behind the end of what was read again.
        seen.push(ctx.peek())
        seen.push(ctx.peek_ahead(1))
      }
      ctx.lookahead(look)
      seen.push(ctx.peek())
      let result : Unit? = ctx.try_parse(() => {
        look()
        raise @loom.Backtrack
      })
      assert_true_or_abort(result is None)
      seen.push(ctx.peek())
      while !ctx.at_eof() {
        ctx.bump()
      }
    },
  )
  let snapshot = language.parse_once("/a\"/ + b")
  @debug.assert_eq(seen, [
    Regex,
    Punct('+'),
    Name,
    Punct('/'),
    Regex,
    Punct('+'),
    Name,
    Punct('/'),
  ])
  // Nothing was read again in the end, so the open string counts.
  @debug.assert_eq([ for d in snapshot.diagnostics.items() => d.message ], [
    "unterminated string",
  ])
}

///|
fn assert_true_or_abort(condition : Bool) -> Unit {
  guard condition else { abort("assertion failed") }
}

///|
test "nothing happens where there is nothing to read" {
  let language : @loom.Language[Tok, Kind] = @loom.Language(
    lexer=plain,
    token_kind=_ => Leaf,
    parse=ctx => {
      ctx.relex(words, until=token => token is Name)
      assert_true_or_abort(ctx.at(Name))
      ctx.bump()
      ctx.relex(words)
      ctx.relex(words, until=_ => false)
      assert_true_or_abort(ctx.at_eof())
    },
  )
  assert_eq(language.parse_once("a").syntax.text(), "a")
}

///|
test "panic a lexer that needs a whole source cannot go on inside one" {
  let whole : @loom.Lexer[Tok] = @loom.Lexer::whole_source((source, emit) => {
    for info in plain.lex(source).tokens() {
      emit.token(info.token, len=info.len)
    }
  })
  ignore(script(whole).parse_once("/a/;"))
}

///|
/// Compares a parser that goes through random edits with a new parse after each.
fn assert_random_edits_match(
  language : @loom.Language[Tok, Kind],
  seed~ : UInt32,
  pieces~ : ArrayView[String] = [
    "a", "bc", "/", "/", "\"", "\"", "`", "`", "${", "}", "[", "]", "<", ">", ">>",
    "(", ")", ",", ";", ";\n", " ", "#", "?", "+", "a<b<c>>(d)", "1 + /\"/ + b + /\"/;\n",
    "/x\"/", "`t${a}u`", "[w \"x\" y]", "[a b + c d + e]", "[a ~b / c~ d]", "~",
    "[a b c d e f g h i]", "1",
  ],
) -> Int32 raise {
  let mut state = seed
  let next = (bound : Int32) => {
    state = state * 1664525U + 1013904223U
    ((state >> 12) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
  let mut reused = 0
  for _ in 0..<150 {
    let mut source = ""
    for _ in 0..<(3 + next(24)) {
      source += pieces[next(pieces.length())]
    }
    let parser = @loom.Parser(source, language)
    for _ in 0..<5 {
      let start = next(source.length() + 1)
      let end = (start + next(4)).min(source.length())
      let text = if next(3) == 0 { "" } else { pieces[next(pieces.length())] }
      let changes = @text_change.ChangeSet::replace(
        old_length=source.length(),
        start~,
        end~,
        text~,
      )
      let updated = changes.apply(source)
      ignore(
        @testing.assert_changes_match_full_parse(source, changes, language),
      )
      @testing.assert_draft_and_apply_match_full_parse(
        source, changes, language,
      )
      let actual = parser.apply_changes(changes)
      let expected = language.parse_once(updated)
      if actual.syntax.cst_node() != expected.syntax.cst_node() ||
        actual.diagnostics != expected.diagnostics {
        fail("\{source.escape()} -> \{updated.escape()}")
      }
      reused += actual.reuse_count
      source = updated
    }
  }
  reused
}

///|
test "random edits match a full parse" {
  for i, lexer in [plain, moody, shy] {
    for j, embedded in [words, moody_words, far_words, whole_words] {
      let reused = assert_random_edits_match(
        script(lexer, embedded~),
        seed=(i * 4 + j + 1).reinterpret_as_uint(),
      )
      assert_true(reused > 100)
    }
  }
}

///|
/// The number of nodes reused after `text` was inserted at `at`.
fn reuse_after(
  source : String,
  at : Int32,
  language~ : @loom.Language[Tok, Kind] = script(plain),
  text~ : String = "z",
) -> Int32 raise {
  let changes = @text_change.ChangeSet::insert(
    old_length=source.length(),
    at~,
    text~,
  )
  ignore(@testing.assert_changes_match_full_parse(source, changes, language))
  @loom.Parser(source, language).apply_changes(changes).reuse_count
}

///|
test "nodes in and around what was read again are reused" {
  // Every statement but the edited one, although the script lexer alone reads
  // the rest of each line as an open string.
  let statements = "a + /\"/ + b;\n".repeat(20)
  assert_true(reuse_after(statements, 1) >= 19)
  assert_true(reuse_after(statements, 13 * 10 + 1) >= 19)
  // The words in brackets are reused as a whole, or parsed again.
  let groups = "[/a b];\n".repeat(20)
  for embedded in [words, moody_words, whole_words] {
    let language = script(plain, embedded~)
    assert_true(reuse_after(groups, 8 * 10 + 3, language~) >= 18)
  }
}

///|
test "diagnostics of lexers stand in the order of the source" {
  // The `?` is read behind a regular expression, and by the script lexer.
  @debug.assert_eq(messages("+; /a/ ?; [? x]; ?"), [
    "unexpected character: ?", "no questions", "unexpected character: ?", "expected operand",
    "expected operand",
  ])
}

///|
test "a node depends on the mode in which the main lexer goes on" {
  // The script lexer reads `"/ + b + /"` as a string, so its own tokens look the
  // same in both modes. Behind the regular expression, `b` is a name or loud.
  for lexer in [moody, shy] {
    for text in ["", "; 1", "; 1; 1 + 1"] {
      let source = "1 # + 1\{text}; 1 + /\"/ + b + /\"/ + 1;\n1;"
      for replacement in [" ", "##"] {
        let changes = @text_change.ChangeSet::replace(
          old_length=source.length(),
          start=2,
          end=3,
          text=replacement,
        )
        ignore(
          @testing.assert_changes_match_full_parse(
            source,
            changes,
            script(lexer),
          ),
        )
      }
    }
  }
  // An edit that leaves the mode alone leaves the node alone, too.
  let source = "1 + 1; # 1 + /\"/ + b + /\"/ + 1;\n1;"
  assert_true(reuse_after(source, 0, language=script(moody), text="2") >= 2)
}

///|
/// `#` leads through three modes, and only the first can be resumed.
let shy_of_two : @loom.Lexer[Tok] = @loom.Lexer::stateful(initial_mode=0, step=(
  cur,
  mode,
) => {
  if cur.at(0) == '#' {
    return (Token(Space, len=1), (mode + 1) % 3)
  }
  match script_step(cur) {
    Token(Name, len~) if mode == 1 => (Token(Loud, len~), mode)
    step => (step, mode)
  }
})

///|
test "modes that cannot be resumed are not taken for each other" {
  let source = "1 # + 1; 1 + /\"/ + b + /\"/ + 1;"
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=2,
    end=3,
    text="##",
  )
  ignore(
    @testing.assert_changes_match_full_parse(
      source,
      changes,
      script(shy_of_two),
    ),
  )
}

///|
test "a node around a reused one depends on the same mode" {
  let language = script(moody)
  let source = "1 # + 1; (1 + /\"/ + b + /\"/ +\n1) + 2;\n1;"
  let parser = @loom.Parser(source, language)
  // The statement is parsed again, but not what is in parentheses.
  let at = source.find("2").unwrap()
  let first = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=at,
    end=at + 1,
    text="3",
  )
  assert_true(parser.apply_changes(first).reuse_count > 0)
  let second = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=2,
    end=3,
    text=" ",
  )
  let actual = parser.apply_changes(second)
  assert_true(actual.syntax == language.parse_once(actual.source).syntax)
}

///|
test "a node depends on the lexer that goes on behind the end of a range" {
  // The words node starts in the range and ends far behind it, where the script
  // lexer reads on after the regular expression.
  let language : @loom.Language[Tok, Kind] = @loom.Language(
    lexer=moody,
    token_kind=token => {
      match token {
        Space => Blank
        Loud => LoudLeaf
        _ => Leaf
      }
    },
    parse=ctx => {
      while !ctx.at(Punct('/')) {
        ctx.bump()
      }
      ctx.relex(regex)
      ctx.bump()
      ctx.expect(Punct('['))
      ctx.relex(words, until=token => token is Punct(']'))
      ignore(
        ctx.node(Words, () => {
          while !ctx.at_eof() {
            ctx.bump()
          }
        }),
      )
    },
    reuse_threshold=1,
  )
  let source = "1 # + 1 /\"/ [a b ] c;"
  let edit = text => {
    @text_change.ChangeSet::replace(
      old_length=source.length(),
      start=2,
      end=3,
      text~,
    )
  }
  ignore(@testing.assert_changes_match_full_parse(source, edit(" "), language))
}

///|
test "an edit behind a node can put a diagnostic into it" {
  // The script lexer reads `"/<z"` as a string, which the edit leaves open. The
  // regular expression has replaced the start of that string.
  let source = "/x\"/<z\""
  let changes = @text_change.ChangeSet::replace(
    old_length=source.length(),
    start=6,
    end=7,
    text=" ",
  )
  ignore(
    @testing.assert_changes_match_full_parse(source, changes, script(plain)),
  )
}

///|
test "an edit far from a node can change what its tokens are" {
  let cases : Array[(@loom.Lexer[Tok], String, Int32, Int32, String)] = [
    // The mode at `b` changes, and nothing else near it.
    (moody_words, "[a + b c d e];", 3, 4, ""),
    (moody_words, "[a b c d e];", 1, 1, "+ "),
    // `a` looks as far as the `+`.
    (far_words, "[a ? b c + d];", 9, 10, "e"),
    (far_words, "[a ? b c d e];", 9, 10, "+"),
    // `~b / c~` reads the same, but the words behind it do not.
    (moody_words, "[/+/x\"//[a ~b / c~ d]", 0, 3, " "),
  ]
  for case in cases {
    let (embedded, source, start, end, text) = case
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        script(plain, embedded~),
      ),
    )
  }
}
