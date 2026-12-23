///|
priv struct CachedDocumentUpdate {
  snapshot : @loom.ParseSnapshot
  document : Document
  nodes : ReadOnlyArray[Node]
  mut identity_blocks : Array[TopLevelBlock]?
}

///|
/// Stateful producer of canonical Markdown document updates from parse snapshots.
///
/// The producer retains exactly one semantic baseline. It reports only safe
/// position-independent matches to its direct previous result and never
/// allocates renderer keys. Callers supply snapshots from any parser
/// (`@loom.Parser`, `@loom_reactive.Parser`, or `parse_once`).
pub struct DocumentUpdates {
  priv updater : @ir.IncrementalUpdater
  priv domain : Ref[Unit]
  priv mut next_sequence : Int32
  priv mut previous_sequence : Int32?
  priv mut cached : CachedDocumentUpdate?
}

///|
/// Create a document-update producer with fixed Markdown extensions.
///
/// Extensions are fixed for the producer lifetime. Each producer has a
/// distinct update domain so `PreviousUpdate` tokens cannot cross lifetimes.
pub fn DocumentUpdates::DocumentUpdates(
  extensions~ : @ir.Extensions = @ir.Extensions::none(),
) -> DocumentUpdates {
  {
    updater: @ir.IncrementalUpdater(extensions~),
    domain: Ref::Ref(()),
    next_sequence: 0,
    previous_sequence: None,
    cached: None,
  }
}

///|
/// Produce the canonical document and safe matches for `snapshot`.
///
/// The completed update is built before the sole retained baseline and update
/// sequence advance. Repeated calls therefore create distinct direct-previous
/// positions even when the snapshot has not changed.
pub fn DocumentUpdates::update(
  self : DocumentUpdates,
  snapshot : @loom.ParseSnapshot,
) -> DocumentUpdate {
  match self.cached {
    Some(cached) if physical_equal(cached.snapshot, snapshot) &&
      snapshot.diagnostics.is_empty() => {
      let blocks = match cached.identity_blocks {
        Some(blocks) => blocks
        None => {
          let blocks = Array::makei(cached.nodes.length(), index => {
            node: cached.nodes[index],
            matched_previous_block_index: Some(index),
          })
          cached.identity_blocks = Some(blocks)
          blocks
        }
      }
      let sequence = self.next_sequence
      let update : DocumentUpdate = {
        document: cached.document,
        blocks,
        domain: self.domain,
        sequence,
        previous_sequence: self.previous_sequence,
      }
      self.next_sequence += 1
      self.previous_sequence = Some(sequence)
      return update
    }
    _ => ()
  }
  let update = self.updater.update(snapshot)
  let document = document_from_snapshot(snapshot, update.root)
  let nodes = document.root().children()
  let matches = update.matched_previous_block_indices
  guard nodes.length() == matches.length() else {
    abort("Markdown document update block count mismatch")
  }
  let blocks = Array::makei(nodes.length(), index => {
    node: nodes[index],
    matched_previous_block_index: matches[index],
  })
  self.cached = if snapshot.diagnostics.is_empty() {
    Some({ snapshot, document, nodes, identity_blocks: None, })
  } else {
    None
  }
  let sequence = self.next_sequence
  let update : DocumentUpdate = {
    document,
    blocks,
    domain: self.domain,
    sequence,
    previous_sequence: self.previous_sequence,
  }
  self.next_sequence += 1
  self.previous_sequence = Some(sequence)
  update
}
