// last_good_identity_test.mbt — end-to-end identity tracking through a
// real `@reactive.LastGood`. It lives in the projection test package
// because engine packages (including their tests) must not import projection
// (see scripts/check-deps.sh).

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
/// Keep word IDs: recorded edits project positions, and lost history falls
/// back to unique-key matching, which never resolves the shared "word" key.
fn watch_word_ids(
  rp : @reactive.ReactiveParser,
) -> @reactive.LastGood[@projection.IdentityBaseline[Int32], String] {
  let mut next_id = 0
  let allocate = (_ : @projection.LeafSpan) => {
    let id = next_id
    next_id += 1
    id
  }
  rp.keep_last_good(candidate => {
    if !candidate.snapshot.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let leaves = word_leaves(candidate.snapshot.source)
    let baseline = match (candidate.last_accepted, candidate.edits) {
      (None, _) =>
        @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
      (Some(accepted), Recorded(edits)) =>
        accepted.model.advance_steps(leaves[:], edits, allocate~)
      (Some(accepted), Lost) =>
        accepted.model.advance_by_unique_key(leaves[:], allocate~)
    }
    Accept(baseline)
  })
}

///|
fn word_ids(
  state : @reactive.ModelState[@projection.IdentityBaseline[Int32], String],
) -> Array[Int32] {
  guard state is Accepted(accepted) else { abort("expected an accepted state") }
  accepted.model.leaves.iter().map(leaf => leaf.id).collect()
}

///|
test "LastGood keeps a surviving word's ID through ordered rejected steps" {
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
test "LastGood never gives a deleted word's ID away when history is unavailable" {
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
