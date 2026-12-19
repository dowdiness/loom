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
  let rp = @reactive.ReactiveParser("hello world", word_lang, source_id=id)
  let word_count : @cells.Derived[Int32] = rp.derive_ast(fn(node, recurse) {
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
  assert_eq(word_count.read_or_abort(), 2)
  assert_eq(rp.source().read_or_abort(), "hello world")

  let cs = @text_change.ChangeSet::without_source(old_length=11, edits=[
    @text_change.Edit::{ start: 11, end: 11, text: " moonbit", },
  ])
  rp.apply_changes(cs)
  assert_eq(word_count.read_or_abort(), 3)
  assert_eq(rp.snapshot().read_or_abort().revision, 1)
}

///|
test "SemanticWatch retains last-good model as sum-type AnalysisState" {
  let id = @diagnostic.SourceId("watch.txt")
  let rp = @reactive.ReactiveParser("alpha beta", word_lang, source_id=id)
  let watch = rp.watch_semantic((prev, snap, changes) => {
    let base = match prev {
      Some(acc) => acc.snapshot.source
      None => snap.source
    }
    let applied = Some(changes.apply(base)) catch { _ => None }
    if applied != Some(snap.source) {
      return Reject("invalid transition")
    }
    if !snap.diagnostics.is_empty() {
      return Reject("has syntax errors")
    }
    Accept(snap.syntax.children().count())
  })

  match watch.evaluate() {
    Current(acc) => assert_eq(acc.value, 2)
    Rejected(..) => fail("expected Current")
  }

  // Introduce syntax error -> Rejected carries last_accepted cleanly!
  let cs1 = @text_change.ChangeSet::without_source(
    old_length=rp.source().read_or_abort().length(),
    edits=[@text_change.Edit::{ start: 5, end: 5, text: " 123", }],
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
  let cs2 = @text_change.ChangeSet::without_source(
    old_length=rp.source().read_or_abort().length(),
    edits=[@text_change.Edit::{ start: 6, end: 9, text: "gamma", }],
  )
  rp.apply_changes(cs2)
  match watch.evaluate() {
    Current(acc) => assert_eq(acc.value, 3)
    Rejected(..) => fail("expected Current")
  }
}

///|
#derive(Eq, Debug)
enum ImmutableWordAst {
  Doc(ReadOnlyArray[ImmutableWordAst])
  WordLeaf(String)
}

///|
test "derive_ast with ReadOnlyArray AST preserves equal-CST reuse and backdating" {
  let id = @diagnostic.SourceId("immutable_ast.txt")
  let rp = @reactive.ReactiveParser("alpha beta", word_lang, source_id=id)
  let mut fold_root_calls = 0
  let mut fold_word_calls = 0
  let ast : @cells.Derived[ImmutableWordAst] = rp.derive_ast(fn(node, recurse) {
    if node.kind() == @seam.ToRawKind::to_raw(Root) {
      fold_root_calls += 1
    }
    if node.kind() == @seam.ToRawKind::to_raw(WordNode) {
      fold_word_calls += 1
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
    label="immutable_ast_summary",
  )

  assert_eq(summary.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)
  match ast.read_or_abort() {
    Doc(items) => {
      assert_eq(items.length(), 2)
      assert_eq(items[0], WordLeaf("alpha"))
      assert_eq(items[1], WordLeaf("beta"))
    }
    WordLeaf(_) => fail("expected Doc")
  }

  // Trivia-only edit: AST is structurally equal, so Derived backdates and
  // downstream does not recompute while CstFold reuses unchanged WordNodes.
  let trivia_edit = @text_change.ChangeSet::without_source(old_length=10, edits=[
    @text_change.Edit::{ start: 5, end: 6, text: "   ", },
  ])
  rp.apply_changes(trivia_edit)
  assert_eq(summary.read_or_abort(), 2)
  assert_eq(downstream_runs, 1)
  assert_eq(fold_word_calls, 2)

  // Structural edit: appends a third word; previous two WordNodes stay reused.
  let cur_len = rp.source().read_or_abort().length()
  let add_word = @text_change.ChangeSet::without_source(old_length=cur_len, edits=[
    @text_change.Edit::{ start: cur_len, end: cur_len, text: " gamma", },
  ])
  rp.apply_changes(add_word)
  assert_eq(summary.read_or_abort(), 3)
  assert_eq(downstream_runs, 2)
  assert_eq(fold_word_calls, 3)
  let root_calls_before_noop = fold_root_calls

  // Identical source replacement: syntax_view backdates so derive_ast skips
  // invoking fold altogether.
  rp.replace_source(rp.source().read_or_abort())
  assert_eq(summary.read_or_abort(), 3)
  assert_eq(downstream_runs, 2)
  assert_eq(fold_root_calls, root_calls_before_noop)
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
test "SemanticWatch composes exact disjoint ChangeSets across rejected edits without diff collapse" {
  let rp = @reactive.ReactiveParser("alpha beta gamma", word_lang)
  let mut observed_edits : Array[@text_change.Edit] = []
  let watch = rp.watch_semantic((_prev, snap, changes) => {
    observed_edits = changes.iter().collect()
    if !snap.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    Accept(snap.syntax.children().count())
  })
  assert_true(watch.evaluate() is Current(_))

  // Edit 1 (rejected): introduce syntax error at start.
  rp.apply_changes(
    @text_change.ChangeSet::replace(old_length=16, start=0, end=5, text="123"),
  )
  assert_true(watch.evaluate() is Rejected(..))

  // Edit 2 (still rejected): independent edit at end ("gamma" -> "delta").
  rp.apply_changes(
    @text_change.ChangeSet::replace(
      old_length=14,
      start=9,
      end=14,
      text="delta",
    ),
  )
  assert_true(watch.evaluate() is Rejected(..))

  // Edit 3 (recovers): fix start ("123" -> "omega").
  rp.apply_changes(
    @text_change.ChangeSet::replace(old_length=14, start=0, end=3, text="omega"),
  )
  assert_true(watch.evaluate() is Current(_))
  // Composed ChangeSet preserves 2 disjoint edits ("alpha"->"omega" and "gamma"->"delta")
  // rather than collapsing them into one bounding replacement covering " beta ".
  assert_eq(observed_edits, [
    @text_change.Edit::{ start: 0, end: 5, text: "omega", },
    @text_change.Edit::{ start: 11, end: 16, text: "delta", },
  ])
}
