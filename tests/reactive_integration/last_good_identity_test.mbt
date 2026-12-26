///|
using @text_change {type ChangeSet}

// last_good_identity_test.mbt — end-to-end identity tracking through a
// real `@loom_reactive.LastGood`. It lives in the projection test package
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
  token_kind=r_token_kind,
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
fn word_leaves(source : String) -> Array[@projection.LeafSpan[String]] {
  let leaves : Array[@projection.LeafSpan[String]] = []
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
/// Word identity baseline paired with its next fresh ID counter so discarded
/// previews never mutate state used by future evaluations.
priv struct WordIdentity {
  baseline : @projection.IdentityBaseline[String, Int32]
  next_id : Int32
}

///|
/// Keep word IDs: recorded edits project positions, and lost history falls
/// back to unique-key matching, which never resolves the shared "word" key.
fn watch_word_ids(
  rp : @loom_reactive.Parser,
) -> @loom_reactive.LastGood[WordIdentity, String] {
  rp.keep_last_good(candidate => {
    if !candidate.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let mut next_id = match candidate.last_accepted {
      Some(accepted) => accepted.model.next_id
      None => 0
    }
    let allocate = (_ : @projection.LeafSpan[String]) => {
      let id = next_id
      next_id += 1
      id
    }
    let leaves = word_leaves(candidate.source)
    let baseline = match (candidate.last_accepted, candidate.edits) {
      (None, _) =>
        @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
      (Some(accepted), Recorded(edits)) =>
        try! accepted.model.baseline.follow_or_rescue(
          edits,
          to=leaves[:],
          allocate~,
        )
      (Some(accepted), Lost) =>
        accepted.model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
    }
    Accept({ baseline, next_id, })
  })
}

///|
fn verdict_word_ids(
  verdict : @loom_reactive.Verdict[WordIdentity, String],
) -> Array[Int32] {
  guard verdict is Accept(model) else { abort("expected an accepted verdict") }
  model.baseline.leaves.iter().map(leaf => leaf.id).collect()
}

///|
fn word_ids(
  state : @loom_reactive.ModelState[WordIdentity, String],
) -> Array[Int32] {
  guard state is Accepted(accepted) else { abort("expected an accepted state") }
  accepted.model.baseline.leaves.iter().map(leaf => leaf.id).collect()
}

///|
test "LastGood keeps a surviving word's ID through ordered rejected steps" {
  let rp = @loom_reactive.Parser("x a", word_lang)
  let watch = watch_word_ids(rp)
  assert_eq(word_ids(watch.state()), [0, 1])
  // "x a" -> "x 1": rejected (digits are lex errors).
  rp.apply_changes(
    ChangeSet::without_source(old_length=3, edits=[
      { start: 2, end: 3, text: "1", },
    ]),
  )
  assert_true(watch.state() is Rejected(..))
  // "x 1" -> "1": still rejected; x is deleted.
  rp.apply_changes(
    ChangeSet::without_source(old_length=3, edits=[
      { start: 0, end: 2, text: "", },
    ]),
  )
  assert_true(watch.state() is Rejected(..))
  // "1" -> "a": accepted. Step-by-step projection maps x to [0, 0) and a to
  // [0, 1), so the survivor keeps ID 1 even though composing the three steps
  // would place both x and a at [0, 1).
  rp.apply_changes(
    ChangeSet::without_source(old_length=1, edits=[
      { start: 0, end: 1, text: "a", },
    ]),
  )
  assert_eq(word_ids(watch.state()), [1])
}

///|
test "LastGood never gives a deleted word's ID away when history is unavailable" {
  let rp = @loom_reactive.Parser("x a", word_lang)
  let watch = watch_word_ids(rp)
  assert_eq(word_ids(watch.state()), [0, 1])
  rp.replace_source("x 1")
  assert_true(watch.state() is Rejected(..))
  rp.replace_source("1")
  assert_true(watch.state() is Rejected(..))
  rp.replace_source("a")
  // Without ordered steps the new "a" at [0, 1) is indistinguishable from the
  // deleted "x" that occupied [0, 1); the shared key is ambiguous, so neither
  // x's ID 0 nor a's ID 1 is inherited and a fresh ID is allocated.
  assert_eq(word_ids(watch.state()), [2])
}

///|
test "discarded previews do not advance committed word IDs" {
  let rp = @loom_reactive.Parser("a", word_lang)
  let watch = watch_word_ids(rp)
  let control = @loom_reactive.Parser("a", word_lang)
  let control_watch = watch_word_ids(control)
  assert_eq(word_ids(watch.state()), [0])
  assert_eq(word_ids(control_watch.state()), [0])

  let edit = ChangeSet::without_source(old_length=1, edits=[
    { start: 1, end: 1, text: " b", },
  ])
  let first = try! rp.draft_changes(edit)
  assert_eq(verdict_word_ids(try! watch.evaluate(first)), [0, 1])
  let second = try! rp.draft_changes(edit)
  assert_eq(verdict_word_ids(try! watch.evaluate(second)), [0, 1])
  assert_eq(word_ids(watch.state()), [0])

  rp.apply_changes(edit)
  control.apply_changes(edit)
  assert_eq(word_ids(watch.state()), [0, 1])
  assert_eq(word_ids(watch.state()), word_ids(control_watch.state()))
}

///|
fn watch_strict_word_ids(
  rp : @loom_reactive.Parser,
  on_edge~ : (String) -> @projection.EdgeEdit = _ => KeepId,
) -> @loom_reactive.LastGood[WordIdentity, String] {
  rp.keep_last_good(candidate => {
    if !candidate.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let mut next_id = match candidate.last_accepted {
      Some(accepted) => accepted.model.next_id
      None => 0
    }
    let allocate = (_ : @projection.LeafSpan[String]) => {
      let id = next_id
      next_id += 1
      id
    }
    let leaves = word_leaves(candidate.source)
    let baseline = match (candidate.last_accepted, candidate.edits) {
      (None, _) =>
        @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
      (Some(accepted), Recorded(edits)) =>
        try! accepted.model.baseline.follow_untouched(
          edits,
          to=leaves[:],
          allocate~,
          on_edge~,
        )
      (Some(accepted), Lost) =>
        accepted.model.baseline.rematch_by_unique_key(to=leaves[:], allocate~)
    }
    Accept({ baseline, next_id, })
  })
}

///|
test "LastGood default KeepWhileNeeded with follow_untouched keeps untouched IDs across > 256 rejected edits" {
  // No opt-in flag required: KeepWhileNeeded retains edits while a LastGood
  // handle is rejected and compacts them once it accepts again.
  let rp = @loom_reactive.Parser("alpha beta", word_lang)
  let watch = watch_strict_word_ids(rp)
  assert_eq(word_ids(watch.state()), [0, 1])

  // Corrupt "beta" with 270 rejected edits (past the 256-edit recent window).
  rp.apply_changes(
    ChangeSet::without_source(old_length=10, edits=[
      { start: 6, end: 10, text: "1", },
    ]),
  )
  for _ in 0..<269 {
    let len = rp.snapshot().source.length()
    rp.apply_changes(
      ChangeSet::without_source(old_length=len, edits=[
        { start: len, end: len, text: "1", },
      ]),
    )
  }
  assert_true(watch.state() is Rejected(..))

  // Restore exact original spelling "beta": "alpha" stayed untouched (keeps ID 0),
  // while "beta" was overwritten during the invalid stretch and must retire (new ID 2).
  let len = rp.snapshot().source.length()
  rp.apply_changes(
    ChangeSet::without_source(old_length=len, edits=[
      { start: 6, end: len, text: "beta", },
    ]),
  )
  assert_eq(word_ids(watch.state()), [0, 2])
}
