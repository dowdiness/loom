// Direct event-graph-walker <-> Loom integration.
//
// EGW publishes every visible change as a UTF-16 `@text_change.ChangeSet`
// against the text before the change. These tests hand that value straight to
// `Parser::apply_changes` with no coordinate conversion, no snapshot diffing
// and no `replace_source` fallback, then check the incremental parse against
// a from-scratch parse of the authoritative CRDT text.

///|
fn egw_source_id() -> @diagnostic.SourceId {
  @diagnostic.SourceId("lambda-crdt-egw-test")
}

///|
fn egw_full_parse(source : String) -> @loom.ParseSnapshot {
  @lambda.lambda_language.parse_once(source, source_id=egw_source_id())
}

///|
/// The incremental parse must describe exactly `text`, and its tree must be
/// the tree a full parse of `text` produces.
fn egw_assert_parse_matches(
  snapshot : @loom.ParseSnapshot,
  text : String,
) -> Unit raise {
  assert_eq(snapshot.source, text)
  let full = egw_full_parse(text)
  assert_eq(snapshot.syntax, full.syntax)
  assert_eq(snapshot.diagnostics, full.diagnostics)
}

///|
/// UTF-16 offsets of every scalar boundary of `text`, including both ends.
fn egw_boundaries(text : String) -> Array[Int32] {
  let boundaries = [0]
  let mut offset = 0
  for char in text {
    offset += char.utf16_len()
    boundaries.push(offset)
  }
  boundaries
}

///|
/// An Editor-backed peer: every Applied update drives its parser directly.
struct EditorPeer {
  editor : @egw.Editor
  parser : @loom.Parser
}

///|
fn EditorPeer::EditorPeer(writer : String) -> EditorPeer raise {
  {
    editor: @egw.Editor(writer),
    parser: @lambda.new_parser(egw_source_id(), ""),
  }
}

///|
fn EditorPeer::text(self : EditorPeer) -> String raise {
  self.editor.snapshot().text
}

///|
/// Publish one editor outcome to the parser and check the parse.
fn EditorPeer::publish(
  self : EditorPeer,
  outcome : @egw.Edit,
) -> @egw.TextUpdate raise {
  match outcome {
    Applied(update) => {
      let before = self.parser.snapshot().source
      let changes = update.change_set()
      assert_eq(changes.old_length, before.length())
      let snapshot = self.parser.apply_changes(changes)
      assert_eq(snapshot.source, self.editor.snapshot().text)
      egw_assert_parse_matches(snapshot, self.text())
      update
    }
    Rejected(error) => raise error
    Invalidated(error) => raise error
  }
}

///|
/// Apply edits given in current-text coordinates as one atomic request.
fn EditorPeer::edit(
  self : EditorPeer,
  edits : Array[@text_change.Edit],
) -> @egw.TextUpdate raise {
  let snapshot = self.editor.snapshot()
  let changes = @text_change.ChangeSet(source=snapshot.text, edits~)
  self.publish(self.editor.edit_many(snapshot.version, changes))
}

///|
fn EditorPeer::insert(
  self : EditorPeer,
  at : Int32,
  text : String,
) -> @egw.TextUpdate raise {
  self.edit([{ start: at, end: at, text, }])
}

///|
fn EditorPeer::undo(self : EditorPeer) -> @egw.TextUpdate raise {
  self.publish(self.editor.undo())
}

///|
fn EditorPeer::redo(self : EditorPeer) -> @egw.TextUpdate raise {
  self.publish(self.editor.redo())
}

///|
/// Receive everything `from` has that this peer's history lacks.
fn EditorPeer::receive_from(
  self : EditorPeer,
  from : EditorPeer,
) -> @egw.TextUpdate raise {
  let message = from.editor.export_since(self.editor.history_version())
  self.publish(self.editor.receive(message))
}

///|
/// A history-only replica fed through `SyncSession::apply_transition_with_limits`.
struct ReplicaPeer {
  state : @egw.TextState
  parser : @loom.Parser
  mut exact_publications : Int32
}

///|
fn ReplicaPeer::ReplicaPeer(writer : String) -> ReplicaPeer raise {
  {
    state: @egw.TextState::new(writer),
    parser: @lambda.new_parser(egw_source_id(), ""),
    exact_publications: 0,
  }
}

///|
fn egw_limits() -> @egw_sync.Limits raise {
  @egw_sync.Limits::Limits(max_decoded_operations=100_000)
}

///|
fn ReplicaPeer::pull(
  self : ReplicaPeer,
  from : EditorPeer,
) -> @text_change.ChangeSet raise {
  let message = from.editor.export_since(self.state.version())
  let transition = self.state
    .sync()
    .apply_transition_with_limits(message, egw_limits())
  let changes = match transition.publication() {
    Exact(changes) => changes
    SnapshotRequired => fail("warm replica unexpectedly required a snapshot")
    Unavailable(error) => raise error
  }
  assert_true(transition.admission_result() is Ok(_))
  ignore(transition.report())
  self.exact_publications += 1
  let snapshot = self.parser.apply_changes(changes)
  egw_assert_parse_matches(snapshot, self.state.text())
  changes
}

///|
fn egw_edits(changes : @text_change.ChangeSet) -> Array[@text_change.Edit] {
  changes.iter().collect()
}

///|
test "egw local edits drive the parser with single and multi-hunk change sets" {
  let peer = EditorPeer("local")
  ignore(peer.insert(0, "(f, x) => f x"))
  // ASCII single hunk.
  let update = peer.insert(13, " + 1")
  assert_eq(egw_edits(update.change_set()), [
    { start: 13, end: 13, text: " + 1", },
  ])
  // Surrogate pairs and Japanese: lexed as error tokens, still UTF-16 exact.
  let update = peer.edit([
    { start: 0, end: 0, text: "😀", },
    { start: 7, end: 9, text: "日本", },
    { start: 17, end: 17, text: "🚀", },
  ])
  assert_eq(update.change_set().old_length, 17)
  assert_eq(peer.text(), "😀(f, x) 日本 f x + 1🚀")
  // Multi-hunk edit removing every non-ASCII run again.
  let text = peer.text()
  assert_eq(text.length(), 21)
  let update = peer.edit([
    { start: 0, end: 2, text: "", },
    { start: 9, end: 11, text: "=>", },
    { start: 19, end: 21, text: "", },
  ])
  assert_eq(egw_edits(update.change_set()).length(), 3)
  assert_eq(peer.text(), "(f, x) => f x + 1")
}

///|
test "egw remote edits reach editor peers and SyncSession replicas as change sets" {
  let alice = EditorPeer("alice")
  let bob = EditorPeer("bob")
  let replica = ReplicaPeer("replica")
  ignore(alice.insert(0, "(x) => x"))
  let received = bob.receive_from(alice)
  assert_eq(received.origin, Remote)
  let replicated = replica.pull(alice)
  assert_eq(replicated, received.change_set())
  // A multi-hunk remote edit with non-BMP text in between the hunks.
  ignore(
    alice.edit([
      { start: 0, end: 0, text: "😀", },
      { start: 2, end: 2, text: ", y", },
      { start: 8, end: 8, text: " + 漢", },
    ]),
  )
  let received = bob.receive_from(alice)
  let replicated = replica.pull(alice)
  assert_eq(egw_edits(replicated), [
    { start: 0, end: 0, text: "😀", },
    { start: 2, end: 2, text: ", y", },
    { start: 8, end: 8, text: " + 漢", },
  ])
  assert_eq(alice.text(), "😀(x, y) => x + 漢")
  assert_eq(replicated, received.change_set())
  assert_eq(bob.text(), alice.text())
  assert_eq(replica.state.text(), alice.text())
  // A redelivered message is an exact, empty change at the current length.
  let message = alice.editor.export_since(@egw.Version::empty())
  let transition = replica.state
    .sync()
    .apply_transition_with_limits(message, egw_limits())
  match transition.publication() {
    Exact(changes) => {
      assert_true(changes.is_empty())
      assert_eq(changes.old_length, replica.state.text().length())
      ignore(replica.parser.apply_changes(changes))
    }
    _ => fail("duplicate delivery must publish an exact empty change")
  }
  egw_assert_parse_matches(replica.parser.snapshot(), alice.text())
}

///|
test "egw sync limits reject a message before the parser sees any change" {
  let alice = EditorPeer("alice")
  let replica = ReplicaPeer("replica")
  ignore(alice.insert(0, "(x) => x"))
  let version = replica.state.version()
  let message = alice.editor.export_since(version)
  let limits = @egw_sync.Limits::Limits(max_decoded_operations=2)
  let result = Ok(
    replica.state.sync().apply_transition_with_limits(message, limits),
  ) catch {
    error => Err(error)
  }
  // Eight decoded operations exceed the limit of two: nothing is admitted,
  // so no change set exists for the parser to receive.
  assert_true(
    result
    is Err(
      @egw.TextError::SyncFailed(
        @egw_sync.Failure::LimitExceeded(
          kind=DecodedOperations,
          limit=2,
          actual=8,
        ),
      ),
    ),
  )
  assert_eq(replica.state.version(), version)
  assert_eq(replica.state.text(), "")
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), "(x) => x")
}

///|
test "egw undo and redo publish exact restoring change sets" {
  let alice = EditorPeer("alice")
  let replica = ReplicaPeer("replica")
  ignore(alice.insert(0, "fn compute(x, y) {\n  let sum = x + y\n  sum\n}"))
  ignore(replica.pull(alice))
  let original = alice.text()
  // A large deletion, undone in one restoring insertion, then redone and undone.
  let deleted = "fn compute\n}"
  ignore(alice.edit([{ start: 10, end: original.length() - 2, text: "", }]))
  assert_eq(alice.text(), deleted)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), deleted)
  let restored = alice.undo()
  assert_eq(restored.origin, Undo)
  assert_eq(egw_edits(restored.change_set()), [
    { start: 10, end: 10, text: original[10:original.length() - 2].to_owned(), },
  ])
  assert_eq(alice.text(), original)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), original)
  let redone_delete = alice.redo()
  assert_eq(redone_delete.origin, Redo)
  assert_eq(egw_edits(redone_delete.change_set()), [
    { start: 10, end: original.length() - 2, text: "", },
  ])
  assert_eq(alice.text(), deleted)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), deleted)
  ignore(alice.undo())
  assert_eq(alice.text(), original)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), original)
  // A multi-hunk request, undone and redone as one multi-hunk change.
  let edited = "fn 日本(x, y) {\n  let total😀 = x + y\n  total😀\n}"
  ignore(
    alice.edit([
      { start: 3, end: 10, text: "日本", },
      { start: 25, end: 28, text: "total😀", },
      { start: 39, end: 42, text: "total😀", },
    ]),
  )
  assert_eq(alice.text(), edited)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), edited)
  let undone = alice.undo()
  assert_eq(egw_edits(undone.change_set()).length(), 3)
  assert_eq(alice.text(), original)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), original)
  let redone = alice.redo()
  assert_eq(redone.origin, Redo)
  assert_eq(egw_edits(redone.change_set()).length(), 3)
  assert_eq(alice.text(), edited)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), edited)
  ignore(alice.undo())
  assert_eq(alice.text(), original)
  ignore(replica.pull(alice))
  assert_eq(replica.state.text(), original)
}

///|
test "egw concurrent peers converge regardless of delivery order" {
  let peers = [EditorPeer("a"), EditorPeer("b"), EditorPeer("c")]
  ignore(peers[0].insert(0, "(f, x) => f x"))
  ignore(peers[1].receive_from(peers[0]))
  ignore(peers[2].receive_from(peers[0]))
  // Concurrent edits on every peer, including a syntax-breaking one.
  ignore(peers[0].insert(13, " + 1"))
  ignore(
    peers[1].edit([
      { start: 0, end: 0, text: "😀", },
      { start: 4, end: 5, text: "y", },
    ]),
  )
  ignore(peers[2].edit([{ start: 10, end: 11, text: "日本 (", }]))
  // Every peer receives the others in a different order.
  ignore(peers[0].receive_from(peers[1]))
  ignore(peers[0].receive_from(peers[2]))
  ignore(peers[1].receive_from(peers[2]))
  ignore(peers[1].receive_from(peers[0]))
  ignore(peers[2].receive_from(peers[0]))
  ignore(peers[2].receive_from(peers[1]))
  let text = peers[0].text()
  let syntax = peers[0].parser.snapshot().syntax
  for peer in peers {
    assert_eq(peer.text(), text)
    assert_eq(peer.parser.snapshot().source, text)
    assert_eq(peer.parser.snapshot().syntax, syntax)
  }
  assert_eq(syntax, egw_full_parse(text).syntax)
}

///|
/// Identifier leaves of `syntax`, keyed by their text.
fn egw_ident_leaves(
  syntax : @seam.SyntaxNode,
) -> Array[@projection.LeafSpan[String]] {
  let ident = @syntax.SyntaxKind::IdentToken.to_raw()
  syntax
  .tokens()
  .filter(token => token.kind() == ident)
  .map(token => {
    @projection.LeafSpan(
      range=try! @diagnostic.TextRange::from_offsets(token.start(), token.end()),
      key=token.text().to_owned(),
    )
  })
  .collect()
}

///|
fn egw_identity_ids(
  state : @loom_reactive.ModelState[
    @projection.IdentityBaseline[String, Int32],
    String,
  ],
) -> Array[Int32] raise {
  guard state is Accepted(accepted) else { fail("expected an accepted model") }
  accepted.model.leaves.iter().map(leaf => leaf.id).collect()
}

///|
test "egw syntax errors and recovery keep last-good identity baselines" {
  let alice = EditorPeer("alice")
  let bob = EditorPeer("bob")
  let reactive = @lambda.new_reactive_parser(egw_source_id(), "")
  let mut next_id = 0
  let allocate = (_ : @projection.LeafSpan[String]) => {
    let id = next_id
    next_id += 1
    id
  }
  let watch = reactive.keep_last_good((
    candidate : @loom_reactive.Candidate[
      @projection.IdentityBaseline[String, Int32],
    ],
  ) => {
    if !candidate.diagnostics.is_empty() {
      return Reject("syntax error")
    }
    let leaves = egw_ident_leaves(candidate.syntax)
    let baseline = match (candidate.last_accepted, candidate.edits) {
      (None, _) =>
        @projection.IdentityBaseline::from_leaves(leaves[:], allocate~)
      (Some(accepted), Recorded(edits)) =>
        try! accepted.model.follow_or_rescue(edits, to=leaves[:], allocate~)
      (Some(accepted), Lost) =>
        accepted.model.rematch_by_unique_key(to=leaves[:], allocate~)
    }
    Accept(baseline)
  })
  // Bob's received change sets drive the reactive pipeline directly.
  let deliver = () => {
    let update = bob.receive_from(alice)
    reactive.apply_changes(update.change_set())
    egw_assert_parse_matches(reactive.snapshot(), bob.text())
  }
  ignore(alice.insert(0, "(f, x) => f x"))
  deliver()
  // Shared keys: only recorded edits, never key matching, can keep these IDs.
  assert_eq(egw_identity_ids(watch.state()), [0, 1, 2, 3])
  ignore(alice.insert(13, " +"))
  deliver()
  assert_true(watch.state() is Rejected(..))
  ignore(
    alice.edit([
      { start: 0, end: 0, text: "😀", },
      { start: 6, end: 7, text: "", },
    ]),
  )
  deliver()
  assert_true(watch.state() is Rejected(..))
  // Recover: the surviving f/x leaves keep their IDs across rejected steps.
  ignore(
    alice.edit([
      { start: 0, end: 2, text: "", },
      { start: 8, end: 8, text: " ", },
      { start: 16, end: 16, text: " 1", },
    ]),
  )
  deliver()
  assert_eq(bob.text(), "(f, x) => f x + 1")
  assert_eq(egw_identity_ids(watch.state()), [0, 1, 2, 3])
  // An undo that reintroduces the error is rejected; redo recovers again.
  ignore(alice.undo())
  deliver()
  assert_true(watch.state() is Rejected(..))
  ignore(alice.redo())
  deliver()
  assert_eq(egw_identity_ids(watch.state()), [0, 1, 2, 3])
  // Deleting the leading bindings while shifting the trailing `f x` across
  // rejected steps requires ordered per-step edit history: neither empty
  // history nor a single composed ChangeSet preserves `[2, 3]`.
  ignore(alice.edit([{ start: 10, end: 11, text: "+", }]))
  deliver()
  assert_eq(bob.text(), "(f, x) => + x + 1")
  assert_true(watch.state() is Rejected(..))
  ignore(alice.edit([{ start: 0, end: 10, text: "", }]))
  deliver()
  assert_eq(bob.text(), "+ x + 1")
  assert_true(watch.state() is Rejected(..))
  ignore(alice.edit([{ start: 0, end: 1, text: "f", }]))
  deliver()
  assert_eq(bob.text(), "f x + 1")
  assert_eq(egw_identity_ids(watch.state()), [2, 3])
  watch.detach()
}

///|
/// Deterministic LCG for the randomized differential test.
fn egw_next(state : Int32) -> Int32 {
  (state * 1103515245 + 12345) & 0x7fffffff
}

///|
test "egw randomized edits keep incremental parses equal to full parses" {
  let alphabet = [
    "x", "f", " ", "(", ")", "=>", "+", "1", ",", "let ", "=", "\n", "日", "😀",
    "if ", "then ", "else ", "{", "}",
  ]
  for seed in [1, 7, 42, 1234, 99991] {
    let peers = [EditorPeer("p0"), EditorPeer("p1"), EditorPeer("p2")]
    let replica = ReplicaPeer("replica")
    let mut state = seed
    for _ in 0..<120 {
      state = egw_next(state)
      let peer = peers[state % peers.length()]
      state = egw_next(state)
      match state % 10 {
        0 | 1 | 2 | 3 => {
          let boundaries = egw_boundaries(peer.text())
          state = egw_next(state)
          let at = boundaries[state % boundaries.length()]
          state = egw_next(state)
          ignore(peer.insert(at, alphabet[state % alphabet.length()]))
        }
        4 | 5 => {
          // Up to three nonoverlapping hunks in one request.
          let boundaries = egw_boundaries(peer.text())
          let picks : Array[Int32] = []
          for _ in 0..<6 {
            state = egw_next(state)
            picks.push(boundaries[state % boundaries.length()])
          }
          picks.sort()
          let edits : Array[@text_change.Edit] = []
          for index = 0; index < 6; index = index + 2 {
            let start = picks[index]
            let end = picks[index + 1]
            let overlaps = edits.iter().any(edit => start < edit.end)
            if !overlaps && (start != end || index == 0) {
              state = egw_next(state)
              edits.push({
                start,
                end,
                text: alphabet[state % alphabet.length()],
              })
            }
          }
          ignore(peer.edit(edits))
        }
        6 => if peer.editor.can_undo() { ignore(peer.undo()) }
        7 => if peer.editor.can_redo() { ignore(peer.redo()) }
        _ => {
          state = egw_next(state)
          let from = peers[state % peers.length()]
          if !physical_equal(from, peer) {
            ignore(peer.receive_from(from))
          }
        }
      }
      state = egw_next(state)
      if state % 3 == 0 {
        state = egw_next(state)
        ignore(replica.pull(peers[state % peers.length()]))
      }
    }
    // Full exchange: every peer and the replica converge on one parse.
    for _ in 0..<2 {
      for receiver in peers {
        for sender in peers {
          if !physical_equal(receiver, sender) {
            ignore(receiver.receive_from(sender))
          }
        }
      }
    }
    for sender in peers {
      ignore(replica.pull(sender))
    }
    let text = peers[0].text()
    let full = egw_full_parse(text)
    for peer in peers {
      assert_eq(peer.text(), text)
      assert_eq(peer.parser.snapshot().syntax, full.syntax)
    }
    assert_eq(replica.state.text(), text)
    assert_eq(replica.parser.snapshot().syntax, full.syntax)
    assert_true(replica.exact_publications > 0)
  }
}
