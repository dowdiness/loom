// Grammars that use `relex` in unusual ways: ranges that nodes open and leave
// open, chunks of many tokens, modes that depend on far text. Every token kind
// has its own syntax kind, so that no wrong token goes unnoticed.

///|
#derive(Eq, Debug)
priv enum Edge {
  W
  M
  N
  P(Char)
  S
  R
  Sp
  Long
  Stop
  Bd
  Z
  E
}

///|
impl Show for Edge with fn output(self, l) {
  l.write_string(@debug.to_string(self))
}

///|
impl @loom.TokenKinds for Edge with fn eof() {
  E
}

///|
impl @loom.TokenKinds for Edge with fn error() {
  Bd
}

///|
priv struct EdgeKind(Int32)

///|
impl @seam.ToRawKind for EdgeKind with fn to_raw(self) {
  @seam.RawKind(self.0)
}

///|
impl @loom.SyntaxKinds for EdgeKind with fn root() {
  EdgeKind(0)
}

///|
impl @loom.SyntaxKinds for EdgeKind with fn error() {
  EdgeKind(1)
}

///|
impl @loom.SyntaxKinds for EdgeKind with fn trivia_kinds() {
  [EdgeKind(2)]
}

///|
fn edge_kind(t : Edge) -> EdgeKind {
  EdgeKind(
    match t {
      Bd => 1
      Sp => 2
      W => 3
      M => 4
      N => 5
      S => 6
      R => 7
      Long => 8
      Stop => 9
      Z => 10
      E => 11
      P(c) => 100 + c.to_int()
    },
  )
}

///|
type EdgeCtx = @loom.SyntaxContext[Edge, EdgeKind, Unit, Unit]

///|
fn edge_language(
  lexer : @loom.Lexer[Edge],
  parse : (EdgeCtx) -> Unit,
  max_errors~ : Int32 = 1000,
  definitions? : @loom.Definitions,
) -> @loom.Language[Edge, EdgeKind] {
  @loom.Language(
    lexer~,
    token_kind=edge_kind,
    parse~,
    reuse_threshold=1,
    max_errors~,
    definitions?,
  )
}

///|
fn is_letter(c : UInt16) -> Bool {
  c >= 'a' && c <= 'z'
}

///|
fn edge_step(c : @loom.LexCursor) -> @loom.LexStep[Edge] {
  let u = c.at(0)
  if u == ' ' || u == '\n' {
    return Token(Sp, len=1)
  }
  if u >= 'a' && u <= 'z' {
    return Token(W, len=c.skip_while(0, is_letter))
  }
  if u >= '0' && u <= '9' {
    return Token(N, len=1)
  }
  if u == '<' && c.at(1) == '<' {
    let e = c.skip_while(2, is_letter)
    return Token(if c.text(0, e) == "<<end" { Stop } else { Long }, len=e)
  }
  if u == '~' {
    let e = c.skip_while(1, is_letter)
    return if c.at(e) == '!' {
      Token(Sp, len=e + 1)
    } else {
      Token(Long, len=e)
    }
  }
  if u == '"' {
    let e = c.skip_while(1, x => x != '"' && x != '\n')
    return if c.at(e) == '"' {
      Token(S, len=e + 1)
    } else {
      Invalid(offset=0, len=e, message="open string")
    }
  }
  Token(P(u.unsafe_to_char()), len=1)
}

///|
let edge_plain : @loom.Lexer[Edge] = @loom.Lexer::stateless(edge_step)

///|
let edge_moody_step : (@loom.LexCursor, Bool) -> (@loom.LexStep[Edge], Bool) = (
  c,
  loud,
) => {
  if c.at(0) == '#' {
    return (Token(P('#'), len=1), !loud)
  }
  match edge_step(c) {
    Token(W, len~) if loud => (Token(M, len~), loud)
    s => (s, loud)
  }
}

///|
let edge_moody : @loom.Lexer[Edge] = @loom.Lexer::stateful(
  initial_mode=false,
  step=edge_moody_step,
  can_resume=_ => true,
)

///|
let edge_shy : @loom.Lexer[Edge] = @loom.Lexer::stateful(
  initial_mode=false,
  step=edge_moody_step,
)

///|
let edge_regex : @loom.Lexer[Edge] = @loom.Lexer::stateless(c => {
  let e = c.skip_while(1, u => u != '/' && u != '\n')
  if c.at(e) == '/' {
    Token(R, len=e + 1)
  } else {
    Invalid(offset=0, len=e, message="open regex")
  }
})

///|
let edge_marks : @loom.Lexer[Edge] = @loom.Lexer::stateless(c => {
  match edge_step(c) {
    Token(W, len~) => Token(M, len~)
    s => s
  }
})

///|
fn check_edit(
  src : String,
  s : Int32,
  e : Int32,
  text : String,
  l : @loom.Language[Edge, EdgeKind],
) -> Unit raise {
  let ch = @text_change.ChangeSet::replace(
    old_length=src.length(),
    start=s,
    end=e,
    text~,
  )
  let inc = @loom.Parser(src, l).apply_changes(ch)
  let full = l.parse_once(inc.source)
  let di = [ for d in inc.diagnostics.items() => d.message ]
  let df = [ for d in full.diagnostics.items() => d.message ]
  if inc.syntax != full.syntax || inc.diagnostics != full.diagnostics {
    fail(
      "\{src.escape()} -> \{inc.source.escape()}\ninc  \{dump(inc.syntax)} \{@debug.to_string(di)}\nfull \{dump(full.syntax)} \{@debug.to_string(df)} reuse=\{inc.reuse_count}",
    )
  }
}

///|
fn group(ctx : EdgeCtx, k : Int32, f : () -> Unit) -> Unit {
  ignore(ctx.node(EdgeKind(k), f))
}

///|
test "a token of a chunk depends on all that the chunk looked at" {
  let chunk : @loom.Lexer[Edge] = @loom.Lexer::chunked(
    initial_mode=(),
    can_resume=_ => true,
    step=(c, _, emit) => {
      let e = c.skip_while(0, x => x != ';')
      let line = c.text(0, e)
      let mark = line.contains("!")
      if e == 0 {
        emit.token(P(';'), len=1)
        return ()
      }
      for ch in line {
        emit.token(if ch == ' ' { Sp } else if mark { M } else { W }, len=1)
      }
    },
  )
  check_edit(
    "[a b c;d]",
    6,
    6,
    "!",
    edge_language(edge_plain, ctx => {
      ctx.bump()
      ctx.relex(chunk, until=t => t is P(']'))
      while !ctx.at_eof() {
        group(ctx, 50, () => ctx.bump())
      }
    }),
  )
}

///|
let end_marks : @loom.Lexer[Edge] = @loom.Lexer::stateless(c => {
  match edge_step(c) {
    Token(W, len~) if c.is_eof(len) => Token(M, len~)
    Token(Long | Stop, ..) => Token(N, len=1)
    s => s
  }
})

///|
fn until_stop(ctx : EdgeCtx) -> Unit {
  ctx.bump()
  ctx.relex(end_marks, until=t => t is Stop)
  while !ctx.at_eof() {
    group(ctx, 50, () => ctx.bump())
  }
}

///|
test "the end of a range moves to a token" {
  check_edit("[ab<<enx cd", 7, 8, "d", edge_language(edge_plain, until_stop))
}

///|
test "the end of a range moves away from a token" {
  check_edit("[ab<<end cd", 7, 8, "x", edge_language(edge_plain, until_stop))
}

///|
test "a token behind a node becomes trivia" {
  check_edit(
    "x ~ab y",
    5,
    5,
    "!",
    edge_language(edge_plain, ctx => {
      while !ctx.at_eof() {
        group(ctx, 50, () => {
          ctx.bump()
          group(ctx, 51, () => ())
        })
      }
    }),
  )
}

///|
fn open_lang(ctx : EdgeCtx) -> Unit {
  ctx.bump()
  ctx.relex(edge_plain, until=t => t is P(']'))
  while !ctx.at_eof() {
    if ctx.at(P('(')) {
      group(ctx, 50, () => {
        ctx.bump()
        ctx.relex(edge_marks, until=t => t is P(')'))
      })
    } else {
      ctx.bump()
    }
  }
}

///|
test "a node ends inside a range that it opened" {
  check_edit("[a (b c) d e]", 11, 12, "f", edge_language(edge_plain, open_lang))
}

///|
test "a node ends inside a range behind a regular expression" {
  check_edit(
    "/\"/ (b c) d e\n f",
    12,
    13,
    "f",
    edge_language(edge_plain, ctx => {
      ctx.relex(edge_regex)
      ctx.bump()
      while !ctx.at_eof() {
        if ctx.at(P('(')) {
          group(ctx, 50, () => {
            ctx.bump()
            ctx.relex(edge_marks, until=t => t is P(')'))
          })
        } else {
          ctx.bump()
        }
      }
    }),
  )
}

///|
let far_mode : @loom.Lexer[Edge] = @loom.Lexer::stateful(
  initial_mode=false,
  can_resume=_ => true,
  step=(c, loud) => {
    if c.at(0) == '#' {
      let mut l = false
      for i in 1..<60 {
        if c.at(i) == '!' {
          l = true
        }
      }
      return (Token(P('#'), len=1), l)
    }
    match edge_step(c) {
      Token(W, len~) if loud => (Token(M, len~), loud)
      s => (s, loud)
    }
  },
)

///|
test "the mode of the main lexer depends on far text" {
  check_edit(
    "1 # /\"/ b /\"/ ; 1 1 1 1 1 2",
    26,
    27,
    "!",
    edge_language(far_mode, ctx => {
      while !ctx.at_eof() {
        group(ctx, 50, () => {
          while !(ctx.peek() is (P(';') | E)) {
            if ctx.at(P('/')) {
              ctx.relex(edge_regex)
            }
            ctx.bump(kind?=None)
          }
          ctx.bump()
        })
      }
    }),
  )
}

///|
let semi_eof : @loom.Lexer[Edge] = @loom.Lexer::chunked(
  initial_mode=(),
  can_resume=_ => true,
  step=(c, _, emit) => {
    match edge_step(c) {
      Token(t, len~) => {
        emit.token(t, len~)
        if c.is_eof(len) {
          emit.zero_token(Z)
        }
      }
      _ => emit.token(Long, len=1)
    }
  },
)

///|
let diag_eof : @loom.Lexer[Edge] = @loom.Lexer::chunked(
  initial_mode=(),
  can_resume=_ => true,
  step=(c, _, emit) => {
    match edge_step(c) {
      Token(t, len~) => {
        emit.token(t, len~)
        if c.is_eof(len) {
          emit.diagnostic(offset=0, len=0, message="no newline at end")
        }
      }
      _ => emit.token(Long, len=1)
    }
  },
)

///|
fn parse_regexes(ctx : EdgeCtx) -> Unit {
  while !ctx.at_eof() {
    if ctx.at(P('/')) {
      ctx.relex(edge_regex)
    }
    ctx.bump()
  }
}

///|
test "a token without a length at the end of the source" {
  inspect(
    dump(edge_language(semi_eof, parse_regexes).parse_once("/a/ b").syntax),
    content=(
      #|7:"/a/" 2:" " 3:"b" 10:""
    ),
  )
}

///|
test "a diagnostic at the end of the source" {
  @debug.assert_eq(
    [
      for
        d in edge_language(diag_eof, parse_regexes).parse_once("/a/ b").diagnostics.items() => {
        d.message
      }
    ],
    ["no newline at end"],
  )
}

///|
let diag_far : @loom.Lexer[Edge] = @loom.Lexer::chunked(
  initial_mode=(),
  can_resume=_ => true,
  step=(c, _, emit) => {
    match edge_step(c) {
      Token(t, len~) => {
        if t is P('"') || t is W {
          let mut l = false
          for i in 1..<40 {
            if c.at(i) == '!' {
              l = true
            }
          }
          if l {
            emit.diagnostic(offset=0, len=1, message="bang ahead")
          }
        }
        emit.token(t, len~)
      }
      _ => emit.token(Long, len=1)
    }
  },
)

///|
test "a diagnostic of the main lexer changes without its token" {
  check_edit(
    "1 /a/ ; 1 1 1 1 1 2",
    18,
    19,
    "!",
    edge_language(diag_far, ctx => {
      while !ctx.at_eof() {
        group(ctx, 50, () => {
          while !(ctx.peek() is (P(';') | E)) {
            if ctx.at(P('/')) {
              ctx.relex(edge_regex)
            }
            ctx.bump()
          }
          ctx.bump()
        })
      }
    }),
  )
}

///|
test "diagnostics that were dropped do not count for the limit" {
  let l = edge_language(
    edge_plain,
    ctx => {
      while !ctx.at_eof() {
        if ctx.at(P('/')) {
          ctx.relex(edge_regex)
        }
        if ctx.at(P('?')) {
          ctx.error_at_current("question")
        }
        ctx.bump()
      }
    },
    max_errors=50,
  )
  @debug.assert_eq(
    [
      for d in l.parse_once("? " + "/\"/ b\n".repeat(60)).diagnostics.items() => {
        d.message
      }
    ],
    ["question"],
  )
}

///|
fn stmts(ctx : EdgeCtx) -> Unit {
  while !ctx.at_eof() {
    group(ctx, 50, () => {
      while !(ctx.peek() is (P(';') | E)) {
        if ctx.at(P('/')) {
          ctx.relex(edge_regex)
        }
        ctx.bump()
      }
      ctx.bump()
    })
  }
}

///|
test "the mode of the main lexer depends on text behind a line" {
  check_edit(
    "1 # /\"/ b /\"/ \n; 1 1 1 1 1 2",
    27,
    28,
    "!",
    edge_language(far_mode, stmts),
  )
}

///|
test "a second run for definitions" {
  // second run over the same tree
  let defs = @loom.Definitions(names=n => {
    let s : Set[String] = Set([])
    for t in @seam.SyntaxNode(n).tokens() {
      if t.text().to_owned() == "zz" {
        s.insert("zz")
      }
    }
    s
  })
  check_edit(
    "[a (b c) d e] y",
    14,
    15,
    "zz",
    edge_language(edge_plain, open_lang, definitions=defs),
  )
}

///|
test "the same lexer reads a range with another end" {
  check_edit(
    ":[ab) c]",
    0,
    1,
    ".",
    edge_language(edge_plain, ctx => {
      let paren = ctx.at(P('.'))
      ctx.bump()
      ctx.bump()
      ctx.relex(end_marks, until=t => {
        if paren {
          t is P(')')
        } else {
          t is P(']')
        }
      })
      while !ctx.at_eof() {
        group(ctx, 50, () => ctx.bump())
      }
    }),
  )
}

///|
test "a diagnostic at the end of the source, dropped" {
  @debug.assert_eq(
    [
      for
        d in edge_language(diag_eof, parse_rest).parse_once("xab").diagnostics.items() => {
        d.message
      }
    ],
    ["no newline at end"],
  )
}

///|
fn parse_rest(ctx : EdgeCtx) -> Unit {
  ctx.relex(@loom.Lexer::stateless(_ => Token(R, len=1)))
  while !ctx.at_eof() {
    ctx.bump()
  }
}

///|
/// a chunk is a run of non-blank text; words are marks if the run holds a `!`
fn chunk_step(
  c : @loom.LexCursor,
  m : Bool,
  emit : @loom.LexEmitter[Edge],
) -> Bool {
  if c.at(0) == '#' {
    emit.token(P('#'), len=1)
    return !m
  }
  let e = c.skip_while(1, x => !(x is (' ' | '\n' | '#')))
  let mark = c.text(0, e).contains("!") != m
  let mut i = 0
  while i < e {
    let ch = c.at(i)
    if ch == '"' && i + 1 < e {
      emit.token(S, len=2)
      i += 2
      continue
    }
    if ch == ' ' || ch == '\n' {
      emit.token(Sp, len=1)
    } else if ch >= 'a' && ch <= 'z' {
      if mark {
        emit.token(M, len=1)
      } else {
        emit.token(W, len=1)
      }
    } else if ch == '~' {
      emit.invalid(offset=0, len=1, message="tilde")
    } else {
      emit.token(P(ch.unsafe_to_char()), len=1)
    }
    i += 1
  }
  m
}

///|
let run_chunks : @loom.Lexer[Edge] = @loom.Lexer::chunked(
  initial_mode=false,
  step=chunk_step,
  can_resume=_ => true,
)

///|
let whole_runs : @loom.Lexer[Edge] = @loom.Lexer::whole_source((s, emit) => {
  for i in run_chunks.lex(s).tokens() {
    emit.token(i.token, len=i.len)
  }
})

///|
let late_moody : @loom.Lexer[Edge] = @loom.Lexer::stateful(
  initial_mode=true,
  step=edge_moody_step,
  can_resume=_ => true,
)

///|
fn items(ctx : EdgeCtx, d : Int32, whole : Bool, stop : (Edge) -> Bool) -> Unit {
  while !ctx.at_eof() && !stop(ctx.peek()) {
    item(ctx, d, whole)
  }
}

///|
fn item(ctx : EdgeCtx, d : Int32, whole : Bool) -> Unit {
  if d > 12 {
    ctx.bump()
    return
  }
  match ctx.peek() {
    P('(') =>
      group(ctx, 60, () => {
        ctx.bump()
        items(ctx, 20, whole, t => t is P(')'))
        ignore(ctx.eat(P(')')))
      })
    P('[') =>
      group(ctx, 61, () => {
        ctx.bump()
        ctx.relex(edge_marks, until=t => t is P(']'))
      })
    P('{') =>
      group(ctx, 62, () => {
        ctx.bump()
        ctx.relex(run_chunks, until=t => t is (P('}') | Stop))
        items(ctx, d + 1, whole, t => t is P('}'))
        ignore(ctx.eat(P('}')))
      })
    P('$') =>
      group(ctx, 67, () => {
        ctx.bump()
        ctx.relex(late_moody, until=t => t is P(';'), immediately=true)
        items(ctx, d + 1, whole, t => t is P(';'))
        ignore(ctx.eat(P(';')))
      })
    P('%') if whole =>
      group(ctx, 68, () => {
        ctx.bump()
        ctx.relex(whole_runs, until=t => t is P(';'))
        items(ctx, d + 1, true, t => t is P(';'))
      })
    P('/') if !whole => {
      ctx.relex(edge_regex)
      group(ctx, 63, () => {
        ctx.bump()
        if ctx.at(P('+')) {
          ctx.bump()
          item(ctx, d + 1, whole)
        }
      })
    }
    P('*') if !whole => {
      let cm = ctx.node(EdgeKind(64), () => {
        ctx.relex(run_chunks)
        ctx.bump()
        ctx.bump()
      })
      if ctx.at(P('+')) {
        ignore(
          ctx.wrap(cm, EdgeKind(65), () => {
            ctx.bump()
            item(ctx, d + 1, whole)
          }),
        )
      }
    }
    P('?') => {
      let r = ctx.try_parse(() => {
        group(ctx, 69, () => {
          ctx.relex(edge_marks, until=t => t is P(';'))
          ctx.bump()
          ctx.bump()
        })
        if ctx.at(P(',')) {
          raise @loom.Backtrack
        }
      })
      if r is None {
        group(ctx, 70, () => ctx.bump())
      }
    }
    P('=') if !whole =>
      group(ctx, 71, () => {
        let k = ctx.lookahead(() => {
          ctx.relex(edge_regex)
          ctx.bump()
          ctx.peek()
        })
        ctx.bump(kind=edge_kind(k))
      })
    _ =>
      group(ctx, 66, () => {
        ctx.bump()
        group(ctx, 72, () => ())
      })
  }
}

///|
fn assert_random_edges_match(
  name : String,
  main : @loom.Lexer[Edge],
  whole : Bool,
  seed : UInt32,
  rounds : Int32,
) -> Unit raise {
  let l = edge_language(main, ctx => items(ctx, 0, whole, _ => false))
  // Looks at everything first, so that all that is read again was read before.
  let looking = edge_language(main, ctx => {
    ctx.lookahead(() => items(ctx, 0, whole, _ => false))
    items(ctx, 0, whole, _ => false)
  })
  let pieces = [
    "a", "b", "ab", "(", ")", "[", "]", "{", "}", "$", ";", ";", "%", "/", "/", "/a/",
    "/\"/", "*", "?", "=", "+", ",", "\"", "\"", "#", "!", "~", "<<end", "<<enx",
    "<<", "1", " ", " ", "\n", "/\"/ + b", "{a b!c}", "[a b]", "$ #a;", "(a b)",
    "\"x\"",
  ]
  let mut st = seed
  let next = (b : Int32) => {
    st = st * 1664525U + 1013904223U
    ((st >> 12) % b.reinterpret_as_uint()).reinterpret_as_int()
  }
  let mut bad = 0
  let mut reused = 0
  let mut best = ""
  for _ in 0..<rounds {
    let mut src = ""
    for _ in 0..<(2 + next(14)) {
      src += pieces[next(pieces.length())]
    }
    let p = @loom.Parser(src, l)
    for step in 0..<4 {
      let s = next(src.length() + 1)
      let e = (s + next(3)).min(src.length())
      let text = if next(3) == 0 { "" } else { pieces[next(pieces.length())] }
      let ch = @text_change.ChangeSet::replace(
        old_length=src.length(),
        start=s,
        end=e,
        text~,
      )
      let inc = p.apply_changes(ch)
      let full = l.parse_once(inc.source)
      reused += inc.reuse_count
      let looked = looking.parse_once(inc.source)
      if looked.syntax != full.syntax || looked.diagnostics != full.diagnostics {
        fail(
          "\{name}, after a look at \{inc.source.escape()}\n look \{dump(looked.syntax)}\n full \{dump(full.syntax)}",
        )
      }
      if inc.syntax != full.syntax || inc.diagnostics != full.diagnostics {
        bad += 1
        let msg = "step\{step} \{src.escape()} -> \{inc.source.escape()}\n inc  \{dump(inc.syntax)}\n full \{dump(full.syntax)}"
        if best == "" || (step == 0 && msg.length() < best.length()) {
          best = msg
        }
        break
      }
      src = inc.source
    }
  }
  assert_true(reused > rounds)
  if bad > 0 {
    fail("\{name}: \{bad} of \{rounds}\n\{best}")
  }
}

///|
test "the main lexer comes back in another mode" {
  check_edit(
    "/\"/ \"x\" /a/ 1\n1; /\"/ b /\"/ ;",
    5,
    6,
    "#",
    edge_language(edge_moody, ctx => {
      while !ctx.at_eof() {
        if ctx.at(P('/')) {
          ctx.relex(edge_regex)
        }
        if ctx.current_text() == "/a/" {
          group(ctx, 50, () => {
            while !ctx.at(P(';')) {
              ctx.bump()
            }
            ctx.bump()
          })
        } else {
          ctx.bump()
        }
      }
    }),
  )
}

///|
fn dump(node : @seam.SyntaxNode) -> String {
  node
  .tokens()
  .map(t => "\{t.kind().0}:\{t.text().to_owned().escape()}")
  .join(" ")
}

///|
test "random edits match a full parse, whatever nodes do with relex" {
  assert_random_edges_match("plain", edge_plain, false, 1U, 300)
  assert_random_edges_match("moody", edge_moody, false, 2U, 300)
  assert_random_edges_match("shy", edge_shy, false, 3U, 300)
  assert_random_edges_match("chunk", run_chunks, false, 4U, 300)
  assert_random_edges_match("whole", whole_runs, true, 5U, 300)
}

///|
test "reading again takes time in proportion to the source" {
  let mut steps = 0
  let count = (step : (@loom.LexCursor, Bool) -> (@loom.LexStep[Edge], Bool)) => {
    @loom.Lexer::stateful(initial_mode=false, step=(cur, mode) => {
      steps += 1
      step(cur, mode)
    })
  }
  // The main lexer cannot start in its second mode, so it is never back in step.
  let stuck = edge_language(count(edge_moody_step), parse_regexes)
  // Strings may span lines, so every quote changes how all that follows reads.
  let spanning = edge_language(
    count((cur, mode) => {
      if cur.at(0) == '"' {
        let end = cur.skip_while(1, cu => cu != '"')
        if cur.at(end) == '"' {
          (Token(S, len=end + 1), mode)
        } else {
          (Token(Long, len=end), mode)
        }
      } else {
        (edge_step(cur), mode)
      }
    }),
    parse_regexes,
  )
  // Tries a regular expression at every slash and gives it up again.
  let trying = edge_language(count(edge_moody_step), ctx => {
    while !ctx.at_eof() {
      ignore(
        ctx.at(P('/')) &&
        ctx.lookahead(() => {
          ctx.relex(edge_regex)
          ctx.at(R)
        }),
      )
      ctx.bump()
    }
  })
  for
    case in [
      (stuck, "# ", "/a/ b "),
      (spanning, "", "/\"/ b;\n"),
      (trying, "# ", "/ b "),
    ] {
    let (language, start, line) = case
    let measure = (count : Int32) => {
      steps = 0
      ignore(language.parse_once(start + line.repeat(count)))
      steps
    }
    assert_true(measure(2000) <= measure(200) * 11)
  }
}

///|
test "the other lexer looks far behind its token" {
  let far : @loom.Lexer[Edge] = @loom.Lexer::stateless(cur => {
    let len = cur.skip_while(0, is_letter)
    for i in len..<20 {
      if cur.at(i) == '!' {
        return Token(M, len~)
      }
    }
    Token(W, len~)
  })
  check_edit(
    "a 1 1 1 1 2",
    10,
    11,
    "!",
    edge_language(edge_plain, ctx => {
      while !ctx.at_eof() {
        group(ctx, 50, () => {
          if ctx.at(W) {
            ctx.relex(far)
          }
          ctx.bump()
        })
      }
    }),
  )
}

///|
test "the main lexer is back in step behind a token without a length" {
  let main : @loom.Lexer[Edge] = @loom.Lexer::chunked(
    initial_mode=(),
    can_resume=_ => true,
    step=(cur, _, emit) => {
      if edge_step(cur) is Token(token, len~) {
        emit.token(token, len~)
        emit.zero_token(Z)
      } else {
        emit.token(Long, len=1)
      }
    },
  )
  let language = edge_language(main, ctx => {
    ctx.relex(edge_regex)
    ctx.bump()
    while !ctx.at_eof() {
      group(ctx, 50, () => ctx.bump())
    }
  })
  let source = "/a/" + "bc,".repeat(20)
  let changes = @text_change.ChangeSet::insert(
    old_length=source.length(),
    at=source.length(),
    text="d",
  )
  assert_true(
    @testing.assert_changes_match_full_parse(source, changes, language) > 30,
  )
}

///|
/// The rest of a word and whether a `!` follows within the next 20 code units.
let far_two : @loom.Lexer[Edge] = @loom.Lexer::stateless(cur => {
  for i in 0..<20 {
    if cur.at(i) == '!' {
      return Token(M, len=2)
    }
  }
  Token(W, len=2)
})

///|
/// `node`, and `wrap` around it for each `:` behind, with the same kind.
fn parse_chain(ctx : EdgeCtx, between : () -> Unit) -> Unit {
  while !ctx.at_eof() {
    let mut last = ctx.node(EdgeKind(50), () => ctx.bump())
    while ctx.at(P(':')) {
      between()
      last = ctx.wrap(last, EdgeKind(50), () => ctx.bump())
    }
  }
}

///|
test "wrap depends on tokens that were read before it opened" {
  check_edit(
    "a :x 1 1 1 1 2",
    13,
    14,
    "!",
    edge_language(edge_plain, ctx => parse_chain(ctx, () => ctx.relex(far_two))),
  )
  // The same if they were looked at, too.
  check_edit(
    "a :x 1 1 1 1 2",
    13,
    14,
    "!",
    edge_language(edge_plain, ctx => {
      parse_chain(ctx, () => {
        ctx.relex(far_two)
        ignore(ctx.peek())
      })
    }),
  )
}

///|
test "wrap depends on tokens that it has read again" {
  // `^` is a mark if a `!` follows, far behind. It ends the range that is read
  // again in `wrap`, when it has been looked at already.
  let main : @loom.Lexer[Edge] = @loom.Lexer::stateless(cur => {
    if cur.at(0) == '@' {
      return Token(Long, len=cur.skip_while(0, cu => cu != '.'))
    }
    if cur.at(0) == '^' {
      for i in 1..<20 {
        if cur.at(i) == '!' {
          return Token(M, len=1)
        }
      }
      return Token(W, len=1)
    }
    edge_step(cur)
  })
  let one : @loom.Lexer[Edge] = @loom.Lexer::stateless(_ => Token(R, len=1))
  check_edit(
    ":@ab^cd. 1 1 1 1 2",
    17,
    18,
    "!",
    edge_language(main, ctx => {
      while !ctx.at_eof() {
        let first = ctx.node(EdgeKind(50), () => ctx.bump())
        if ctx.at(Long) {
          ctx.relex(one)
          ignore(ctx.peek_ahead(3))
          ignore(
            ctx.wrap(first, EdgeKind(50), () => {
              ctx.relex(edge_marks, until=t => t is (M | P('.')))
              while !ctx.at(P('.')) {
                ctx.bump()
              }
              ctx.bump()
            }),
          )
        }
      }
    }),
  )
}

///|
test "a diagnostic behind the end of a dropped token is dropped with it" {
  let quotes : @loom.Lexer[Edge] = @loom.Lexer::chunked(
    initial_mode=(),
    can_resume=_ => true,
    step=(cur, _, emit) => {
      match edge_step(cur) {
        Token(token, len~) => emit.token(token, len~)
        Invalid(len~, ..) => {
          emit.token(Bd, len~)
          emit.diagnostic(offset=0, len=0, message="expected a quote here")
        }
        _ => emit.token(Long, len=1)
      }
    },
  )
  let messages = (source : String) => {
    [
      for
        d in edge_language(quotes, parse_regexes).parse_once(source).diagnostics.items() => {
        d.message
      }
    ]
  }
  @debug.assert_eq(messages("/\"/ b\n1"), [])
  @debug.assert_eq(messages("/a/ \" b\n1"), ["expected a quote here"])
}

///|
test "panic a lexer that reads a whole range cannot go on inside it" {
  let language = edge_language(edge_plain, ctx => {
    ctx.bump()
    ctx.relex(whole_runs, until=t => t is P(']'))
    parse_regexes(ctx)
  })
  ignore(language.parse_once("[a b /x/ c d]"))
}

///|
test "text that was read before a rollback is not read a second time" {
  let mut reads = 0
  let counted = @loom.Lexer::stateless(c => {
    reads += 1
    edge_step(c)
  })
  let parse = (ctx : EdgeCtx) => {
    ctx.bump()
    ctx.relex(counted, until=t => t is P(')'))
    for _ in 0..<4 {
      ctx.bump()
    }
    // Inside of a range, and with the interrupted lexer going on.
    ctx.relex(counted)
    while !ctx.at_eof() {
      ctx.bump()
    }
  }
  let source = "(a b c d e f g h) i"
  ignore(edge_language(edge_plain, parse).parse_once(source))
  let once = reads
  reads = 0
  ignore(
    edge_language(edge_plain, ctx => {
      ctx.lookahead(() => parse(ctx))
      let gone : Unit? = ctx.try_parse(() => {
        parse(ctx)
        raise @loom.Backtrack
      })
      assert_true_or_abort(gone is None)
      parse(ctx)
    }).parse_once(source),
  )
  @debug.assert_eq(reads, once)
}

///|
/// The tokens up to the end after `relex`, which is taken back.
fn look(ctx : EdgeCtx, relex : () -> Unit) -> String {
  ctx.lookahead(() => {
    relex()
    let tokens : Array[String] = []
    while !ctx.at_eof() {
      tokens.push(@debug.to_string(ctx.peek()))
      ctx.bump()
    }
    tokens.join(" ")
  })
}

///|
fn looks(
  source : String,
  main : @loom.Lexer[Edge],
  relexes : (EdgeCtx) -> Array[() -> Unit],
) -> Array[String] {
  let seen = []
  let language = edge_language(main, ctx => {
    for relex in relexes(ctx) {
      seen.push(look(ctx, relex))
    }
    while !ctx.at_eof() {
      ctx.bump()
    }
  })
  ignore(language.parse_once(source))
  seen
}

///|
test "text is read a second time by another lexer or up to another end" {
  let bracket = t => t is P(']')
  let seen = looks("a b]c d)", edge_plain, ctx => {
    [
      () => ctx.relex(end_marks, until=bracket),
      () => ctx.relex(edge_marks, until=bracket),
      () => ctx.relex(edge_marks, until=t => t is P(')')),
      () => ctx.relex(edge_marks),
      () => ctx.relex(edge_plain),
      () => (),
    ]
  })
  @debug.assert_eq(seen, [
    "W M P(']') W W P(')')", "M M P(']') W W P(')')", "M M P(']') M M P(')')", "M W P(']') W W P(')')",
    "W W P(']') W W P(')')", "W W P(']') W W P(')')",
  ])
}

///|
test "text is read a second time if the interrupted lexer does not go on" {
  // Behind the regular expression, the main lexer is never back in step.
  let seen = looks("/\"/ x\"y", edge_plain, ctx => {
    [
      () => ctx.relex(edge_regex),
      () => ctx.relex(edge_regex, until=_ => false),
      () => ctx.relex(edge_regex),
    ]
  })
  @debug.assert_eq(seen, ["R W Bd", "R Bd", "R W Bd"])
}

///|
test "a lexer that is interrupted behind a look at what follows goes on in its mode there" {
  let seen = looks("(a b # c)", edge_plain, ctx => {
    [
      () => {
        ctx.bump()
        ctx.relex(edge_moody, until=t => t is P(')'))
        assert_true_or_abort(ctx.peek_past(t => !(t is M)) is M)
        ctx.bump()
        ctx.relex(edge_marks)
      },
    ]
  })
  @debug.assert_eq(seen, ["M P('#') M P(')')"])
}

///|
test "a node depends on text that was only read to look at a token" {
  // The slash gets its kind from the regular expression that starts there.
  let language = edge_language(edge_plain, ctx => {
    while !ctx.at_eof() {
      group(ctx, 50, () => {
        if ctx.at(P('/')) {
          let token = ctx.lookahead(() => {
            ctx.relex(edge_regex)
            ctx.peek()
          })
          ctx.bump(kind=edge_kind(token))
        } else {
          ctx.bump()
        }
      })
    }
  })
  check_edit("/a b c", 6, 6, "/", language)
  check_edit("/a b c/", 6, 7, "", language)
}

///|
test "a range of long chunks is read once, however often it is left" {
  let reads = (lines : Int32) => {
    let mut count = 0
    let by_line : @loom.Lexer[Edge] = @loom.Lexer::chunked(
      initial_mode=(),
      can_resume=_ => true,
      step=(c, _, emit) => {
        count += 1
        let end = c.skip_while(0, u => u != '\n')
        for i in 0..<end {
          emit.token(if c.at(i) == '/' { P('/') } else { W }, len=1)
        }
        if end < 1 || c.at(end) == '\n' {
          emit.token(Sp, len=1)
        }
      },
    )
    let source = "[" + ("/" + "a".repeat(62) + "\n").repeat(lines) + "]"
    ignore(
      edge_language(edge_plain, ctx => {
        ctx.bump()
        ctx.relex(by_line, until=t => t is P(']'))
        while !ctx.at_eof() {
          if ctx.at(P('/')) {
            ctx.relex(edge_plain)
          }
          ctx.bump()
        }
      }).parse_once(source),
    )
    count
  }
  let few = reads(50)
  let many = reads(200)
  assert_true(few <= 150)
  assert_true(many <= 600)
}
