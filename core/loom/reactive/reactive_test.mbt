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
test "property: ReactiveParser derive_ast matches full fold, backdates trivia edits, and skips identical replace_source" {
  let id = @diagnostic.SourceId("reactive-prop.txt")
  check(
    (trace : AstTrace) => {
      let src0 = trace.words.join(" ")
      let rp = @reactive.ReactiveParser(src0, word_lang, source_id=id)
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
test "property: SemanticWatch retains last-good model across valid and invalid edit transitions" {
  let id = @diagnostic.SourceId("watch-prop.txt")
  check(
    (trace : WatchTrace) => {
      let src0 = trace.words.join(" ")
      let rp = @reactive.ReactiveParser(src0, word_lang, source_id=id)
      let watch = rp.watch_semantic((prev, snap, transition) => {
        // Every edit in this trace goes through apply_changes and the trace
        // stays far below the history bound, so ordered steps must always be
        // available and must replay the last accepted source onto this one.
        guard transition is Steps(steps) else {
          return Reject("history unavailable")
        }
        let base = match prev {
          Some(acc) => acc.snapshot.source
          None => snap.source
        }
        let applied = Some(
          steps.iter().fold(init=base, (text, step) => step.apply(text)),
        ) catch {
          _ => None
        }
        if applied != Some(snap.source) {
          return Reject("invalid transition")
        }
        if !snap.diagnostics.is_empty() {
          return Reject("has syntax errors")
        }
        Accept(snap.syntax.children().count())
      })
      let mut last_good_count = trace.words.length()
      guard watch.evaluate() is Current(acc) && acc.value == last_good_count else {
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
            guard watch.evaluate() is Rejected(reason~, last_accepted~, ..) &&
              reason == "has syntax errors" &&
              last_accepted.map(a => a.value) == Some(last_good_count) else {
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
            guard watch.evaluate() is Current(acc) &&
              acc.value == last_good_count else {
              return false
            }
          }
          AppendWord(w) => {
            let cs = ChangeSet::without_source(old_length=cur.length(), edits=[
              { start: cur.length(), end: cur.length(), text: " \{w}", },
            ])
            rp.apply_changes(cs)
            if currently_invalid {
              guard watch.evaluate() is Rejected(reason~, last_accepted~, ..) &&
                reason == "has syntax errors" &&
                last_accepted.map(a => a.value) == Some(last_good_count) else {
                return false
              }
            } else {
              last_good_count += 1
              guard watch.evaluate() is Current(acc) &&
                acc.value == last_good_count else {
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

///|
test "SemanticWatch passes ordered steps across rejected edits" {
  let rp = @reactive.ReactiveParser("alpha beta gamma", word_lang)
  let mut observed : @reactive.SourceTransition = Unavailable
  let watch = rp.watch_semantic((_prev, snap, transition) => {
    observed = transition
    if !snap.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    Accept(snap.syntax.children().count())
  })
  assert_true(watch.evaluate() is Current(_))
  assert_true(observed is Steps([]))

  // Edit 1 (rejected): introduce syntax error at start.
  let s1 = @text_change.ChangeSet::replace(
    old_length=16,
    start=0,
    end=5,
    text="123",
  )
  rp.apply_changes(s1)
  assert_true(watch.evaluate() is Rejected(..))

  // Edit 2 (still rejected): independent edit at end ("gamma" -> "delta").
  let s2 = @text_change.ChangeSet::replace(
    old_length=14,
    start=9,
    end=14,
    text="delta",
  )
  rp.apply_changes(s2)
  assert_true(watch.evaluate() is Rejected(..))

  // Edit 3 (recovers): fix start ("123" -> "omega").
  let s3 = @text_change.ChangeSet::replace(
    old_length=14,
    start=0,
    end=3,
    text="omega",
  )
  rp.apply_changes(s3)
  assert_true(watch.evaluate() is Current(_))
  // The recovering evaluation sees every step since the last acceptance, in
  // order, rather than one collapsed replacement covering " beta ".
  guard observed is Steps(steps) else { fail("expected ordered steps") }
  assert_eq(steps.to_owned(), [s1, s2, s3])

  // After acceptance the next evaluation is relative to the new baseline.
  let s4 = @text_change.ChangeSet::replace(
    old_length=16,
    start=16,
    end=16,
    text=" zeta",
  )
  rp.apply_changes(s4)
  assert_true(watch.evaluate() is Current(_))
  guard observed is Steps(steps) else { fail("expected ordered steps") }
  assert_eq(steps.to_owned(), [s4])

  // replace_source discards history, which the callback sees directly.
  rp.replace_source("alpha")
  assert_true(watch.evaluate() is Current(_))
  assert_true(observed is Unavailable)
}

///|
test "ReactiveParser::history_since returns ordered steps and None after replace_source" {
  let rp = @reactive.ReactiveParser("x a", word_lang)
  let snap0 = rp.current_snapshot()
  let _ = rp.watch_semantic((_, snap, _) => {
    if snap.diagnostics.is_empty() {
      @reactive.AnalysisDecision::Accept(snap.source.length())
    } else {
      @reactive.AnalysisDecision::Reject("err")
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
  let snap3 = rp.current_snapshot()
  assert_eq(rp.history_since(snap0, snap3), Some([s1, s2, s3]))
  rp.replace_source("a")
  let snap4 = rp.current_snapshot()
  assert_eq(rp.history_since(snap0, snap4), None)
}

///|
test "ReactiveParser::history_since rejects snapshots from another document" {
  let rp = @reactive.ReactiveParser(
    "x a",
    word_lang,
    source_id=@diagnostic.SourceId("history-a.txt"),
  )
  let other = @reactive.ReactiveParser(
    "x a",
    word_lang,
    source_id=@diagnostic.SourceId("history-b.txt"),
  )
  let foreign = other.current_snapshot()
  let own = rp.current_snapshot()
  // Same revision, same text: only the source identity tells them apart.
  assert_eq(foreign.revision, own.revision)
  assert_eq(rp.history_since(own, own), Some([]))
  assert_eq(rp.history_since(foreign, own), None)
  assert_eq(rp.history_since(own, foreign), None)
  assert_eq(rp.history_since(foreign, foreign), None)
}

///|
/// Space-separated words of `source`, all sharing the key "word".
fn word_leaves(source : String) -> Array[@projection.LeafSpan] {
  let leaves : Array[@projection.LeafSpan] = []
  for word in source.split(" "); offset = 0 {
    if !word.is_empty() {
      leaves.push(
        @projection.LeafSpan(
          range=try! @diagnostic.TextRange::from_offsets(
            offset,
            offset + word.length(),
          ),
          key="word",
        ),
      )
    }
    continue offset + word.length() + 1
  } nobreak {
    leaves
  }
}

///|
/// Watch word IDs: ordered steps project positions, and lost history falls
/// back to unique-key matching, which never resolves the shared "word" key.
fn watch_word_ids(
  rp : @reactive.ReactiveParser,
) -> @reactive.SemanticWatch[@projection.IdentityBaseline[Int32], String] {
  let mut next_id = 0
  let allocate = (_ : @projection.LeafSpan) => {
    let id = next_id
    next_id += 1
    id
  }
  rp.watch_semantic((prev, snap, transition) => {
    if !snap.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let leaves = word_leaves(snap.source)
    let baseline = match (prev, transition) {
      (None, _) =>
        @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
      (Some(acc), Steps(steps)) =>
        acc.value.advance_steps(leaves[:], steps, allocate~)
      (Some(acc), Unavailable) =>
        acc.value.advance_by_unique_key(leaves[:], allocate~)
    }
    Accept(baseline)
  })
}

///|
fn word_ids(
  state : @reactive.AnalysisState[@projection.IdentityBaseline[Int32], String],
) -> Array[Int32] {
  guard state is Current(acc) else { abort("expected an accepted state") }
  acc.value.leaves.iter().map(leaf => leaf.id).collect()
}

///|
test "SemanticWatch keeps a surviving word's ID through ordered rejected steps" {
  let rp = @reactive.ReactiveParser("x a", word_lang)
  let watch = watch_word_ids(rp)
  assert_eq(word_ids(watch.evaluate()), [0, 1])
  // "x a" -> "x 1": rejected (digits are lex errors).
  rp.apply_changes(
    ChangeSet::without_source(old_length=3, edits=[
      { start: 2, end: 3, text: "1", },
    ]),
  )
  assert_true(watch.evaluate() is Rejected(..))
  // "x 1" -> "1": still rejected; x is deleted.
  rp.apply_changes(
    ChangeSet::without_source(old_length=3, edits=[
      { start: 0, end: 2, text: "", },
    ]),
  )
  assert_true(watch.evaluate() is Rejected(..))
  // "1" -> "a": accepted. Step-by-step projection maps x to [0, 0) and a to
  // [0, 1), so the survivor keeps ID 1 even though composing the three steps
  // would place both x and a at [0, 1).
  rp.apply_changes(
    ChangeSet::without_source(old_length=1, edits=[
      { start: 0, end: 1, text: "a", },
    ]),
  )
  assert_eq(word_ids(watch.evaluate()), [1])
}

///|
test "SemanticWatch never gives a deleted word's ID away when history is unavailable" {
  let rp = @reactive.ReactiveParser("x a", word_lang)
  let watch = watch_word_ids(rp)
  assert_eq(word_ids(watch.evaluate()), [0, 1])
  rp.replace_source("x 1")
  assert_true(watch.evaluate() is Rejected(..))
  rp.replace_source("1")
  assert_true(watch.evaluate() is Rejected(..))
  rp.replace_source("a")
  // Without ordered steps the new "a" at [0, 1) is indistinguishable from the
  // deleted "x" that occupied [0, 1); the shared key is ambiguous, so neither
  // x's ID 0 nor a's ID 1 is inherited and a fresh ID is allocated.
  assert_eq(word_ids(watch.evaluate()), [2])
}

///|
test "SemanticWatch reports Unavailable once rejected steps exceed the history bound" {
  let run = (rejected_steps : Int32) => {
    let rp = @reactive.ReactiveParser("a", word_lang)
    let mut observed : @reactive.SourceTransition = Unavailable
    let watch = rp.watch_semantic((_prev, snap, transition) => {
      observed = transition
      if snap.diagnostics.is_empty() {
        Accept(())
      } else {
        Reject("syntax error")
      }
    })
    assert_true(watch.evaluate() is Current(_))
    // "a" -> "a1" -> "a11" -> ...: each step stays rejected.
    for i in 0..<rejected_steps {
      rp.apply_changes(
        ChangeSet::without_source(old_length=1 + i, edits=[
          { start: 1 + i, end: 1 + i, text: "1", },
        ]),
      )
      assert_true(watch.evaluate() is Rejected(..))
    }
    // Recover by deleting the digits.
    rp.apply_changes(
      ChangeSet::without_source(old_length=1 + rejected_steps, edits=[
        { start: 1, end: 1 + rejected_steps, text: "", },
      ]),
    )
    assert_true(watch.evaluate() is Current(_))
    observed
  }
  // 255 rejected steps + 1 recovering step fit in the 256-step buffer.
  guard run(255) is Steps(steps) else { fail("expected ordered steps") }
  assert_eq(steps.length(), 256)
  // One more evicts the step that left the accepted snapshot.
  assert_true(run(256) is Unavailable)
}
