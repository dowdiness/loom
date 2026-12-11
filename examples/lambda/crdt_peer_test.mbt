// Simulated two-peer CRDT convergence test.
// Each peer has a String (the text) and a @loom.Parser.
// We apply @text_change.ChangeSet sequences to both peers and assert convergence.

///|
struct Peer {
  mut text : String
  parser : @loom.Parser
}

///|
fn Peer::new(source_id : @diagnostic.SourceId, source : String) -> Peer {
  let parser = @lambda.new_parser(source_id, source)
  { text: source, parser, }
}

///|
fn Peer::apply(self : Peer, changes : @text_change.ChangeSet) -> Unit {
  let snap = try! self.parser.apply_changes(changes)
  self.text = snap.source
}

///|
fn Peer::term(self : Peer) -> @ast.Term {
  @lambda.syntax_node_to_term(self.parser.snapshot().syntax)
}

///|
test "two peers converge after sequential sync" {
  let source_id = @diagnostic.SourceId("lambda-crdt-peer-sequential")
  // Both peers start empty
  let peer_a = Peer::new(source_id, "")
  let peer_b = Peer::new(source_id, "")
  // Peer A types "(x) => x"
  let changes_a = @text_change.ChangeSet(source_length=0, changes=[
    @text_change.TextChange::ReplaceRange(
      start=0,
      delete_len=0,
      inserted="(x) => x",
    ),
  ])
  peer_a.apply(changes_a)
  // Peer B receives A's edit
  peer_b.apply(changes_a)
  // Both should have same text
  inspect(peer_a.text == peer_b.text, content="true")
  // Both should parse to the same Term
  inspect(peer_a.term() == peer_b.term(), content="true")
}

///|
test "two peers converge after two rounds of sync" {
  let source_id = @diagnostic.SourceId("lambda-crdt-peer-two-rounds")
  let peer_a = Peer::new(source_id, "")
  let peer_b = Peer::new(source_id, "")
  // Round 1: A types initial expression, B gets it
  let changes1 = @text_change.ChangeSet(source_length=0, changes=[
    @text_change.TextChange::ReplaceRange(start=0, delete_len=0, inserted="42"),
  ])
  peer_a.apply(changes1)
  peer_b.apply(changes1)
  // Round 2: A extends, B gets it
  let changes2 = @text_change.ChangeSet(source_length=2, changes=[
    @text_change.TextChange::ReplaceRange(
      start=2,
      delete_len=0,
      inserted=" + 1",
    ),
  ])
  peer_a.apply(changes2)
  peer_b.apply(changes2)
  // Both converge
  inspect(peer_a.text, content="42 + 1")
  inspect(peer_b.text, content="42 + 1")
  inspect(peer_a.term() == peer_b.term(), content="true")
}

///|
test "tree_diff confirms incremental parse matches full reparse after sync" {
  let source_id = @diagnostic.SourceId("lambda-crdt-peer-tree-diff")
  let peer = Peer::new(source_id, "42")
  let changes = @text_change.ChangeSet(source_length=2, changes=[
    @text_change.TextChange::ReplaceRange(
      start=2,
      delete_len=0,
      inserted=" + 1",
    ),
  ])
  peer.apply(changes)
  let full_term = try! @lambda.parse(source_id, peer.text)
  inspect(peer.term() == full_term, content="true")
}
