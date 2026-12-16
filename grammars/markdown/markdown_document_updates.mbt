///|
/// Parser-bound producer of canonical Markdown document updates.
///
/// The producer retains exactly one semantic baseline. It reports only safe
/// position-independent matches to its direct previous result and never
/// allocates renderer keys. The caller owns and mutates the `ReactiveParser`.
pub struct MarkdownDocumentUpdates {
  priv parser : @reactive.ReactiveParser
  priv updater : @ir.IncrementalUpdater
  priv domain : Ref[Unit]
  priv mut next_sequence : Int32
  priv mut previous_sequence : Int32?
}

///|
/// Attach document-update production to a caller-owned syntax parser.
///
/// Extensions are fixed for the producer lifetime. A replacement producer has
/// a distinct update domain even when it observes the same parser and source.
pub fn MarkdownDocumentUpdates::MarkdownDocumentUpdates(
  parser : @reactive.ReactiveParser,
  extensions~ : @ir.Extensions = @ir.Extensions::none(),
) -> MarkdownDocumentUpdates {
  {
    parser,
    updater: @ir.IncrementalUpdater(extensions~),
    domain: Ref::Ref(()),
    next_sequence: 0,
    previous_sequence: None,
  }
}

///|
/// Produce the canonical document and safe matches for the parser's current
/// snapshot.
///
/// The completed update is built before the sole retained baseline and update
/// sequence advance. Repeated calls therefore create distinct direct-previous
/// positions even when the parser source has not changed.
pub fn MarkdownDocumentUpdates::document_update(
  self : MarkdownDocumentUpdates,
) -> MarkdownDocumentUpdate {
  let snapshot = self.parser.snapshot().read_or_abort()
  let (ir, matches) = self.updater.update(snapshot)
  let document = markdown_document_from_snapshot(snapshot, ir)
  let nodes = document.root().children()
  guard nodes.length() == matches.length() else {
    abort("Markdown document update block count mismatch")
  }
  let blocks = nodes.mapi((index, node) => {
    node,
    matched_previous_block_index: matches[index],
  })
  let sequence = self.next_sequence
  let update : MarkdownDocumentUpdate = {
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
