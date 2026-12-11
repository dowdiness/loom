///|
#derive(Eq)
enum RToken {
  Word
  Ws
  Err
  Eof
}

///|
impl Show for RToken with fn output(self, logger) {
  let s = match self {
    Word => "word"
    Ws => "whitespace"
    Err => "error"
    Eof => "EOF"
  }
  logger.write_string(s)
}

///|
impl @seam.ToRawKind for RToken with fn to_raw(self) {
  @seam.RawKind(
    match self {
      Word => 1
      Ws => 2
      Err => 3
      Eof => 4
    },
  )
}

///|
impl @loom.TokenKinds for RToken with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for RToken with fn error() {
  Err
}

///|
impl @loom.TokenKinds for RToken with fn trivia() {
  [Ws]
}

///|
enum RKind {
  Root
  WordNode
  ErrKind
}

///|
impl @seam.ToRawKind for RKind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      Root => 10
      WordNode => 11
      ErrKind => 3
    },
  )
}

///|
impl @loom.SyntaxKinds for RKind with fn root() {
  Root
}

///|
impl @loom.SyntaxKinds for RKind with fn error() {
  ErrKind
}

///|
fn step_word(src : StringView) -> @loom.LexStep[RToken] {
  if src.length() == 0 {
    return Done
  }
  let c = src[0]
  if c == ' ' || c == '\n' {
    let mut i = 1
    while i < src.length() && (src[i] == ' ' || src[i] == '\n') {
      i += 1
    }
    return Token(Ws, len=i)
  }
  if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
    let mut i = 1
    while i < src.length() &&
          ((src[i] >= 'a' && src[i] <= 'z') || (src[i] >= 'A' && src[i] <= 'Z')) {
      i += 1
    }
    return Token(Word, len=i)
  }
  Invalid(offset=0, len=1, message="invalid char")
}

///|
let word_lang : @loom.Language[RToken, RKind] = @loom.Language(
  lexer=Stateless(step_word),
  parse=fn(ctx) {
    while !ctx.at_eof() {
      if ctx.at(Word) {
        let _ = ctx.node(WordNode, () => ctx.bump(WordNode))
      } else {
        ctx.error_at_current("expected word")
        ctx.bump_as_error()
      }
    }
  },
  reuse_threshold=2,
)

///|
test "ReactiveParser derives memoized AST and propagates edits" {
  let id = @diagnostic.SourceId("reactive.txt")
  let rp = @reactive.ReactiveParser(id, "hello world", word_lang)
  let fold : @loom.CstFold[Int32] = @loom.CstFold(fn(node, recurse) {
    let mut count = if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
      1
    } else {
      0
    }
    for child in node.children() {
      count += recurse(child)
    }
    count
  })
  let word_count = rp.derive_ast(fold)
  assert_eq(word_count.read_or_abort(), 2)
  assert_eq(rp.source().read_or_abort(), "hello world")

  let cs = @text_change.ChangeSet(source_length=11, changes=[
    @text_change.ReplaceRange(start=11, delete_len=0, inserted=" moonbit"),
  ])
  rp.apply_changes(cs)
  assert_eq(word_count.read_or_abort(), 3)
  assert_eq(rp.snapshot().read_or_abort().revision, 1)
}

///|
test "SemanticWatch retains last-good model as sum-type AnalysisState" {
  let id = @diagnostic.SourceId("watch.txt")
  let rp = @reactive.ReactiveParser(id, "alpha beta", word_lang)
  let watch = rp.watch_semantic((prev, snap, changes) => {
    let base = match prev {
      Some(acc) => acc.snapshot.source
      None => snap.source
    }
    if changes.apply(base) != Some(snap.source) {
      return Reject("invalid transition")
    }
    if !snap.diagnostics.is_empty() {
      return Reject("has syntax errors")
    }
    Accept(snap.syntax.children().length())
  })

  match watch.evaluate() {
    Current(acc) => assert_eq(acc.value, 2)
    Rejected(..) => fail("expected Current")
  }

  // Introduce syntax error -> Rejected carries last_accepted cleanly!
  let cs1 = @text_change.ChangeSet(
    source_length=rp.source().read_or_abort().length(),
    changes=[@text_change.ReplaceRange(start=5, delete_len=0, inserted=" 123")],
  )
  rp.apply_changes(cs1)
  match watch.evaluate() {
    Rejected(reason~, last_accepted~, ..) => {
      assert_eq(reason, "has syntax errors")
      assert_eq(last_accepted.unwrap().value, 2)
    }
    Current(_) => fail("expected Rejected")
  }

  // Fix syntax error -> Current with updated model and valid cumulative ChangeSet!
  let cs2 = @text_change.ChangeSet(
    source_length=rp.source().read_or_abort().length(),
    changes=[@text_change.ReplaceRange(start=6, delete_len=3, inserted="gamma")],
  )
  rp.apply_changes(cs2)
  match watch.evaluate() {
    Current(acc) => assert_eq(acc.value, 3)
    Rejected(..) => fail("expected Current")
  }
}
