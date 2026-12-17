///|
/// Detached, opaque semantic node owned by one document snapshot.
pub struct Node {
  priv document_marker : Ref[Unit]
  priv node : @ir.Node
}

///|
/// Return this detached document's retained semantic root.
pub fn Document::root(self : Document) -> Node {
  { document_marker: self.node_marker, node: self.ir, }
}

///|
/// Return the exhaustive readonly typed view of this node.
pub fn Node::view(self : Node) -> @ir.View {
  self.node.view()
}

///|
/// Return the byte-offset source origin of this node.
pub fn Node::origin(self : Node) -> @ir.Origin {
  self.node.origin()
}

///|
/// Return detached opaque child nodes.
pub fn Node::children(self : Node) -> ReadOnlyArray[Node] {
  ReadOnlyArray::from_iter(
    self.node
    .children()
    .iter()
    .map(node => { document_marker: self.document_marker, node, }),
  )
}
