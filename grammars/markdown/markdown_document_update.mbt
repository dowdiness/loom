///|
/// Lightweight evidence that an accepted update may be the direct previous
/// update used to match a later result.
pub struct PreviousUpdate {
  priv domain : Ref[Unit]
  priv sequence : Int32
}

///|
/// One current top-level semantic block and its optional match in the validated
/// direct previous update.
pub struct TopLevelBlock {
  priv node : Node
  priv matched_previous_block_index : Int32?
}

///|
/// One canonical Markdown document plus top-level matches computed against the
/// producer's direct previous result.
pub struct DocumentUpdate {
  priv document : Document
  priv blocks : Array[TopLevelBlock]
  priv domain : Ref[Unit]
  priv sequence : Int32
  priv previous_sequence : Int32?
}

///|
/// Return the canonical detached document for this update.
pub fn DocumentUpdate::document(self : DocumentUpdate) -> Document {
  self.document
}

///|
/// Return lightweight evidence that this update was accepted by a consumer.
///
/// Pass the value to a later update's `top_level_blocks` call. Positive matches
/// are exposed only when it represents the producer's direct previous update.
pub fn DocumentUpdate::as_previous(self : DocumentUpdate) -> PreviousUpdate {
  { domain: self.domain, sequence: self.sequence, }
}

///|
/// Return current top-level blocks with safely gated direct-previous matches.
///
/// Missing, skipped, or foreign previous updates expose no positive matches.
/// `None` means that no safe correspondence is proven; it does not by itself
/// mean that the block's Markdown content changed.
pub fn DocumentUpdate::top_level_blocks(
  self : DocumentUpdate,
  previous~ : PreviousUpdate?,
) -> ArrayView[TopLevelBlock] {
  let matches_previous = match (previous, self.previous_sequence) {
    (Some(previous), Some(sequence)) =>
      physical_equal(previous.domain, self.domain) &&
      previous.sequence == sequence
    _ => false
  }
  if matches_previous {
    self.blocks[:]
  } else {
    self.blocks.map(block => {
      node: block.node,
      matched_previous_block_index: None,
    })[:]
  }
}

///|
/// Return the current semantic node represented by this top-level block.
pub fn TopLevelBlock::node(self : TopLevelBlock) -> Node {
  self.node
}

///|
/// Return the corresponding block index in the validated direct previous
/// update, when the producer can prove a safe position-independent match.
pub fn TopLevelBlock::matched_previous_block_index(
  self : TopLevelBlock,
) -> Int32? {
  self.matched_previous_block_index
}
