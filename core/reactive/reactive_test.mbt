///|
using @quickcheck {
  check,
  int_range,
  elements,
  frequency,
  pure,
  trait Arbitrary,
  trait Shrink,
}

///|
using @text_change {type ChangeSet}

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
impl @loom.TokenKinds for RToken with fn eof() {
  Eof
}

///|
impl @loom.TokenKinds for RToken with fn error() {
  Err
}

///|
enum RKind {
  Root
  WordNode
  WsTok
  ErrKind
}

///|
impl @seam.ToRawKind for RKind with fn to_raw(self) {
  @seam.RawKind(
    match self {
      Root => 10
      WordNode => 11
      WsTok => 12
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
impl @loom.SyntaxKinds for RKind with fn trivia_kinds() {
  [WsTok]
}

///|
fn r_token_kind(tok : RToken) -> RKind {
  match tok {
    Word => WordNode
    Ws => WsTok
    Err | Eof => ErrKind
  }
}

///|
fn step_word(cur : @loom.LexCursor) -> @loom.LexStep[RToken] {
  let c = cur.at(0).to_uint16()
  if c == ' ' || c == '\n' {
    return Token(Ws, len=cur.skip_while(1, ch => ch == ' ' || ch == '\n'))
  }
  if (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') {
    return Token(
      Word,
      len=cur.skip_while(1, ch => {
        (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')
      }),
    )
  }
  UnexpectedChar(message="invalid char")
}

///|
fn parse_words(ctx : @loom.SyntaxContext[RToken, RKind, Unit, Unit]) -> Unit {
  while !ctx.at_eof() {
    if ctx.at(Word) {
      let _ = ctx.node(WordNode, () => ctx.bump())
    } else {
      ctx.error_at_current("expected word")
      ctx.bump_as_error()
    }
  }
}

///|
let word_lang : @loom.Language[RToken, RKind] = @loom.Language(
  lexer=@loom.Lexer::stateless(step_word),
  token_kind=r_token_kind,
  parse=parse_words,
  reuse_threshold=2,
)

///|
/// The parser a `reentrant_lang` lexer edits when it meets `!`.
let reentrant_target : Ref[@loom_reactive.Parser?] = Ref(None)

///|
/// Lexes words like `word_lang`, but re-enters `reentrant_target` on `!`.
let reentrant_lang : @loom.Language[RToken, RKind] = @loom.Language(
  lexer=@loom.Lexer::stateless(cur => {
    if cur.at(0) == '!' && reentrant_target.val is Some(parser) {
      parser.replace_source("a")
    }
    step_word(cur)
  }),
  token_kind=r_token_kind,
  parse=parse_words,
  reuse_threshold=2,
)

///|
#derive(Eq, Debug)
enum ImmutableWordAst {
  Doc(ReadOnlyArray[ImmutableWordAst])
  WordLeaf(String)
}

///|
let reactive_vocab : Array[String] = [
  "alpha", "beta", "gamma", "delta", "moonbit", "loom",
]

///|
fn gen_initial_words() -> @quickcheck.Generator[Array[String]] {
  int_range(2, 5, inclusive=true).flat_map(n => {
    elements(reactive_vocab).array_with_size(n)
  })
}

///|
#derive(Debug)
priv enum AstStep {
  InsertTrivia(Int32)
  AppendWord(String)
  ReplaceIdentical
}

///|
impl Shrink for AstStep

///|
#derive(Debug)
priv struct AstTrace {
  words : Array[String]
  steps : Array[AstStep]
}

///|
impl Arbitrary for AstTrace with fn arbitrary(size, rs) {
  let step_gen = frequency([
    (2U, int_range(1, 4, inclusive=true).map(n => AstStep::InsertTrivia(n))),
    (2U, elements(reactive_vocab).map(w => AstStep::AppendWord(w))),
    (1U, pure(AstStep::ReplaceIdentical)),
  ])
  let steps_gen = int_range(2, 5, inclusive=true).flat_map(n => {
    step_gen.array_with_size(n)
  })
  gen_initial_words()
  .zip_with(steps_gen, (words, steps) => AstTrace::{ words, steps, })
  .run(size, rs)
}

///|
impl Shrink for AstTrace with fn shrink(self) {
  let shrink_steps = Shrink::shrink(self.steps)
    .filter(steps => !steps.is_empty())
    .map(steps => { ..self, steps, })
  let shrink_words = Shrink::shrink(self.words)
    .filter(words => words.length() >= 2)
    .map(words => { ..self, words, })
  shrink_steps.concat(shrink_words)
}

///|
#derive(Debug)
priv enum WatchStep {
  InjectError(String)
  ClearErrors(String)
  AppendWord(String)
}

///|
impl Shrink for WatchStep

///|
#derive(Debug)
priv struct WatchTrace {
  words : Array[String]
  steps : Array[WatchStep]
}

///|
impl Arbitrary for WatchTrace with fn arbitrary(size, rs) {
  let step_gen = frequency([
    (2U, elements([" 123", " @@@", " 9"]).map(e => WatchStep::InjectError(e))),
    (2U, elements(reactive_vocab).map(w => WatchStep::ClearErrors(w))),
    (2U, elements(reactive_vocab).map(w => WatchStep::AppendWord(w))),
  ])
  let steps_gen = int_range(2, 5, inclusive=true).flat_map(n => {
    step_gen.array_with_size(n)
  })
  gen_initial_words()
  .zip_with(steps_gen, (words, steps) => WatchTrace::{ words, steps, })
  .run(size, rs)
}

///|
impl Shrink for WatchTrace with fn shrink(self) {
  let shrink_steps = Shrink::shrink(self.steps)
    .filter(steps => !steps.is_empty())
    .map(steps => { ..self, steps, })
  let shrink_words = Shrink::shrink(self.words)
    .filter(words => words.length() >= 2)
    .map(words => { ..self, words, })
  shrink_steps.concat(shrink_words)
}

///|
fn fold_word_ast(node : @seam.CstNode) -> ImmutableWordAst {
  if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
    WordLeaf(node.text())
  } else {
    Doc(ReadOnlyArray::from_iter(node.children().map(fold_word_ast)))
  }
}

///|
test "property: Parser derive_ast matches full fold, backdates trivia edits, and skips identical replace_source" {
  let id = @diagnostic.SourceId("reactive-prop.txt")
  check(
    (trace : AstTrace) => {
      let src0 = trace.words.join(" ")
      let rp = @loom_reactive.Parser(src0, word_lang, source_id=id)
      let mut fold_root_calls = 0
      let mut fold_word_calls = 0
      let ast : @cells.Derived[ImmutableWordAst] = rp.derive_ast(fn(
        node,
        recurse,
      ) {
        if node.kind() == @seam.ToRawKind::to_raw(Root) {
          fold_root_calls += 1
        }
        if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
          fold_word_calls += 1
          WordLeaf(node.text())
        } else {
          Doc(ReadOnlyArray::from_iter(node.children().map(recurse)))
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
      guard ast.read_or_abort() ==
        fold_word_ast(
          word_lang.parse_once(src0, source_id=id).syntax.cst_node(),
        ) else {
        return false
      }
      for step in trace.steps {
        let cur = rp.source().read_or_abort()
        match step {
          InsertTrivia(spaces) => {
            let words_before = fold_word_calls
            let runs_before = downstream_runs
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: 0, end: 0, text: String::make(spaces, ' '), },
            ])
            rp.apply_changes(cs)
            let _ = summary.read_or_abort()
            guard fold_word_calls == words_before &&
              downstream_runs == runs_before else {
              return false
            }
          }
          AppendWord(w) => {
            let words_before = fold_word_calls
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: " \{w}", },
            ])
            rp.apply_changes(cs)
            let _ = summary.read_or_abort()
            // Existing words must stay cached in CstFold; at most the single appended word is folded.
            guard fold_word_calls <= words_before + 1 else { return false }
          }
          ReplaceIdentical => {
            let root_before = fold_root_calls
            let words_before = fold_word_calls
            let runs_before = downstream_runs
            rp.replace_source(cur)
            let _ = summary.read_or_abort()
            guard fold_root_calls == root_before &&
              fold_word_calls == words_before &&
              downstream_runs == runs_before else {
              return false
            }
          }
        }
        let cur_after = rp.source().read_or_abort()
        let expected = fold_word_ast(
          word_lang.parse_once(cur_after, source_id=id).syntax.cst_node(),
        )
        guard ast.read_or_abort() == expected else { return false }
      }
      true
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
test "property: LastGood retains the last accepted model across valid and invalid edit transitions" {
  let id = @diagnostic.SourceId("watch-prop.txt")
  check(
    (trace : WatchTrace) => {
      let src0 = trace.words.join(" ")
      let rp = @loom_reactive.Parser(src0, word_lang, source_id=id)
      let watch = rp.keep_last_good(candidate => {
        // Every edit in this trace goes through apply_changes and the trace
        // stays far below the history bound, so recorded edits must always be
        // available and must replay the last accepted source onto this one.
        guard candidate.edits is Recorded(steps) else {
          return Reject("history lost")
        }
        let base = match candidate.last_accepted {
          Some(accepted) => accepted.snapshot.source
          None => candidate.source
        }
        let applied = Some(
          steps.iter().fold(init=base, (text, step) => step.apply(text)),
        ) catch {
          _ => None
        }
        if applied != Some(candidate.source) {
          return Reject("invalid transition")
        }
        if !candidate.diagnostics.is_empty() {
          return Reject("has syntax errors")
        }
        Accept(candidate.syntax.children().count())
      })
      let mut last_good_count = trace.words.length()
      guard watch.state() is Accepted(accepted) &&
        accepted.model == last_good_count else {
        return false
      }
      let mut currently_invalid = false
      for step in trace.steps {
        let cur = rp.source().read_or_abort()
        match step {
          InjectError(bad) => {
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: bad, },
            ])
            rp.apply_changes(cs)
            currently_invalid = true
            guard watch.state() is Rejected(reason~, last_accepted~, ..) &&
              reason == "has syntax errors" &&
              last_accepted.map(accepted => accepted.model) ==
              Some(last_good_count) else {
              return false
            }
          }
          ClearErrors(w) => {
            let clean = "\{trace.words.join(" ")} \{w}"
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: 0, end: cur.length(), text: clean, },
            ])
            rp.apply_changes(cs)
            last_good_count = trace.words.length() + 1
            currently_invalid = false
            guard watch.state() is Accepted(accepted) &&
              accepted.model == last_good_count else {
              return false
            }
          }
          AppendWord(w) => {
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: " \{w}", },
            ])
            rp.apply_changes(cs)
            if currently_invalid {
              guard watch.state() is Rejected(reason~, last_accepted~, ..) &&
                reason == "has syntax errors" &&
                last_accepted.map(accepted => accepted.model) ==
                Some(last_good_count) else {
                return false
              }
            } else {
              last_good_count += 1
              guard watch.state() is Accepted(accepted) &&
                accepted.model == last_good_count else {
                return false
              }
            }
          }
        }
      }
      true
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
test "Parser defaults source_id and derives Eq/Debug on last-good types" {
  let rp = @loom_reactive.Parser("alpha beta", word_lang)
  assert_eq(rp.source_id(), @diagnostic.SourceId("<input>"))

  let watch = rp.keep_last_good(candidate => {
    if candidate.diagnostics.is_empty() {
      Accept(candidate.source.length())
    } else {
      Reject("bad")
    }
  })
  let state1 = watch.state()
  let state2 = watch.state()
  assert_eq(state1, state2)

  let d1 : @loom_reactive.Verdict[Int32, String] = Accept(10)
  let d2 : @loom_reactive.Verdict[Int32, String] = Accept(10)
  let d3 : @loom_reactive.Verdict[Int32, String] = Reject("err")
  assert_eq(d1, d2)
  assert_not_eq(d1, d3)
  assert_eq(@debug.to_string(d1).contains("Accept"), true)
  assert_eq(@debug.to_string(state1).contains("Accepted"), true)
}

///|
test "LastGood passes recorded edits across rejected candidates" {
  let rp = @loom_reactive.Parser("alpha beta gamma", word_lang)
  let mut observed : @loom_reactive.EditHistory = Lost
  let watch = rp.keep_last_good(candidate => {
    observed = candidate.edits
    if !candidate.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    Accept(candidate.syntax.children().count())
  })
  assert_true(watch.state() is Accepted(_))
  assert_true(observed is Recorded([]))

  // Edit 1 (rejected): introduce syntax error at start.
  let s1 = @text_change.ChangeSet::replace(
    old_length=16,
    start=0,
    end=5,
    text="123",
  )
  rp.apply_changes(s1)
  assert_true(watch.state() is Rejected(..))

  // Edit 2 (still rejected): independent edit at end ("gamma" -> "delta").
  let s2 = @text_change.ChangeSet::replace(
    old_length=14,
    start=9,
    end=14,
    text="delta",
  )
  rp.apply_changes(s2)
  assert_true(watch.state() is Rejected(..))

  // Edit 3 (recovers): fix start ("123" -> "omega").
  let s3 = @text_change.ChangeSet::replace(
    old_length=14,
    start=0,
    end=3,
    text="omega",
  )
  rp.apply_changes(s3)
  assert_true(watch.state() is Accepted(_))
  // The recovering evaluation sees every step since the last acceptance, in
  // order, rather than one collapsed replacement covering " beta ".
  guard observed is Recorded(steps) else { fail("expected recorded edits") }
  assert_eq(steps.to_owned(), [s1, s2, s3])

  // After acceptance the next evaluation is relative to the new baseline.
  let s4 = @text_change.ChangeSet::replace(
    old_length=16,
    start=16,
    end=16,
    text=" zeta",
  )
  rp.apply_changes(s4)
  assert_true(watch.state() is Accepted(_))
  guard observed is Recorded(steps) else { fail("expected recorded edits") }
  assert_eq(steps.to_owned(), [s4])

  // replace_source discards history, which the callback sees directly.
  rp.replace_source("alpha")
  assert_true(watch.state() is Accepted(_))
  assert_true(observed is Lost)
}

///|
test "Parser::edits_between returns recorded edits and Lost after replace_source" {
  let rp = @loom_reactive.Parser("x a", word_lang)
  let snap0 = rp.snapshot()
  let _ = rp.keep_last_good(candidate => {
    if candidate.diagnostics.is_empty() {
      Accept(candidate.source.length())
    } else {
      Reject("err")
    }
  })
  let s1 = ChangeSet::without_source(old_length=3, edits=[
    { start: 2, end: 3, text: "1", },
  ])
  let s2 = ChangeSet::without_source(old_length=3, edits=[
    { start: 0, end: 2, text: "", },
  ])
  let s3 = ChangeSet::without_source(old_length=1, edits=[
    { start: 0, end: 1, text: "a", },
  ])
  rp.apply_changes(s1)
  rp.apply_changes(s2)
  rp.apply_changes(s3)
  let snap3 = rp.snapshot()
  guard rp.edits_between(from=snap0, to=snap3) is Recorded(edits) else {
    fail("expected recorded edits")
  }
  assert_eq(edits.to_owned(), [s1, s2, s3])
  rp.replace_source("a")
  let snap4 = rp.snapshot()
  assert_true(rp.edits_between(from=snap0, to=snap4) is Lost)
}

///|
test "Parser::edits_between reports Lost for snapshots from another document" {
  let rp = @loom_reactive.Parser(
    "x a",
    word_lang,
    source_id=@diagnostic.SourceId("history-a.txt"),
  )
  let other = @loom_reactive.Parser(
    "x a",
    word_lang,
    source_id=@diagnostic.SourceId("history-b.txt"),
  )
  let foreign = other.snapshot()
  let own = rp.snapshot()
  // Same revision, same text: only the source identity tells them apart.
  assert_eq(foreign.revision, own.revision)
  assert_true(rp.edits_between(from=own, to=own) is Recorded([]))
  assert_true(rp.edits_between(from=foreign, to=own) is Lost)
  assert_true(rp.edits_between(from=own, to=foreign) is Lost)
  assert_true(rp.edits_between(from=foreign, to=foreign) is Lost)
}

///|
test "Parser::edits_between reports Lost for another parser sharing the same SourceId" {
  let shared_id = @diagnostic.SourceId("shared.txt")
  let rp = @loom_reactive.Parser("x a", word_lang, source_id=shared_id)
  let other = @loom_reactive.Parser("x a", word_lang, source_id=shared_id)
  let once = word_lang.parse_once("x a", source_id=shared_id)
  let own = rp.snapshot()
  let foreign = other.snapshot()
  assert_eq(own.source_id, foreign.source_id)
  assert_eq(own.revision, foreign.revision)
  assert_true(rp.edits_between(from=own, to=own) is Recorded([]))
  assert_true(rp.edits_between(from=foreign, to=own) is Lost)
  assert_true(rp.edits_between(from=own, to=foreign) is Lost)
  assert_true(rp.edits_between(from=once, to=own) is Lost)
  assert_true(rp.edits_between(from=own, to=once) is Lost)
}

///|
test "Parser built-in derived cells recover uniformly after Runtime::gc()" {
  let rp = @loom_reactive.Parser("x a", word_lang)
  assert_eq(rp.source().read_or_abort(), "x a")
  assert_eq(rp.state().read_or_abort().source, "x a")
  assert_eq(rp.syntax_tree().read_or_abort().text(), "x a")
  assert_true(rp.diagnostics().read_or_abort().is_empty())

  rp.runtime().gc()
  rp.replace_source("y b")

  assert_eq(rp.source().read_or_abort(), "y b")
  assert_eq(rp.state().read_or_abort().source, "y b")
  assert_eq(rp.syntax_tree().read_or_abort().text(), "y b")
  assert_true(rp.diagnostics().read_or_abort().is_empty())
}

///|
test "LastGood reports Lost once the edits since the last acceptance exceed KeepRecent(256)" {
  let run = (rejected_steps : Int32) => {
    let rp = @loom_reactive.Parser("a", word_lang, edit_history=KeepRecent(256))
    let mut observed : @loom_reactive.EditHistory = Lost
    let watch = rp.keep_last_good(candidate => {
      observed = candidate.edits
      if candidate.diagnostics.is_empty() {
        Accept(())
      } else {
        Reject("syntax error")
      }
    })
    assert_true(watch.state() is Accepted(_))
    // "a" -> "a1" -> "a11" -> ...: each step stays rejected.
    for i in 0..<rejected_steps {
      rp.apply_changes(
        ChangeSet::without_source(old_length=1 + i, edits=[
          { start: 1 + i, end: 1 + i, text: "1", },
        ]),
      )
      assert_true(watch.state() is Rejected(..))
    }
    // Recover by deleting the digits.
    rp.apply_changes(
      ChangeSet::without_source(old_length=1 + rejected_steps, edits=[
        { start: 1, end: 1 + rejected_steps, text: "", },
      ]),
    )
    assert_true(watch.state() is Accepted(_))
    observed
  }
  // 255 rejected edits + 1 recovering edit fit in the 256-edit buffer.
  guard run(255) is Recorded(steps) else { fail("expected recorded edits") }
  assert_eq(steps.length(), 256)
  // One more evicts the edit that left the accepted snapshot.
  assert_true(run(256) is Lost)
}

///|
/// A `ChangeSet` that appends `text` to a source of `length` code units.
fn append_edit(length : Int32, text : String) -> ChangeSet {
  try! ChangeSet::without_source(old_length=length, edits=[
    { start: length, end: length, text, },
  ])
}

///|
/// Append `text` to the parser's current source.
fn append(rp : @loom_reactive.Parser, text : String) -> Unit raise {
  rp.apply_changes(append_edit(rp.snapshot().source.length(), text))
}

///|
/// Accept the source text when it parses as words; reject it otherwise.
fn accept_words(
  candidate : @loom_reactive.Candidate[String],
) -> @loom_reactive.Verdict[String, String] {
  if candidate.diagnostics.is_empty() {
    Accept(candidate.source)
  } else {
    Reject("syntax error")
  }
}

///|
fn[Model, Reason] analyzed_revision(
  state : @loom_reactive.ModelState[Model, Reason],
) -> Int32 {
  match state {
    Accepted(accepted) => accepted.snapshot.revision
    Rejected(snapshot~, ..) => snapshot.revision
  }
}

///|
test "LastGood analyzes once on attach and once per edit, never on reads" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let mut analyses = 0
  let watch = rp.keep_last_good(candidate => {
    analyses += 1
    accept_words(candidate)
  })
  assert_eq(analyses, 1)
  ignore(watch.state())
  ignore(watch.state())
  assert_eq(analyses, 1)
  // An empty edit and an identical replacement are still edits.
  rp.apply_changes(ChangeSet::without_source(old_length=1, edits=[]))
  assert_eq(analyses, 2)
  rp.replace_source("a")
  assert_eq(analyses, 3)
  // A source mismatch changes nothing and leaves the parser usable.
  let mismatched = try {
    rp.apply_changes(append_edit(5, "b"))
    false
  } catch {
    _ => true
  }
  assert_true(mismatched)
  assert_eq(analyses, 3)
  append(rp, " b")
  assert_eq(analyses, 4)
  guard watch.state() is Accepted(accepted) else { fail("expected Accepted") }
  assert_eq(accepted.model, "a b")
}

///|
test "LastGood keeps recorded edits across more than 256 accepted edits without reads" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let seen : Array[@loom_reactive.Candidate[String]] = []
  let watch = rp.keep_last_good(candidate => {
    seen.push(candidate)
    accept_words(candidate)
  })
  let first = rp.snapshot()
  let applied : Array[ChangeSet] = []
  let snapshots = [first]
  for _ in 0..<300 {
    let edit = append_edit(rp.snapshot().source.length(), " a")
    rp.apply_changes(edit)
    applied.push(edit)
    snapshots.push(rp.snapshot())
  }
  // One initial analysis, then one per edit, each relative to the previous
  // acceptance by exactly the edit that was applied, and replayable from it.
  assert_eq(seen.length(), 301)
  assert_true(seen[0].edits is Recorded([]) && seen[0].last_accepted is None)
  for i in 1..<seen.length() {
    let candidate = seen[i]
    guard candidate.edits is Recorded(edits) else {
      fail("edit \{i} lost its history")
    }
    assert_eq(edits.to_owned(), [applied[i - 1]])
    guard candidate.last_accepted is Some(previous) else {
      fail("edit \{i} has no previous acceptance")
    }
    assert_eq(edits[0].apply(previous.snapshot.source), candidate.source)
  }
  assert_true(watch.state() is Accepted(_))
  // A direct query across all 300 edits reaches past the bound...
  assert_true(rp.edits_between(from=first, to=snapshots[300]) is Lost)
  // ...while the most recent 256 edits are still recorded.
  guard rp.edits_between(from=snapshots[44], to=snapshots[300])
    is Recorded(suffix) else {
    fail("expected the last 256 edits to be recorded")
  }
  assert_eq(suffix.to_owned(), applied[44:].to_owned())
}

///|
test "LastGood handles settle independently and a newcomer does not reset history" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let order : Array[String] = []
  let mut words_edits : @loom_reactive.EditHistory = Lost
  let words = rp.keep_last_good(candidate => {
    order.push("words")
    words_edits = candidate.edits
    accept_words(candidate)
  })
  append(rp, "1") // "a1": rejected by `words`
  order.clear()
  let mut revisions_edits : @loom_reactive.EditHistory = Lost
  let revisions : @loom_reactive.LastGood[Int32, Unit] = rp.keep_last_good(candidate => {
    order.push("revisions")
    revisions_edits = candidate.edits
    Accept(candidate.source.length())
  })
  // Attaching analyzes only the newcomer, from an empty history.
  assert_eq(order, ["revisions"])
  assert_true(revisions_edits is Recorded([]))
  assert_true(words.state() is Rejected(..))
  // Recovery: `words` still sees both edits since its acceptance.
  order.clear()
  let recovery = try! ChangeSet::without_source(old_length=2, edits=[
    { start: 1, end: 2, text: "", },
  ])
  rp.apply_changes(recovery)
  assert_eq(order, ["words", "revisions"])
  guard words_edits is Recorded(edits) else { fail("expected recorded edits") }
  assert_eq(edits.length(), 2)
  guard revisions_edits is Recorded(edits) else {
    fail("expected recorded edits")
  }
  assert_eq(edits.to_owned(), [recovery])
  assert_true(words.state() is Accepted(_))
  // A rejected replacement loses history until the next acceptance.
  rp.replace_source("a1")
  assert_true(words.state() is Rejected(..))
  assert_true(words_edits is Lost)
  append(rp, "1")
  assert_true(words_edits is Lost)
  rp.replace_source("a")
  assert_true(words.state() is Accepted(_))
  assert_true(words_edits is Lost)
  let next = append_edit(1, " b")
  rp.apply_changes(next)
  guard words_edits is Recorded(edits) else { fail("expected recorded edits") }
  assert_eq(edits.to_owned(), [next])
  ignore(revisions.state())
}

///|
test "LastGood::detach freezes state and the last detach stops recording" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let mut first_runs = 0
  let mut middle_runs = 0
  let mut last_runs = 0
  let first = rp.keep_last_good(candidate => {
    first_runs += 1
    accept_words(candidate)
  })
  let middle = rp.keep_last_good(candidate => {
    middle_runs += 1
    accept_words(candidate)
  })
  let last = rp.keep_last_good(candidate => {
    last_runs += 1
    accept_words(candidate)
  })
  append(rp, "1") // rejected by all three
  middle.detach()
  let middle_frozen = middle.state()
  assert_true(middle_frozen is Rejected(..))
  rp.replace_source("a")
  assert_eq((first_runs, middle_runs, last_runs), (3, 2, 3))
  assert_eq(middle.state(), middle_frozen)
  let recorded_from = rp.snapshot()
  append(rp, " z")
  let recorded_to = rp.snapshot()
  assert_true(
    rp.edits_between(from=recorded_from, to=recorded_to) is Recorded([_]),
  )
  first.detach()
  last.detach()
  last.detach() // detaching twice is harmless
  let first_frozen = first.state()
  assert_true(first_frozen is Accepted(_))
  // The last detach discards what was recorded...
  assert_true(rp.edits_between(from=recorded_from, to=recorded_to) is Lost)
  // ...and with no handle attached, edits run no analysis and are not
  // recorded, even without a replacement in between.
  let unrecorded_from = rp.snapshot()
  append(rp, " b")
  assert_true(rp.edits_between(from=unrecorded_from, to=rp.snapshot()) is Lost)
  rp.replace_source("a b c")
  append(rp, " d")
  assert_eq((first_runs, middle_runs, last_runs), (4, 2, 4))
  assert_eq(first.state(), first_frozen)
  // Re-attaching records only new history.
  let before_reattach = rp.snapshot()
  let mut seen : @loom_reactive.EditHistory = Lost
  let _ = rp.keep_last_good(candidate => {
    seen = candidate.edits
    accept_words(candidate)
  })
  assert_true(seen is Recorded([]))
  let edit = append_edit(rp.snapshot().source.length(), " e")
  rp.apply_changes(edit)
  guard seen is Recorded(edits) else { fail("expected recorded edits") }
  assert_eq(edits.to_owned(), [edit])
  assert_true(
    rp.edits_between(from=unrecorded_from, to=before_reattach) is Lost,
  )
}

///|
test "LastGood state is complete before reactive listeners run" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let candidates : Array[String] = []
  let watch = rp.keep_last_good(candidate => {
    candidates.push(candidate.source)
    accept_words(candidate)
  })
  let mut first_revision_seen_by_second : Int32 = -1
  let sibling = rp.keep_last_good(candidate => {
    // `watch` was analyzed first, but its new state is not published until
    // every handle has been analyzed.
    first_revision_seen_by_second = analyzed_revision(watch.state())
    accept_words(candidate)
  })
  let observed : Array[(Int32, Int32, Int32, Bool)] = []
  ignore(
    rp
    .runtime()
    .add_on_change_listener(() => {
      observed.push(
        (
          rp.snapshot().revision,
          analyzed_revision(watch.state()),
          analyzed_revision(sibling.state()),
          watch.state() is Accepted(_),
        ),
      )
    }),
  )
  let before = rp.snapshot().revision
  append(rp, " b")
  assert_eq(first_revision_seen_by_second, before)
  append(rp, "1")
  assert_eq(observed, [
    (before + 1, before + 1, before + 1, true),
    (before + 2, before + 2, before + 2, false),
  ])
  // Inside a caller-owned batch, analyzers judge each candidate snapshot even
  // though the reactive views only commit at the end.
  rp
  .runtime()
  .batch(() => {
    append(rp, "1")
    assert_eq(candidates.last(), Some("a b11"))
    rp.replace_source("x y")
    assert_eq(candidates.last(), Some("x y"))
  })
  guard watch.state() is Accepted(accepted) else { fail("expected Accepted") }
  assert_eq(accepted.model, "x y")
  assert_eq(rp.state().read_or_abort().source, "x y")
}

///|
test "LastGood analyzers may read their parser and edit an independent one" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let other = @loom_reactive.Parser("z", word_lang)
  let mut current_during_analysis = ""
  let _ = rp.keep_last_good(candidate => {
    current_during_analysis = rp.snapshot().source
    try! append(other, " z")
    accept_words(candidate)
  })
  append(rp, " b")
  assert_eq(current_during_analysis, "a b")
  assert_eq(other.snapshot().source, "z z z")
}

///|
test "panic LastGood analyzer editing its own parser aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let _ = rp.keep_last_good(candidate => {
    if candidate.source == "a b" {
      try! append(rp, " c")
    }
    accept_words(candidate)
  })
  try! append(rp, " b")
}

///|
test "panic LastGood analyzer replacing its own parser's source aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let _ = rp.keep_last_good(candidate => {
    if candidate.source == "a b" {
      rp.replace_source("c")
    }
    accept_words(candidate)
  })
  try! append(rp, " b")
}

///|
test "panic LastGood analyzer editing its parser during the initial analysis aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let _ = rp.keep_last_good(candidate => {
    rp.replace_source("b")
    accept_words(candidate)
  })
}

///|
test "panic LastGood analyzer attaching to its own parser aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let _ = rp.keep_last_good(candidate => {
    if candidate.source == "a b" {
      ignore(rp.keep_last_good(accept_words))
    }
    accept_words(candidate)
  })
  try! append(rp, " b")
}

///|
test "panic LastGood analyzer detaching itself aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let self_ref : Ref[@loom_reactive.LastGood[String, String]?] = Ref(None)
  let watch = rp.keep_last_good(candidate => {
    if self_ref.val is Some(watch) {
      watch.detach()
    }
    accept_words(candidate)
  })
  self_ref.val = Some(watch)
  try! append(rp, " b")
}

///|
test "panic LastGood analyzer detaching a sibling aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let sibling_ref : Ref[@loom_reactive.LastGood[String, String]?] = Ref(None)
  let _ = rp.keep_last_good(candidate => {
    if sibling_ref.val is Some(sibling) {
      sibling.detach()
    }
    accept_words(candidate)
  })
  sibling_ref.val = Some(rp.keep_last_good(accept_words))
  try! append(rp, " b")
}

///|
test "panic reactive listener editing the settling parser aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let _ = rp.keep_last_good(accept_words)
  let mut edited = false
  ignore(
    rp
    .runtime()
    .add_on_change_listener(() => {
      if !edited {
        edited = true
        rp.replace_source("c")
      }
    }),
  )
  try! append(rp, " b")
}

///|
test "Parser::edits_between covers interior, reversed and retained ranges" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let mut captured : @loom_reactive.EditHistory = Lost
  let _ = rp.keep_last_good(candidate => {
    captured = candidate.edits
    accept_words(candidate)
  })
  let snapshots = [rp.snapshot()]
  let applied : Array[ChangeSet] = []
  for word in [" b", " c", " d"] {
    let edit = append_edit(rp.snapshot().source.length(), word)
    rp.apply_changes(edit)
    applied.push(edit)
    snapshots.push(rp.snapshot())
  }
  // A strict interior range.
  guard rp.edits_between(from=snapshots[1], to=snapshots[2]) is Recorded(edits) else {
    fail("expected recorded edits")
  }
  assert_eq(edits.to_owned(), [applied[1]])
  // Reversed endpoints are not a history.
  assert_true(rp.edits_between(from=snapshots[2], to=snapshots[1]) is Lost)
  // A history handed out earlier survives the log being reset.
  guard captured is Recorded(last_edits) else {
    fail("expected recorded edits")
  }
  rp.replace_source("e")
  assert_eq(last_edits.to_owned(), [applied[2]])
  assert_true(rp.edits_between(from=snapshots[1], to=snapshots[2]) is Lost)
}

///|
test "LastGood gives empty history while nothing has been accepted yet" {
  let rp = @loom_reactive.Parser("1", word_lang)
  let seen : Array[@loom_reactive.Candidate[String]] = []
  let watch = rp.keep_last_good(candidate => {
    seen.push(candidate)
    accept_words(candidate)
  })
  append(rp, "2")
  assert_true(watch.state() is Rejected(last_accepted=None, ..))
  assert_eq(seen.length(), 2)
  for candidate in seen {
    assert_true(candidate.last_accepted is None)
    assert_true(candidate.edits is Recorded([]))
  }
}

///|
test "panic lexer editing its own parser while it parses aborts" {
  let rp = @loom_reactive.Parser("a", reentrant_lang)
  reentrant_target.val = Some(rp)
  try! append(rp, "!")
}

///|
test "preview_changes isolates parser, LastGood state, edit log, and reactive observers" {
  let id = @diagnostic.SourceId("preview-isolation.txt")
  let rp = @loom_reactive.Parser("alpha beta", word_lang, source_id=id)
  let control = @loom_reactive.Parser("alpha beta", word_lang, source_id=id)
  let mut reactive_runs = 0
  let word_len = rp.view(
    syntax => {
      reactive_runs += 1
      syntax.text().length()
    },
    label="preview_observer",
  )
  assert_eq(word_len.value(), 10)
  assert_eq(reactive_runs, 1)

  let watch = rp.keep_last_good(accept_words)
  let control_watch = control.keep_last_good(accept_words)
  let snap0 = rp.snapshot()
  let state0 = watch.state()

  // Candidate A: valid edit
  let edit_a = ChangeSet::without_source(old_length=10, edits=[
    { start: 6, end: 10, text: "gamma", },
  ])
  // Candidate B: syntax error (digits)
  let edit_b = ChangeSet::without_source(old_length=10, edits=[
    { start: 6, end: 10, text: "123", },
  ])
  // Candidate C: disjoint multi-hunk edit
  let edit_c = ChangeSet::without_source(old_length=10, edits=[
    { start: 0, end: 5, text: "delta", },
    { start: 6, end: 10, text: "omega", },
  ])

  let preview_a1 = rp.draft_changes(edit_a)
  let preview_b = rp.draft_changes(edit_b)
  let preview_c = rp.draft_changes(edit_c)
  let preview_a2 = rp.draft_changes(edit_a)

  // Candidate results match fresh evaluation and are order/repeat independent.
  assert_eq(preview_a1.source, preview_a2.source)
  assert_eq(preview_a1.syntax, preview_a2.syntax)
  assert_eq(preview_a1.diagnostics, preview_a2.diagnostics)
  assert_eq(preview_a1.base_revision, snap0.revision)
  assert_eq(watch.evaluate(preview_a1), Accept("alpha gamma"))
  assert_eq(watch.evaluate(preview_a2), Accept("alpha gamma"))
  assert_true(watch.evaluate(preview_b) is Reject(_))
  assert_eq(watch.evaluate(preview_c), Accept("delta omega"))

  // Mismatched ChangeSet raises SourceMismatch without mutating state.
  let wrong = ChangeSet::without_source(old_length=1, edits=[
    { start: 0, end: 1, text: "z", },
  ])
  let mut saw_mismatch = false
  try {
    let _ = rp.draft_changes(wrong)
  } catch {
    @loom.SourceMismatch => saw_mismatch = true
  }
  assert_true(saw_mismatch)

  // Committed parser, LastGood state, edit history, and reactive observers are untouched.
  assert_eq(rp.snapshot(), snap0)
  assert_eq(watch.state(), state0)
  assert_eq(word_len.value(), 10)
  assert_eq(reactive_runs, 1)

  // Real edit after discarded previews matches control parser identically.
  let real_edit = ChangeSet::without_source(old_length=10, edits=[
    { start: 10, end: 10, text: " zeta", },
  ])
  rp.apply_changes(real_edit)
  control.apply_changes(real_edit)
  assert_eq(rp.snapshot(), control.snapshot())
  assert_eq(watch.state(), control_watch.state())
  assert_eq(word_len.value(), 15)
  assert_eq(reactive_runs, 2)
}

///|
test "LastGood::evaluate carries ordered edits from last_accepted across a Rejected state" {
  let rp = @loom_reactive.Parser("alpha beta", word_lang)
  let seen_edits : Array[@loom_reactive.EditHistory] = []
  let watch = rp.keep_last_good(candidate => {
    seen_edits.push(candidate.edits)
    accept_words(candidate)
  })
  // Break syntax -> Rejected while retaining "alpha beta" as last_accepted.
  let break_edit = ChangeSet::without_source(old_length=10, edits=[
    { start: 6, end: 10, text: "123", },
  ])
  rp.apply_changes(break_edit)
  assert_true(watch.state() is Rejected(..))
  let committed_before = rp.snapshot()
  let state_before = watch.state()

  // Preview a recovery edit -> analyzer receives [break_edit, fix_edit] in order.
  let fix_edit = ChangeSet::without_source(old_length=9, edits=[
    { start: 6, end: 9, text: "gamma", },
  ])
  let preview = rp.draft_changes(fix_edit)
  assert_eq(watch.evaluate(preview), Accept("alpha gamma"))
  assert_eq(
    seen_edits[seen_edits.length() - 1],
    Recorded([break_edit, fix_edit][:]),
  )

  // Committed state remains Rejected and edit_log did not record fix_edit.
  assert_eq(rp.snapshot(), committed_before)
  assert_eq(watch.state(), state_before)
}

///|
test "one Preview can be evaluated across multiple LastGood handles with distinct baselines" {
  let rp = @loom_reactive.Parser("alpha", word_lang)
  let mut words_edits : @loom_reactive.EditHistory = Lost
  let words = rp.keep_last_good(candidate => {
    words_edits = candidate.edits
    accept_words(candidate)
  })
  // Reject on `words`, then attach a second handle that accepts any source length.
  let bad_edit = ChangeSet::without_source(old_length=5, edits=[
    { start: 5, end: 5, text: " 1", },
  ])
  rp.apply_changes(bad_edit)
  let mut lengths_edits : @loom_reactive.EditHistory = Lost
  let lengths : @loom_reactive.LastGood[Int32, Unit] = rp.keep_last_good(candidate => {
    lengths_edits = candidate.edits
    Accept(candidate.source.length())
  })

  // One preview evaluated by both handles: `words` sees [bad_edit, fix_edit],
  // while `lengths` (whose last_accepted is rev 1) sees only [fix_edit].
  let fix_edit = ChangeSet::without_source(old_length=7, edits=[
    { start: 6, end: 7, text: "beta", },
  ])
  let preview = rp.draft_changes(fix_edit)
  assert_eq(words.evaluate(preview), Accept("alpha beta"))
  assert_eq(lengths.evaluate(preview), Accept(10))
  assert_eq(words_edits, Recorded([bad_edit, fix_edit][:]))
  assert_eq(lengths_edits, Recorded([fix_edit][:]))
}

///|
test "LastGood::evaluate matches apply_changes at the KeepRecent(256) eviction boundary" {
  let rp = @loom_reactive.Parser("a", word_lang, edit_history=KeepRecent(256))
  let mut last_edits : @loom_reactive.EditHistory = Lost
  let watch = rp.keep_last_good(candidate => {
    last_edits = candidate.edits
    accept_words(candidate)
  })
  // Apply 255 rejected edits: 256th edit still fits in MAX_RECORDED_EDITS (256).
  for _ in 0..<255 {
    append(rp, "1")
  }
  let len_255 = rp.snapshot().source.length()
  let recovery_256 = ChangeSet::without_source(old_length=len_255, edits=[
    { start: 1, end: len_255, text: " b", },
  ])
  let preview_256 = rp.draft_changes(recovery_256)
  assert_eq(watch.evaluate(preview_256), Accept("a b"))
  guard last_edits is Recorded(edits_256) else {
    fail("expected 256th edit to remain recorded")
  }
  assert_eq(edits_256.length(), 256)

  // One more rejected edit fills the 256-entry log; the 257th edit evicts the first.
  append(rp, "1")
  let len_256 = rp.snapshot().source.length()
  let recovery_257 = ChangeSet::without_source(old_length=len_256, edits=[
    { start: 1, end: len_256, text: " b", },
  ])
  let preview_257 = rp.draft_changes(recovery_257)
  assert_eq(watch.evaluate(preview_257), Accept("a b"))
  assert_true(last_edits is Lost)

  // Committing that same 257th edit also reports Lost.
  rp.apply_changes(recovery_257)
  assert_true(last_edits is Lost)
}

///|
test "panic LastGood::evaluate after detach aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let watch = rp.keep_last_good(accept_words)
  let draft = try! rp.draft_changes(append_edit(1, " b"))
  watch.detach()
  let _ = try! watch.evaluate(draft)
}

///|
test "panic LastGood::evaluate with Draft from another Parser aborts" {
  let rp1 = @loom_reactive.Parser("a", word_lang)
  let rp2 = @loom_reactive.Parser("a", word_lang)
  let watch1 = rp1.keep_last_good(accept_words)
  let draft2 = try! rp2.draft_changes(append_edit(1, " b"))
  let _ = try! watch1.evaluate(draft2)
}

///|
test "LastGood::evaluate and Draft::commit raise StaleDraft after intervening edit, replace_source, or double-commit" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let watch = rp.keep_last_good(accept_words)

  // 1. Intervening apply_changes
  let d1 = rp.draft_changes(append_edit(1, " b"))
  assert_eq(d1.base_revision, 0)
  append(rp, " c")
  let mut err1 : (Int32, Int32)? = None
  try {
    let _ = watch.evaluate(d1)
  } catch {
    StaleDraft(base_revision~, current_revision~) =>
      err1 = Some((base_revision, current_revision))
  }
  assert_eq(err1, Some((0, 1)))
  let mut commit_err1 : (Int32, Int32)? = None
  d1.commit() catch {
    StaleDraft(base_revision~, current_revision~) =>
      commit_err1 = Some((base_revision, current_revision))
  }
  assert_eq(commit_err1, Some((0, 1)))

  // 2. Intervening replace_source
  let d2 = rp.draft_changes(append_edit(3, " d"))
  assert_eq(d2.base_revision, 1)
  rp.replace_source("x")
  let mut err2 : (Int32, Int32)? = None
  try {
    let _ = watch.evaluate(d2)
  } catch {
    StaleDraft(base_revision~, current_revision~) =>
      err2 = Some((base_revision, current_revision))
  }
  assert_eq(err2, Some((1, 2)))
  let mut commit_err2 : (Int32, Int32)? = None
  d2.commit() catch {
    StaleDraft(base_revision~, current_revision~) =>
      commit_err2 = Some((base_revision, current_revision))
  }
  assert_eq(commit_err2, Some((1, 2)))

  // 3. Double-commit (and evaluate after commit)
  let d3 = rp.draft_changes(append_edit(1, " y"))
  assert_eq(watch.evaluate(d3), Accept("x y"))
  d3.commit()
  assert_eq(rp.snapshot().source, "x y")
  let mut double_commit_err : (Int32, Int32)? = None
  d3.commit() catch {
    StaleDraft(base_revision~, current_revision~) =>
      double_commit_err = Some((base_revision, current_revision))
  }
  assert_eq(double_commit_err, Some((2, 3)))
  let mut eval_after_commit_err : (Int32, Int32)? = None
  try {
    let _ = watch.evaluate(d3)
  } catch {
    StaleDraft(base_revision~, current_revision~) =>
      eval_after_commit_err = Some((base_revision, current_revision))
  }
  assert_eq(eval_after_commit_err, Some((2, 3)))
}

///|
test "property: discarded preview_changes leave Parser and LastGood identical to a control parser" {
  let id = @diagnostic.SourceId("preview-prop.txt")
  check(
    (trace : WatchTrace) => {
      let src0 = trace.words.join(" ")
      let rp = @loom_reactive.Parser(src0, word_lang, source_id=id)
      let control = @loom_reactive.Parser(src0, word_lang, source_id=id)
      let watch = rp.keep_last_good(accept_words)
      let control_watch = control.keep_last_good(accept_words)
      for step in trace.steps {
        let cur = rp.snapshot().source
        let candidate_edit = match step {
          InjectError(bad) =>
            ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: bad, },
            ])
          ClearErrors(w) => {
            let clean = "\{trace.words.join(" ")} \{w}"
            ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: 0, end: cur.length(), text: clean, },
            ])
          }
          AppendWord(w) =>
            ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: " \{w}", },
            ])
        }
        // Preview and discard on `rp`, then verify committed state still matches `control`.
        let preview = rp.draft_changes(candidate_edit)
        let verdict = watch.evaluate(preview)
        guard preview.source == candidate_edit.apply(cur) else { return false }
        guard rp.snapshot() == control.snapshot() &&
          watch.state() == control_watch.state() else {
          return false
        }
        // Now commit the same edit on both parsers and compare against preview & control.
        rp.apply_changes(candidate_edit)
        control.apply_changes(candidate_edit)
        let committed = rp.snapshot()
        let verdict_matches = match (verdict, watch.state()) {
          (Accept(pm), Accepted(cm)) => pm == cm.model
          (Reject(pr), Rejected(reason=cr, ..)) => pr == cr
          _ => false
        }
        let preview_matches = preview.source == committed.source &&
          preview.syntax == committed.syntax &&
          preview.diagnostics == committed.diagnostics &&
          verdict_matches
        guard rp.snapshot() == control.snapshot() &&
          watch.state() == control_watch.state() &&
          preview_matches else {
          return false
        }
      }
      true
    },
    counterexample_context=trace => "src0=\{trace.words.join(" ")}",
  )
}

///|
priv struct NonEqModel {
  text : String
}

///|
test "LastGood::state() tracks edits reactively in downstream Derived" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let is_accepted = @incr.Derived(rp.runtime(), () => lg.state() is Accepted(_))
  let status_label = @incr.Derived(rp.runtime(), () => {
    match lg.state() {
      Accepted(accepted) => "ok:" + accepted.model
      Rejected(reason~, ..) => "err:" + reason
    }
  })

  assert_eq(is_accepted.read_or_abort(), true)
  assert_eq(status_label.read_or_abort(), "ok:a b")

  rp.replace_source("a !")
  assert_eq(is_accepted.read_or_abort(), false)
  assert_eq(status_label.read_or_abort(), "err:syntax error")

  rp.replace_source("a c")
  assert_eq(is_accepted.read_or_abort(), true)
  assert_eq(status_label.read_or_abort(), "ok:a c")
}

///|
test "LastGood::last_accepted() skips downstream recomputation on Reject edits without Eq" {
  let rp = @loom_reactive.Parser("!", word_lang)
  let lg = rp.keep_last_good(candidate => {
    if candidate.diagnostics.is_empty() {
      Accept({ text: candidate.source, })
    } else {
      Reject("bad")
    }
  })
  let mut runs = 0
  let rendered = @incr.Derived(rp.runtime(), () => {
    runs += 1
    match lg.last_accepted() {
      Some(accepted) => accepted.model.text
      None => "<none>"
    }
  })

  // Initial Reject -> None
  assert_eq(rendered.read_or_abort(), "<none>")
  assert_eq(runs, 1)

  // Reject -> Reject: last_accepted() does not invalidate downstream Derived
  rp.replace_source("!!")
  assert_eq(rendered.read_or_abort(), "<none>")
  assert_eq(runs, 1)

  // Reject -> Accept: recomputes
  rp.replace_source("alpha")
  assert_eq(rendered.read_or_abort(), "alpha")
  assert_eq(runs, 2)

  // Accept -> Reject -> Reject: still no recomputation
  rp.replace_source("alpha !")
  assert_eq(rendered.read_or_abort(), "alpha")
  assert_eq(runs, 2)
  rp.replace_source("alpha !!")
  assert_eq(rendered.read_or_abort(), "alpha")
  assert_eq(runs, 2)

  // Recover with a new Accept: recomputes once
  rp.replace_source("beta")
  assert_eq(rendered.read_or_abort(), "beta")
  assert_eq(runs, 3)
}

///|
test "LastGood::last_accepted() backdates downstream work on whitespace edits via projected Derived" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(candidate => {
    if !candidate.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let words = ReadOnlyArray::from_iter(
      candidate.syntax
      .tokens()
      .filter(token => token.text().trim() != "")
      .map(token => token.text()),
    )
    Accept(words)
  })
  let model = @incr.Derived(rp.runtime(), () => {
    lg.last_accepted().map(accepted => accepted.model)
  })
  let mut downstream_runs = 0
  let downstream = @incr.Derived(rp.runtime(), () => {
    downstream_runs += 1
    match model.read_or_abort() {
      Some(words) => words.length()
      None => 0
    }
  })

  assert_eq(downstream.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Whitespace-only edit: analyzer accepts equal model (["a", "b"]), so
  // projected Derived backdates and downstream does not re-run.
  rp.replace_source("a   b")
  assert_eq(downstream.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Repeated rejections: neither model nor downstream re-runs.
  rp.replace_source("a !")
  rp.replace_source("a !!")
  assert_eq(downstream.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)

  // Meaningful semantic edit: downstream re-runs once.
  rp.replace_source("a b c")
  assert_eq(downstream.read_or_abort(), 3)
  assert_eq(downstream_runs, 2)
}

///|
test "LastGood::detach() freezes reactive state(), last_accepted(), and snapshot() without aborting" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let mut state_runs = 0
  let mut accepted_runs = 0
  let state_derived = @incr.Derived(rp.runtime(), () => {
    state_runs += 1
    lg.state() is Accepted(_)
  })
  let accepted_derived = @incr.Derived(rp.runtime(), () => {
    accepted_runs += 1
    lg.last_accepted().map(a => a.model)
  })

  assert_eq(state_derived.read_or_abort(), true)
  assert_eq(accepted_derived.read_or_abort(), Some("a b"))
  assert_eq(state_runs, 1)
  assert_eq(accepted_runs, 1)

  let frozen_snapshot = lg.snapshot()
  lg.detach()

  rp.replace_source("!")
  rp.replace_source("x y z")

  // Frozen values remain readable without aborting and do not re-run.
  assert_eq(state_derived.read_or_abort(), true)
  assert_eq(accepted_derived.read_or_abort(), Some("a b"))
  assert_eq(lg.state(), frozen_snapshot)
  assert_eq(lg.snapshot(), frozen_snapshot)
  assert_eq(lg.last_accepted().map(a => a.model), Some("a b"))
  assert_eq(state_runs, 1)
  assert_eq(accepted_runs, 1)
}

///|
test "LastGood::snapshot() is safe from inside another runtime's Derived" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let other_rt = @incr.Runtime()
  let trigger = @incr.Input(other_rt, 0)
  let other_derived = @incr.Derived(other_rt, () => {
    ignore(trigger.get())
    match lg.snapshot() {
      Accepted(accepted) => accepted.model
      Rejected(..) => "rejected"
    }
  })

  assert_eq(other_derived.read_or_abort(), "a b")
  rp.replace_source("c d")
  trigger.set(1)
  assert_eq(other_derived.read_or_abort(), "c d")
}

///|
test "panic LastGood::state() aborts when read from another runtime's Derived" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => lg.state() is Accepted(_))
  ignore(other_derived.read_or_abort())
}

///|
test "panic LastGood::last_accepted() aborts when read from another runtime's Derived" {
  let rp = @loom_reactive.Parser("a b", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => {
    lg.last_accepted().map(a => a.model)
  })
  ignore(other_derived.read_or_abort())
}

///|
test "LastGood publishes state, last_accepted, and snapshot in a single batch commit" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg1 = rp.keep_last_good(accept_words)
  let lg2 = rp.keep_last_good(accept_words)
  let mut notifications = 0
  let snapshots_seen : Array[(String, String?, String?)] = []
  ignore(
    rp
    .runtime()
    .add_on_change_listener(() => {
      notifications += 1
      snapshots_seen.push(
        (
          rp.state().read_or_abort().source,
          lg1.last_accepted().map(a => a.model),
          lg2.last_accepted().map(a => a.model),
        ),
      )
    }),
  )

  append(rp, " b")
  assert_eq(notifications, 1)
  assert_eq(snapshots_seen, [("a b", Some("a b"), Some("a b"))])

  append(rp, "!")
  assert_eq(notifications, 2)
  assert_eq(snapshots_seen, [
    ("a b", Some("a b"), Some("a b")),
    ("a b!", Some("a b"), Some("a b")),
  ])
}

///|
test "LastGood::detach() allows Runtime::gc() to reclaim reactive gate cells" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let rt = rp.runtime()
  let before = @incr.Input(rt, 0).id()
  for _ in 0..<1000 {
    let handle = rp.keep_last_good(accept_words)
    ignore(handle.state())
    ignore(handle.last_accepted())
    handle.detach()
  }
  rt.gc()
  let after = @incr.Input(rt, 0).id()
  let mut live_cells = 0
  for i in (before.id + 1)..<after.id {
    if rt.cell_info({ ..before, id: i, }) is Some(_) {
      live_cells += 1
    }
  }
  assert_eq(live_cells, 0)
}

///|
test "LastGood recovers reactive gates after Runtime::gc() while still attached" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  ignore(lg.state())
  ignore(lg.last_accepted())

  // Unwatched gates are collected by gc(), then seamlessly recreated on next read.
  rp.runtime().gc()

  let is_accepted = @incr.Derived(rp.runtime(), () => lg.state() is Accepted(_))
  let model = @incr.Derived(rp.runtime(), () => {
    lg.last_accepted().map(a => a.model)
  })
  assert_eq(is_accepted.read_or_abort(), true)
  assert_eq(model.read_or_abort(), Some("a"))

  rp.replace_source("!")
  assert_eq(is_accepted.read_or_abort(), false)
  assert_eq(model.read_or_abort(), Some("a"))

  rp.replace_source("b")
  assert_eq(is_accepted.read_or_abort(), true)
  assert_eq(model.read_or_abort(), Some("b"))
}

///|
test "LastGood sibling sees preceding completed edit via snapshot() and batch-published state via state() inside an outer batch" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let first = rp.keep_last_good(accept_words)
  let via_state : @loom_reactive.LastGood[Int32, Unit] = rp.keep_last_good(_ => {
    Accept(analyzed_revision(first.state()))
  })
  let via_snapshot : @loom_reactive.LastGood[Int32, Unit] = rp.keep_last_good(_ => {
    Accept(analyzed_revision(first.snapshot()))
  })

  rp
  .runtime()
  .batch(() => {
    rp.replace_source("b")
    rp.replace_source("c")
  })

  assert_eq(analyzed_revision(first.state()), 2)
  guard via_state.state() is Accepted(from_state) else {
    fail("expected Accept")
  }
  guard via_snapshot.state() is Accepted(from_snapshot) else {
    fail("expected Accept")
  }
  // Inside an uncommitted outer batch, reactive `state()` stays at the
  // pre-batch revision (0), while `snapshot()` exposes the preceding settled
  // edit (1).
  assert_eq(from_state.model, 0)
  assert_eq(from_snapshot.model, 1)
}

///|
test "LastGood state() and last_accepted() stay atomic with parser.state() inside an outer batch" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let read_revisions = () => {
    let snap_rev = rp.state().read_or_abort().revision
    let state_rev = analyzed_revision(lg.state())
    let accepted_rev = match lg.last_accepted() {
      Some(accepted) => accepted.snapshot.revision
      None => -1
    }
    (snap_rev, state_rev, accepted_rev)
  }

  let cached = @incr.Derived(rp.runtime(), () => read_revisions())
  assert_eq(cached.read_or_abort(), (0, 0, 0))

  let mut cached_in_batch = (-1, -1, -1)
  let mut fresh_in_batch = (-1, -1, -1)
  rp
  .runtime()
  .batch(() => {
    rp.replace_source("b")
    cached_in_batch = cached.read_or_abort()
    let fresh = @incr.Derived(rp.runtime(), () => read_revisions())
    fresh_in_batch = fresh.read_or_abort()
  })

  // Both cached and freshly evaluated Deriveds see the pre-batch revision
  // consistently until the outer batch commits.
  assert_eq(cached_in_batch, (0, 0, 0))
  assert_eq(fresh_in_batch, (0, 0, 0))
  assert_eq(cached.read_or_abort(), (1, 1, 1))
}

///|
test "LastGood::last_accepted() with watch and detach before next read preserves final accepted model" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let model = @incr.Derived(rp.runtime(), () => {
    lg.last_accepted().unwrap().model
  })
  let w = model.watch()
  rp.runtime().gc()
  rp.replace_source("!")
  rp.replace_source("b")
  lg.detach()
  rp.runtime().gc()
  rp.replace_source("c")
  assert_eq(model.read_or_abort(), "b")
  w.dispose()
}

///|
test "Derived evaluated inside a sibling analyzer retains its reactive dependency" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let d = @incr.Derived(rp.runtime(), () => lg.last_accepted().unwrap().model)
  let sibling : @loom_reactive.LastGood[String, Unit] = rp.keep_last_good(_ => {
    Accept(d.read_or_abort())
  })

  rp.replace_source("b")
  rp.replace_source("c")

  assert_eq(d.read_or_abort(), "c")
  assert_eq(sibling.last_accepted().unwrap().model, "b")
}

///|
test "unread committed edit is preserved when the next edit runs inside an outer batch" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let read_revisions = () => {
    (
      rp.state().read_or_abort().revision,
      analyzed_revision(lg.state()),
      lg.last_accepted().unwrap().snapshot.revision,
    )
  }
  let cached = @incr.Derived(rp.runtime(), () => read_revisions())
  assert_eq(cached.read_or_abort(), (0, 0, 0))

  // Commit rev 1 outside a batch without reading `lg` or `cached`.
  rp.replace_source("b")

  let mut cached_in_batch = (-1, -1, -1)
  let mut fresh_in_batch = (-1, -1, -1)
  rp
  .runtime()
  .batch(() => {
    rp.replace_source("!")
    cached_in_batch = cached.read_or_abort()
    let fresh = @incr.Derived(rp.runtime(), () => read_revisions())
    fresh_in_batch = fresh.read_or_abort()
  })

  assert_eq(cached_in_batch, (1, 1, 1))
  assert_eq(fresh_in_batch, (1, 1, 1))
  assert_eq(cached.read_or_abort(), (2, 2, 1))
}

///|
test "LastGood::detach() inside an outer batch stays atomic until batch commit then freezes" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  let read_revisions = () => {
    (
      rp.state().read_or_abort().revision,
      analyzed_revision(lg.state()),
      lg.last_accepted().unwrap().snapshot.revision,
    )
  }
  let cached = @incr.Derived(rp.runtime(), () => read_revisions())
  assert_eq(cached.read_or_abort(), (0, 0, 0))

  let mut cached_in_batch = (-1, -1, -1)
  let mut fresh_in_batch = (-1, -1, -1)
  let mut fresh_cell : @incr.Derived[(Int32, Int32, Int32)]? = None
  rp
  .runtime()
  .batch(() => {
    rp.replace_source("b")
    lg.detach()
    cached_in_batch = cached.read_or_abort()
    let fresh = @incr.Derived(rp.runtime(), () => read_revisions())
    fresh_in_batch = fresh.read_or_abort()
    fresh_cell = Some(fresh)
  })

  assert_eq(cached_in_batch, (0, 0, 0))
  assert_eq(fresh_in_batch, (0, 0, 0))
  assert_eq(cached.read_or_abort(), (1, 1, 1))
  assert_eq(fresh_cell.unwrap().read_or_abort(), (1, 1, 1))

  // Subsequent edits advance parser.state() while lg stays frozen at rev 1.
  rp.replace_source("c")
  assert_eq(cached.read_or_abort(), (2, 1, 1))
  assert_eq(lg.state().last_accepted().unwrap().model, "b")
}

///|
test "LastGood::detach() inside an outer batch finalizes on batch commit for cross-runtime reads and new Effects" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let lg = rp.keep_last_good(accept_words)
  rp
  .runtime()
  .batch(() => {
    rp.replace_source("b")
    lg.detach()
  })

  // First read after batch commit from another runtime must succeed without aborting.
  let other_rt = @incr.Runtime()
  let other_state = @incr.Derived(other_rt, () => analyzed_revision(lg.state()))
  let other_accepted = @incr.Derived(other_rt, () => {
    lg.last_accepted().unwrap().snapshot.revision
  })
  assert_eq(other_state.read_or_abort(), 1)
  assert_eq(other_accepted.read_or_abort(), 1)

  // A new Effect created after batch commit must not subscribe to parser edits.
  let seen : Array[Int32] = []
  let effect = @incr.Effect(rp.runtime(), () => {
    seen.push(analyzed_revision(lg.state()))
  })
  rp.replace_source("c")
  rp.replace_source("d")
  effect.dispose()
  assert_eq(seen, [1])
}

///|
test "KeepWhileNeeded retains > 256 rejected edits and compacts automatically once accepted" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let mut last_edits : @loom_reactive.EditHistory = Lost
  let watch = rp.keep_last_good(candidate => {
    last_edits = candidate.edits
    accept_words(candidate)
  })
  let snapshots : Array[@loom.ParseSnapshot] = [rp.snapshot()]
  for _ in 0..<270 {
    append(rp, "1")
    snapshots.push(rp.snapshot())
  }
  let len = rp.snapshot().source.length()
  let recovery = ChangeSet::without_source(old_length=len, edits=[
    { start: 1, end: len, text: " b", },
  ])
  let preview = rp.draft_changes(recovery)
  assert_eq(watch.evaluate(preview), Accept("a b"))
  guard last_edits is Recorded(preview_edits) else {
    fail("expected KeepWhileNeeded preview to retain all 271 edits")
  }
  assert_eq(preview_edits.length(), 271)

  rp.apply_changes(recovery)
  let recovered = rp.snapshot()
  guard last_edits is Recorded(committed_edits) else {
    fail("expected KeepWhileNeeded commit to retain all 271 edits")
  }
  assert_eq(committed_edits.length(), 271)

  // Now that the only handle accepted at revision 271, older edits past the
  // 256-edit recent window (revisions 0..15) were automatically reclaimed.
  assert_true(rp.edits_between(from=snapshots[0], to=recovered) is Lost)
  guard rp.edits_between(from=snapshots[15], to=recovered)
    is Recorded(recent_edits) else {
    fail("expected last 256 edits to remain recorded after compaction")
  }
  assert_eq(recent_edits.length(), 256)

  // replace_source still clears history and reports Lost.
  rp.replace_source("c")
  assert_true(last_edits is Lost)
  assert_true(rp.edits_between(from=snapshots[15], to=rp.snapshot()) is Lost)

  // Detaching the final handle stops recording and drops history.
  let before_detach = rp.snapshot()
  append(rp, " d")
  let after_edit = rp.snapshot()
  assert_true(
    rp.edits_between(from=before_detach, to=after_edit) is Recorded([_]),
  )
  watch.detach()
  assert_true(rp.edits_between(from=before_detach, to=after_edit) is Lost)
}

///|
test "KeepWhileNeeded protects the slowest LastGood handle and compacts when it detaches" {
  let rp = @loom_reactive.Parser("a", word_lang)
  // Handle A accepts every edit; Handle B stays pinned at revision 0.
  let _always_accept : @loom_reactive.LastGood[String, Unit] = rp.keep_last_good(candidate => {
      Accept(candidate.source)
    },
  )
  let slow_handle = rp.keep_last_good(candidate => {
    if candidate.source == "a" {
      Accept(candidate.source)
    } else {
      Reject("waiting")
    }
  })
  let snapshots : Array[@loom.ParseSnapshot] = [rp.snapshot()]
  for _ in 0..<280 {
    append(rp, " b")
    snapshots.push(rp.snapshot())
  }
  // While slow_handle is attached, all 280 edits remain pinned from rev 0.
  guard rp.edits_between(from=snapshots[0], to=snapshots[280])
    is Recorded(pinned) else {
    fail("expected slow_handle to pin edits from revision 0")
  }
  assert_eq(pinned.length(), 280)

  // Detaching slow_handle immediately compacts down to the 256-edit window.
  slow_handle.detach()
  assert_true(rp.edits_between(from=snapshots[0], to=snapshots[280]) is Lost)
  guard rp.edits_between(from=snapshots[24], to=snapshots[280])
    is Recorded(compacted) else {
    fail(
      "expected last 256 edits to survive compaction after slow_handle detach",
    )
  }
  assert_eq(compacted.length(), 256)
}

///|
test "KeepWhileNeeded(recent=0) reclaims accepted edits immediately while retaining rejected stretches" {
  let rp = @loom_reactive.Parser(
    "a",
    word_lang,
    edit_history=KeepWhileNeeded(recent=0),
  )
  let mut last_edits : @loom_reactive.EditHistory = Lost
  let watch = rp.keep_last_good(candidate => {
    last_edits = candidate.edits
    accept_words(candidate)
  })
  let snap0 = rp.snapshot()
  // Valid accepted edit is reclaimed immediately once accepted.
  append(rp, " b")
  let snap1 = rp.snapshot()
  assert_true(last_edits is Recorded([_]))
  assert_true(rp.edits_between(from=snap0, to=snap1) is Lost)

  // Rejected stretch of 10 edits stays fully recorded until recovery.
  for _ in 0..<10 {
    append(rp, "1")
  }
  let len = rp.snapshot().source.length()
  let recover = ChangeSet::without_source(old_length=len, edits=[
    { start: 3, end: len, text: " c", },
  ])
  let preview = rp.draft_changes(recover)
  assert_eq(watch.evaluate(preview), Accept("a b c"))
  guard last_edits is Recorded(preview_edits) else {
    fail("expected KeepWhileNeeded(recent=0) preview to retain rejected edits")
  }
  assert_eq(preview_edits.length(), 11)

  rp.apply_changes(recover)
  let snap_recovered = rp.snapshot()
  guard last_edits is Recorded(committed_edits) else {
    fail("expected KeepWhileNeeded(recent=0) commit to retain rejected edits")
  }
  assert_eq(committed_edits.length(), 11)
  // Once accepted, all 11 edits are reclaimed immediately.
  assert_true(rp.edits_between(from=snap1, to=snap_recovered) is Lost)

  // Subsequent edit still starts cleanly from the newly accepted snapshot.
  append(rp, " d")
  assert_true(last_edits is Recorded([_]))
}

///|
test "panic Parser rejects negative KeepWhileNeeded recent window" {
  let _ = @loom_reactive.Parser(
    "a",
    word_lang,
    edit_history=KeepWhileNeeded(recent=-1),
  )
}

///|
test "rejected replace_source does not leave an obsolete pin that retains later edits" {
  let rp = @loom_reactive.Parser(
    "a",
    word_lang,
    edit_history=KeepWhileNeeded(recent=0),
  )
  let mut last_edits : @loom_reactive.EditHistory = Lost
  let watch = rp.keep_last_good(candidate => {
    last_edits = candidate.edits
    accept_words(candidate)
  })
  assert_true(watch.state() is Accepted(_))

  // Rejected wholesale replacement starts a new epoch at revision 1 while
  // watch.last_accepted remains at revision 0.
  rp.replace_source("1")
  assert_true(watch.state() is Rejected(..))
  assert_true(last_edits is Lost)
  let after_replace = rp.snapshot()

  // Repeated rejected edits must not be retained by the pre-replace pin (rev 0).
  for _ in 0..<10 {
    append(rp, "1")
    assert_true(last_edits is Lost)
  }
  assert_true(rp.edits_between(from=after_replace, to=rp.snapshot()) is Lost)

  // Recovering edit still sees Lost (crossing replace_source), then accepts,
  // and subsequent edits in the new epoch are recorded normally.
  let len = rp.snapshot().source.length()
  rp.apply_changes(
    ChangeSet::without_source(old_length=len, edits=[
      { start: 0, end: len, text: "b", },
    ]),
  )
  assert_true(watch.state() is Accepted(_))
  assert_true(last_edits is Lost)
  append(rp, " c")
  assert_true(last_edits is Recorded([_]))
}

///|
test "KeepWhileNeeded(recent=0) with two handles and non-final detach inside an outer batch" {
  let rp = @loom_reactive.Parser(
    "a",
    word_lang,
    edit_history=KeepWhileNeeded(recent=0),
  )
  // Handle A pins at revision 0 (rejects everything after "a").
  let slow = rp.keep_last_good(candidate => {
    if candidate.source == "a" {
      Accept(candidate.source)
    } else {
      Reject("pinned at a")
    }
  })
  // Handle B accepts valid words (accepts rev 0 and rev 1, rejects rev 2+).
  let mut fast_edits : @loom_reactive.EditHistory = Lost
  let fast = rp.keep_last_good(candidate => {
    fast_edits = candidate.edits
    accept_words(candidate)
  })
  let snap0 = rp.snapshot()
  append(rp, " b")
  let snap1 = rp.snapshot()
  assert_eq(fast.state().last_accepted().unwrap().model, "a b")

  let observed_fast_state = @incr.Derived(rp.runtime(), () => {
    analyzed_revision(fast.state())
  })
  assert_eq(observed_fast_state.read_or_abort(), 1)

  // Inside an outer batch: reject rev 2 (fast stays pinned at rev 1, slow at rev 0),
  // then detach slow before batch commit.
  rp
  .runtime()
  .batch(() => {
    try! append(rp, "1")
    // Before commit, derived view still sees revision 1 (batch atomicity).
    assert_eq(observed_fast_state.read_or_abort(), 1)
    // Detaching slow compacts away rev 0..1 while keeping rev 1..2 for fast.
    slow.detach()
  })

  let snap2 = rp.snapshot()
  // After commit, derived view atomically reflects revision 2.
  assert_eq(observed_fast_state.read_or_abort(), 2)
  assert_true(rp.edits_between(from=snap0, to=snap1) is Lost)
  assert_true(rp.edits_between(from=snap1, to=snap2) is Recorded([_]))

  // Remaining handle's preview and commit both see the 2-step history from rev 1.
  let len = snap2.source.length()
  let fix = ChangeSet::without_source(old_length=len, edits=[
    { start: 3, end: len, text: " c", },
  ])
  let preview = rp.draft_changes(fix)
  assert_eq(fast.evaluate(preview), Accept("a b c"))
  guard fast_edits is Recorded(preview_steps) else {
    fail("expected fast preview to retain edits since revision 1")
  }
  assert_eq(preview_steps.length(), 2)

  rp.apply_changes(fix)
  guard fast_edits is Recorded(commit_steps) else {
    fail("expected fast commit to retain edits since revision 1")
  }
  assert_eq(commit_steps.length(), 2)
  // Once fast accepts at rev 3 under recent=0, rev 1..3 is reclaimed immediately.
  assert_true(rp.edits_between(from=snap1, to=rp.snapshot()) is Lost)
}

///|
test "previously observed Recorded ArrayView remains immutable across compaction and replace_source" {
  let rp = @loom_reactive.Parser("a", word_lang, edit_history=KeepRecent(10))
  let _watch = rp.keep_last_good(accept_words)
  let snap0 = rp.snapshot()
  append(rp, " b")
  append(rp, " c")
  let snap2 = rp.snapshot()
  guard rp.edits_between(from=snap0, to=snap2) is Recorded(observed) else {
    fail("expected recorded slice")
  }
  let expected = observed.iter().collect()
  // Trigger > COMPACT_HEAD_THRESHOLD (64) drops and a wholesale replace_source.
  for _ in 0..<80 {
    append(rp, " d")
  }
  rp.replace_source("z")
  assert_eq(observed.iter().collect(), expected)
}

///|
test "Parser with custom KeepRecent(n) aligns preview and commit eviction boundaries" {
  for limit in [1, 4] {
    let rp = @loom_reactive.Parser(
      "a",
      word_lang,
      edit_history=KeepRecent(limit),
    )
    let mut last_edits : @loom_reactive.EditHistory = Lost
    let watch = rp.keep_last_good(candidate => {
      last_edits = candidate.edits
      accept_words(candidate)
    })
    for _ in 0..<(limit - 1) {
      append(rp, "1")
    }
    let len_fit = rp.snapshot().source.length()
    let recover_fit = ChangeSet::without_source(old_length=len_fit, edits=[
      { start: 1, end: len_fit, text: " b", },
    ])
    let preview_fit = rp.draft_changes(recover_fit)
    assert_eq(watch.evaluate(preview_fit), Accept("a b"))
    guard last_edits is Recorded(fit_edits) else {
      fail("expected \{limit} edits to fit in KeepRecent(\{limit})")
    }
    assert_eq(fit_edits.length(), limit)

    // One more rejected edit makes the recovery edit exceed KeepRecent(limit).
    append(rp, "1")
    let len_over = rp.snapshot().source.length()
    let recover_over = ChangeSet::without_source(old_length=len_over, edits=[
      { start: 1, end: len_over, text: " b", },
    ])
    let preview_over = rp.draft_changes(recover_over)
    assert_eq(watch.evaluate(preview_over), Accept("a b"))
    assert_true(last_edits is Lost)

    rp.apply_changes(recover_over)
    assert_true(last_edits is Lost)
  }
}

///|
test "panic Parser rejects KeepRecent(0)" {
  let _ = @loom_reactive.Parser("a", word_lang, edit_history=KeepRecent(0))
}

///|
test "panic Parser rejects negative KeepRecent" {
  let _ = @loom_reactive.Parser("a", word_lang, edit_history=KeepRecent(-3))
}

///|
test "Draft::commit matches apply_changes for non-empty and empty ChangeSets" {
  let id = @diagnostic.SourceId("draft-commit-eq.txt")
  let rp = @loom_reactive.Parser("alpha", word_lang, source_id=id)
  let control = @loom_reactive.Parser("alpha", word_lang, source_id=id)
  let watch = rp.keep_last_good(accept_words)
  let control_watch = control.keep_last_good(accept_words)
  let snap0 = rp.snapshot()

  // Non-empty edit via draft -> evaluate -> commit
  let edit1 = append_edit(5, " beta")
  let d1 = rp.draft_changes(edit1)
  assert_eq(d1.source_id, id)
  assert_eq(d1.source, "alpha beta")
  assert_eq(d1.changes, edit1)
  assert_eq(d1.base_revision, 0)
  assert_eq(watch.evaluate(d1), Accept("alpha beta"))
  d1.commit()
  control.apply_changes(edit1)
  assert_eq(rp.snapshot(), control.snapshot())
  assert_eq(watch.state(), control_watch.state())
  assert_eq(
    rp.edits_between(from=snap0, to=rp.snapshot()),
    Recorded([edit1][:]),
  )

  // Empty ChangeSet via draft -> commit advances revision and rejects double-commit
  let empty = ChangeSet::without_source(old_length=10, edits=[])
  let d_empty = rp.draft_changes(empty)
  assert_eq(d_empty.base_revision, 1)
  d_empty.commit()
  control.apply_changes(empty)
  assert_eq(rp.snapshot(), control.snapshot())
  assert_eq(watch.state(), control_watch.state())
  assert_eq(rp.snapshot().revision, 2)
  let mut double_empty_err : (Int32, Int32)? = None
  d_empty.commit() catch {
    StaleDraft(base_revision~, current_revision~) =>
      double_empty_err = Some((base_revision, current_revision))
  }
  assert_eq(double_empty_err, Some((1, 2)))
}

///|
test "Draft implements SourceResolver for diagnostic rendering" {
  let id = @diagnostic.SourceId("draft-diag.txt")
  let rp = @loom_reactive.Parser("alpha", word_lang, source_id=id)
  let bad_edit = append_edit(5, " 123")
  let draft = rp.draft_changes(bad_edit)
  assert_false(draft.diagnostics.is_empty())
  let rendered = draft.diagnostics.render(draft)
  assert_true(rendered.contains("draft-diag.txt"))
  assert_true(rendered.contains("alpha 123"))
}

///|
test "Draft::commit multi-handle edge cases: partial eval, detach after eval, attach after draft" {
  let rp = @loom_reactive.Parser("alpha", word_lang)
  let mut runs_h1 = 0
  let h1 = rp.keep_last_good(candidate => {
    runs_h1 += 1
    accept_words(candidate)
  })
  let mut runs_h2 = 0
  let h2 : @loom_reactive.LastGood[Int32, Unit] = rp.keep_last_good(candidate => {
    runs_h2 += 1
    Accept(candidate.source.length())
  })
  let mut runs_h3 = 0
  let h3 = rp.keep_last_good(candidate => {
    runs_h3 += 1
    accept_words(candidate)
  })
  assert_eq((runs_h1, runs_h2, runs_h3), (1, 1, 1))

  let edit = append_edit(5, " beta")
  let draft = rp.draft_changes(edit)

  // Evaluate h1 and h3, leave h2 unevaluated.
  assert_eq(h1.evaluate(draft), Accept("alpha beta"))
  assert_eq(h3.evaluate(draft), Accept("alpha beta"))
  assert_eq((runs_h1, runs_h2, runs_h3), (2, 1, 2))

  // Detach h3 after evaluate, before commit.
  h3.detach()

  // Attach h4 after draft_changes, before commit.
  let mut runs_h4 = 0
  let h4 : @loom_reactive.LastGood[String, Unit] = rp.keep_last_good(candidate => {
    runs_h4 += 1
    Accept("len=\{candidate.source.length()}")
  })
  assert_eq(runs_h4, 1)

  // Commit: h1 reuses cached verdict (no re-run), h2 & h4 run once, h3 stays frozen.
  draft.commit()
  assert_eq((runs_h1, runs_h2, runs_h3, runs_h4), (2, 2, 2, 2))
  let snap1 = rp.snapshot()
  guard h1.state() is Accepted(a1) else { fail("expected h1 Accepted") }
  assert_eq(a1.model, "alpha beta")
  assert_eq(a1.snapshot, snap1)
  guard h2.state() is Accepted(a2) else { fail("expected h2 Accepted") }
  assert_eq(a2.model, 10)
  assert_eq(a2.snapshot, snap1)
  guard h4.state() is Accepted(a4) else { fail("expected h4 Accepted") }
  assert_eq(a4.model, "len=10")
  assert_eq(a4.snapshot, snap1)
  guard h3.state() is Accepted(frozen_h3) else {
    fail("expected h3 frozen Accepted")
  }
  assert_eq(frozen_h3.model, "alpha")
}

///|
test "LastGood::apply_if_accepted runs analyzer once on Accept, gates only on self, and is side-effect free on Reject" {
  let rp = @loom_reactive.Parser("alpha", word_lang)
  let mut runs_self = 0
  let watch = rp.keep_last_good(candidate => {
    runs_self += 1
    accept_words(candidate)
  })
  // Second handle that rejects any source longer than 8 chars.
  let mut runs_other = 0
  let short_only : @loom_reactive.LastGood[String, String] = rp.keep_last_good(candidate => {
    runs_other += 1
    if candidate.source.length() <= 8 {
      Accept(candidate.source)
    } else {
      Reject("too long")
    }
  })
  assert_eq((runs_self, runs_other), (1, 1))
  let snap0 = rp.snapshot()
  let watch_state0 = watch.state()
  let short_state0 = short_only.state()

  // Reject path: leaves committed source, edit log, and other handle untouched.
  let bad = append_edit(5, " 123")
  assert_true(watch.apply_if_accepted(bad) is Reject(_))
  assert_eq((runs_self, runs_other), (2, 1))
  assert_eq(rp.snapshot(), snap0)
  assert_eq(watch.state(), watch_state0)
  assert_eq(short_only.state(), short_state0)

  // SourceMismatch leaves state untouched.
  let wrong = ChangeSet::without_source(old_length=99, edits=[])
  let mut saw_mismatch = false
  try {
    let _ = watch.apply_if_accepted(wrong)
  } catch {
    @loom.SourceMismatch => saw_mismatch = true
  }
  assert_true(saw_mismatch)
  assert_eq(rp.snapshot(), snap0)

  // Accept path: runs self's analyzer ONCE (not twice), commits atomically,
  // and settles other handle (which rejects >8 chars and retains its last_accepted).
  let good = append_edit(5, " beta")
  let verdict = watch.apply_if_accepted(good)
  assert_eq((runs_self, runs_other), (3, 2))
  let snap1 = rp.snapshot()
  assert_eq(snap1.source, "alpha beta")
  guard verdict is Accept(accepted) else { fail("expected Accept") }
  assert_eq(accepted.model, "alpha beta")
  assert_eq(accepted.snapshot, snap1)
  guard watch.state() is Accepted(watch_acc) else {
    fail("expected watch Accepted")
  }
  assert_eq(watch_acc.model, "alpha beta")
  assert_eq(watch_acc.snapshot, snap1)
  guard short_only.state() is Rejected(reason~, snapshot~, last_accepted~) else {
    fail("expected short_only Rejected")
  }
  assert_eq(reason, "too long")
  assert_eq(snapshot, snap1)
  guard last_accepted is Some(prev_short) else {
    fail("expected retained last_accepted")
  }
  assert_eq(prev_short.model, "alpha")
  assert_eq(prev_short.snapshot, snap0)
}

///|
test "panic LastGood::apply_if_accepted after detach aborts" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let watch = rp.keep_last_good(accept_words)
  watch.detach()
  let _ = try! watch.apply_if_accepted(append_edit(1, " b"))
}

///|
test "Draft::commit and LastGood::apply_if_accepted stay atomic inside caller-owned Runtime::batch" {
  let rt = @incr.Runtime()
  let rp = @loom_reactive.Parser("alpha", word_lang, runtime=rt)
  let watch = rp.keep_last_good(accept_words)
  let snap0 = rp.snapshot()
  let state0 = watch.state()
  let acc0 = watch.last_accepted()
  assert_eq(rp.state().read_or_abort(), snap0)

  // Inside an uncommitted outer batch, reactive reads still see snap0 until batch ends.
  rt.batch(() => {
    let d1 = try! rp.draft_changes(append_edit(5, " beta"))
    assert_eq(try! watch.evaluate(d1), Accept("alpha beta"))
    try! d1.commit()
    // Reactive cells remain synchronized at snap0 before batch commit.
    assert_eq(rp.state().read_or_abort(), snap0)
    assert_eq(watch.state(), state0)
    assert_eq(watch.last_accepted(), acc0)
    // Non-reactive snapshot reflects committed edit immediately.
    assert_eq(rp.snapshot().source, "alpha beta")

    // Chain apply_if_accepted in the same outer batch.
    let v2 = try! watch.apply_if_accepted(append_edit(10, " gamma"))
    guard v2 is Accept(acc2) else { abort("expected Accept") }
    assert_eq(acc2.model, "alpha beta gamma")
    // Still atomic with parser.state() inside the uncommitted batch.
    assert_eq(rp.state().read_or_abort(), snap0)
    assert_eq(watch.state(), state0)
  })

  // Once the outer batch commits, parser.state(), watch.state(), and last_accepted()
  // all advance atomically to the final revision.
  let final_snap = rp.snapshot()
  assert_eq(final_snap.source, "alpha beta gamma")
  assert_eq(rp.state().read_or_abort(), final_snap)
  guard watch.state() is Accepted(final_acc) else {
    fail("expected final Accepted")
  }
  assert_eq(final_acc.model, "alpha beta gamma")
  assert_eq(final_acc.snapshot, final_snap)
  guard watch.last_accepted() is Some(final_last) else {
    fail("expected final last_accepted")
  }
  assert_eq(final_last.model, "alpha beta gamma")
  assert_eq(final_last.snapshot, final_snap)
}

///|
test "Draft::commit and LastGood::apply_if_accepted parse once without re-parsing and re-export errors" {
  let lex_calls : Ref[Int32] = Ref(0)
  let counting_lang : @loom.Language[RToken, RKind] = @loom.Language(
    lexer=@loom.Lexer::whole_source(fn(src, emit) {
      lex_calls.val += 1
      let mut pos : Int32 = 0
      let total = src.length()
      while pos < total {
        let cursor = @loom.LexCursor(src, base=pos)
        match step_word(cursor) {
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
    }),
    token_kind=r_token_kind,
    parse=parse_words,
  )
  let rp = @loom_reactive.Parser("alpha", counting_lang)
  assert_eq(lex_calls.val, 1)
  let watch = rp.keep_last_good(accept_words)

  // draft_changes parses once; Draft::commit promotes in O(1) without re-lexing.
  let draft = try! rp.draft_changes(append_edit(5, " beta"))
  assert_eq(lex_calls.val, 2)
  // Read-only struct pattern matching works on @loom_reactive.Draft.
  let { source, base_revision, .. } = draft
  assert_eq(source, "alpha beta")
  assert_eq(base_revision, 0)
  assert_eq(try! watch.evaluate(draft), Accept("alpha beta"))
  try! draft.commit()
  assert_eq(lex_calls.val, 2)

  // apply_if_accepted parses once and commits in O(1) without re-lexing.
  guard (try! watch.apply_if_accepted(append_edit(10, " gamma"))) is Accept(acc) else {
    fail("expected Accept")
  }
  assert_eq(acc.model, "alpha beta gamma")
  assert_eq(lex_calls.val, 3)

  // Re-exported @loom_reactive.StaleDraft and @loom_reactive.SourceMismatch work via pub using.
  fn check_stale(
    d : @loom_reactive.Draft,
  ) -> Unit raise @loom_reactive.StaleDraft {
    d.commit()
  }
  let stale_ok = try {
    check_stale(draft)
    false
  } catch {
    StaleDraft(base_revision~, current_revision~) =>
      base_revision == 0 && current_revision == 2
  }
  assert_true(stale_ok)

  fn check_mismatch(
    p : @loom_reactive.Parser,
  ) -> Unit raise @loom_reactive.SourceMismatch {
    ignore(p.draft_changes(append_edit(999, " bad")))
  }
  let mismatch_ok = try {
    check_mismatch(rp)
    false
  } catch {
    SourceMismatch => true
  }
  assert_true(mismatch_ok)
}
