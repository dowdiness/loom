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
#derive(Eq, Debug)
enum ImmutableWordAst {
  Doc(ReadOnlyArray[ImmutableWordAst])
  WordLeaf(String)
}

///|
#derive(Debug)
priv enum ReactiveStep {
  InsertTrivia(Int32)
  AppendWord(String)
  ReplaceIdentical
  InjectError(String)
  ClearErrors(String)
}

///|
#derive(Debug)
priv struct ReactiveTrace {
  words : Array[String]
  steps : Array[ReactiveStep]
}

///|
impl @cqc.Arbitrary for ReactiveTrace with fn arbitrary(size, rs) {
  let count = @cqc.int_range(2, 5, inclusive=true).run(size, rs)
  let vocab = ["alpha", "beta", "gamma", "delta", "moonbit", "loom"]
  let words : Array[String] = []
  for _ in 0..<count {
    words.push(@cqc.elements(vocab).run(size, rs))
  }
  let step_count = @cqc.int_range(2, 5, inclusive=true).run(size, rs)
  let steps : Array[ReactiveStep] = []
  for _ in 0..<step_count {
    let step = @cqc.frequency([
      (
        2,
        @cqc.int_range(1, 4, inclusive=true).map(n => ReactiveStep::InsertTrivia(
          n,
        )),
      ),
      (2, @cqc.elements(vocab).map(w => ReactiveStep::AppendWord(w))),
      (1, @cqc.pure(ReactiveStep::ReplaceIdentical)),
      (2, @cqc.elements([" 123", " @@@", " 9"]).map(e => ReactiveStep::InjectError(
        e,
      ))),
      (2, @cqc.elements(vocab).map(w => ReactiveStep::ClearErrors(w))),
    ]).run(size, rs)
    steps.push(step)
  }
  { words, steps }
}

///|
impl @shrink.Shrink for ReactiveTrace with fn shrink(self) {
  let out : Array[ReactiveTrace] = []
  if self.steps.length() > 1 {
    out.push({ ..self, steps: self.steps[:self.steps.length() - 1].to_owned() })
  }
  if self.words.length() > 2 {
    out.push({ ..self, words: self.words[:self.words.length() - 1].to_owned() })
  }
  out.iter()
}

///|
fn fold_word_ast(node : @seam.CstNode) -> ImmutableWordAst {
  if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
    WordLeaf(node.text())
  } else {
    let children : Array[ImmutableWordAst] = []
    for child in node.children() {
      children.push(fold_word_ast(child))
    }
    Doc(ReadOnlyArray::from_array(children))
  }
}

///|
test "property: ReactiveParser derive_ast matches full fold, backdates trivia edits, and skips identical replace_source" {
  let id = @diagnostic.SourceId("reactive-prop.txt")
  @qc.quick_check_fn_error(fn(trace : ReactiveTrace) raise {
    let src0 = trace.words.join(" ")
    let rp = @reactive.ReactiveParser(src0, word_lang, source_id=id)
    let mut fold_root_calls = 0
    let ast : @cells.Derived[ImmutableWordAst] = rp.derive_ast(fn(
      node,
      recurse,
    ) {
      if node.kind() == @seam.ToRawKind::to_raw(Root) {
        fold_root_calls += 1
      }
      if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
        WordLeaf(node.text())
      } else {
        let children : Array[ImmutableWordAst] = []
        for child in node.children() {
          children.push(recurse(child))
        }
        Doc(ReadOnlyArray::from_array(children))
      }
    })
    let mut downstream_runs = 0
    let summary = @incr.Derived(
      rp.runtime(),
      () => {
        downstream_runs += 1
        match ast.read_or_abort() {
          Doc(items) => items.length()
          WordLeaf(_) => 1
        }
      },
      label="reactive_prop_summary",
    )
    let _ = summary.read_or_abort()
    let mut ok = ast.read_or_abort() ==
      fold_word_ast(word_lang.parse_once(src0, source_id=id).syntax.cst_node())
    let mut saw_trivia_backdate = false
    let mut saw_noop_skip = false
    for step in trace.steps {
      let cur = rp.source().read_or_abort()
      match step {
        InsertTrivia(spaces) => {
          let runs_before = downstream_runs
          let pad = String::make(spaces, ' ')
          let cs = @text_change.ChangeSet(source_length=cur.length(), changes=[
            @text_change.ReplaceRange(start=0, delete_len=0, inserted=pad),
          ])
          rp.apply_changes(cs)
          let _ = summary.read_or_abort()
          if downstream_runs != runs_before {
            ok = false
          } else {
            saw_trivia_backdate = true
          }
        }
        AppendWord(w) => {
          let cs = @text_change.ChangeSet(source_length=cur.length(), changes=[
            @text_change.ReplaceRange(
              start=cur.length(),
              delete_len=0,
              inserted=" " + w,
            ),
          ])
          rp.apply_changes(cs)
          let _ = summary.read_or_abort()
        }
        ReplaceIdentical => {
          let root_before = fold_root_calls
          let runs_before = downstream_runs
          rp.replace_source(cur)
          let _ = summary.read_or_abort()
          if fold_root_calls != root_before || downstream_runs != runs_before {
            ok = false
          } else {
            saw_noop_skip = true
          }
        }
        InjectError(_) | ClearErrors(_) => ()
      }
      let cur_after = rp.source().read_or_abort()
      let expected = fold_word_ast(
        word_lang.parse_once(cur_after, source_id=id).syntax.cst_node(),
      )
      if ast.read_or_abort() != expected {
        ok = false
      }
    }
    @qc.property(ok)
    |> @qc.classify(saw_trivia_backdate, "trivia-backdated")
    |> @qc.classify(saw_noop_skip, "noop-replace-skipped")
  })
}

///|
test "property: SemanticWatch retains last-good model across valid and invalid edit transitions" {
  let id = @diagnostic.SourceId("watch-prop.txt")
  @qc.quick_check_fn_error(fn(trace : ReactiveTrace) raise {
    let src0 = trace.words.join(" ")
    let rp = @reactive.ReactiveParser(src0, word_lang, source_id=id)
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
      Accept(snap.syntax.children().count())
    })
    let mut last_good_count = trace.words.length()
    let mut ok = match watch.evaluate() {
      Current(acc) => acc.value == last_good_count
      Rejected(..) => false
    }
    let mut saw_rejected = false
    let mut saw_recovered = false
    let mut currently_invalid = false
    for step in trace.steps {
      let cur = rp.source().read_or_abort()
      match step {
        InjectError(bad) => {
          let cs = @text_change.ChangeSet(source_length=cur.length(), changes=[
            @text_change.ReplaceRange(
              start=cur.length(),
              delete_len=0,
              inserted=bad,
            ),
          ])
          rp.apply_changes(cs)
          currently_invalid = true
          match watch.evaluate() {
            Rejected(reason~, last_accepted~, ..) => {
              saw_rejected = true
              if reason != "has syntax errors" ||
                last_accepted.map(a => a.value) != Some(last_good_count) {
                ok = false
              }
            }
            Current(_) => ok = false
          }
        }
        ClearErrors(w) => {
          let clean = trace.words.join(" ") + " " + w
          let cs = @text_change.ChangeSet(source_length=cur.length(), changes=[
            @text_change.ReplaceRange(
              start=0,
              delete_len=cur.length(),
              inserted=clean,
            ),
          ])
          rp.apply_changes(cs)
          last_good_count = trace.words.length() + 1
          match watch.evaluate() {
            Current(acc) => {
              if currently_invalid {
                saw_recovered = true
                currently_invalid = false
              }
              if acc.value != last_good_count {
                ok = false
              }
            }
            Rejected(..) => ok = false
          }
        }
        AppendWord(w) if !currently_invalid => {
          let cs = @text_change.ChangeSet(source_length=cur.length(), changes=[
            @text_change.ReplaceRange(
              start=cur.length(),
              delete_len=0,
              inserted=" " + w,
            ),
          ])
          rp.apply_changes(cs)
          last_good_count += 1
          match watch.evaluate() {
            Current(acc) => if acc.value != last_good_count { ok = false }
            Rejected(..) => ok = false
          }
        }
        _ => ()
      }
    }
    @qc.property(ok)
    |> @qc.classify(saw_rejected, "rejected-retains-last-good")
    |> @qc.classify(saw_recovered, "recovered-after-reject")
  })
}

///|
test "ReactiveParser defaults source_id and derives Eq/Debug on semantic watch types" {
  let rp = @reactive.ReactiveParser("alpha beta", word_lang)
  assert_eq(rp.source_id(), @diagnostic.SourceId("<input>"))

  let watch = rp.watch_semantic(fn(_prev, snap, _changes) {
    if snap.diagnostics.is_empty() {
      @reactive.AnalysisDecision::Accept(snap.source.length())
    } else {
      @reactive.AnalysisDecision::Reject("bad")
    }
  })
  let state1 = watch.evaluate()
  let state2 = watch.evaluate()
  assert_eq(state1, state2)

  let d1 : @reactive.AnalysisDecision[Int32, String] = Accept(10)
  let d2 : @reactive.AnalysisDecision[Int32, String] = Accept(10)
  let d3 : @reactive.AnalysisDecision[Int32, String] = Reject("err")
  assert_eq(d1, d2)
  assert_not_eq(d1, d3)
  assert_eq(@debug.to_string(d1).contains("Accept"), true)
  assert_eq(@debug.to_string(state1).contains("Current"), true)
}
