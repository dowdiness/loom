// event-graph-walker integration demo.
// EgwPeer wraps a TextState (real CRDT) + @loom.Parser.
// local_insert() drives both the CRDT doc and the incremental parser.
// bridge_sync() receives a SyncMessage, computes the minimal ChangeSet,
// and drives the incremental parser.

///|
/// Compute a minimal single-range ChangeSet transforming old_text into new_text.
fn diff_to_changeset(
  old_text : String,
  new_text : String,
) -> @text_change.ChangeSet {
  let old_len = old_text.length()
  let new_len = new_text.length()
  let min_len = if old_len < new_len { old_len } else { new_len }
  let mut prefix = 0
  while prefix < min_len &&
        old_text.code_unit_at(prefix) == new_text.code_unit_at(prefix) {
    prefix += 1
  }
  let mut suffix = 0
  while suffix < min_len - prefix &&
        old_text.code_unit_at(old_len - 1 - suffix) ==
        new_text.code_unit_at(new_len - 1 - suffix) {
    suffix += 1
  }
  let delete_len = old_len - prefix - suffix
  let inserted = new_text[prefix:new_len - suffix].to_owned()
  try! @text_change.ChangeSet::without_source(old_length=old_len, edits=[
    @text_change.Edit::{
      start: prefix,
      end: prefix + delete_len,
      text: inserted,
    },
  ])
}

///|
fn drive_parser_update(
  parser : @loom.Parser,
  old_text : String,
  new_text : String,
) -> Unit {
  if old_text == new_text {
    return
  }
  let changes = diff_to_changeset(old_text, new_text)
  try! (parser.apply_changes(changes) |> ignore)
}

///|
struct EgwPeer {
  doc : @egw.TextState
  parser : @loom.Parser
}

///|
fn EgwPeer::EgwPeer(
  source_id : @diagnostic.SourceId,
  agent_id : String,
) -> EgwPeer raise @egw.TextError {
  let doc = @egw.TextState::new(agent_id)
  let parser = @lambda.new_parser(source_id, "")
  { doc, parser, }
}

///|
/// Insert text into the local doc and drive the incremental parser.
fn EgwPeer::local_insert(
  self : EgwPeer,
  pos : @egw.Pos,
  text : String,
) -> Unit raise @egw.TextError {
  let old_text = self.doc.text()
  self.doc.insert(pos, text)
  drive_parser_update(self.parser, old_text, self.doc.text())
}

///|
/// Apply a SyncMessage to the local doc, compute the resulting ChangeSet,
/// and drive the incremental parser.
fn EgwPeer::bridge_sync(
  self : EgwPeer,
  message : @egw.SyncMessage,
) -> Unit raise @egw.TextError {
  let old_text = self.doc.text()
  let transition = self.doc.sync().apply_transition(message)
  match transition.publication() {
    @egw.TextPublication::Exact(_) | @egw.TextPublication::SnapshotRequired =>
      drive_parser_update(self.parser, old_text, self.doc.text())
    @egw.TextPublication::Unavailable(error) => raise error
  }
  ignore(transition.report())
}

///|
test "egw two peers converge: same text and parse tree after sync" {
  let source_id = @diagnostic.SourceId("lambda-crdt-egw-test")
  // Peer A types "42" locally — both doc and parser are updated.
  let peer_a = EgwPeer(source_id, "a")
  let peer_b = EgwPeer(source_id, "b")
  peer_a.local_insert(@egw.Pos::at(0), "42")
  // Export peer A's ops and sync to peer B.
  let msg_a = peer_a.doc.sync().export_all() catch {
      _ => abort("export_all failed")
    }
  peer_b.bridge_sync(msg_a)
  // Both peers now have the same text.
  inspect(peer_a.doc.text() == peer_b.doc.text(), content="true")
  inspect(peer_a.doc.text(), content="42")
  // Both incremental parse trees are structurally identical.
  let tree_a = @lambda.syntax_node_to_term(peer_a.parser.snapshot().syntax)
  let tree_b = @lambda.syntax_node_to_term(peer_b.parser.snapshot().syntax)
  inspect(tree_a == tree_b, content="true")
}
