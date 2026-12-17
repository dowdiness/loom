///|
/// Exhaustive public read view of one Markdown semantic node.
///
/// Children and source attachment stay on `Node`; the view contains
/// only the semantic and rendering metadata needed to interpret this node.
#derive(Eq, Debug)
pub enum NodeView {
  Document
  Heading(depth~ : Int32)
  Paragraph
  BlockQuote
  UnorderedList(spread~ : Bool, marker~ : @token.UnorderedListMarker?)
  OrderedList(spread~ : Bool, marker~ : @token.OrderedListMarker?)
  ListItem(
    spread~ : Bool,
    marker~ : @token.UnorderedListMarker?,
    task_checked~ : Bool?,
  )
  OrderedListItem(
    spread~ : Bool,
    marker~ : @token.OrderedListMarker?,
    task_checked~ : Bool?,
  )
  CodeBlock(info~ : String, value~ : String)
  HtmlBlock(value~ : String)
  ThematicBreak
  Text(value~ : String)
  Strong
  Emphasis
  InlineCode(value~ : String)
  Link(
    destination~ : String,
    title~ : String?,
    reference_form~ : @ir.LinkReferenceForm,
  )
  Image(
    destination~ : String,
    title~ : String?,
    reference_form~ : @ir.LinkReferenceForm,
  )
  Autolink(kind~ : @ir.AutolinkKind, display~ : String, destination~ : String)
  InlineHtml(value~ : String)
  SoftBreak
  HardBreak(form~ : @ir.HardBreakSurface)
  Unsupported(message~ : String)
  Raw(value~ : String)
  Recovered(value~ : String)
}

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
/// Return the exhaustive typed view of this node.
pub fn Node::view(self : Node) -> NodeView {
  node_view_from_ir(self.node.view())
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

///|
fn node_view_from_ir(view : @ir.View) -> NodeView {
  match view {
    @ir.View::Document => NodeView::Document
    Heading(depth~) => NodeView::Heading(depth~)
    Paragraph => NodeView::Paragraph
    BlockQuote => NodeView::BlockQuote
    UnorderedList(spread~, marker~) => NodeView::UnorderedList(spread~, marker~)
    OrderedList(spread~, marker~) => NodeView::OrderedList(spread~, marker~)
    ListItem(spread~, marker~, task~) =>
      NodeView::ListItem(
        spread~,
        marker~,
        task_checked=task.map(task => task.checked),
      )
    OrderedListItem(spread~, marker~, task~) =>
      NodeView::OrderedListItem(
        spread~,
        marker~,
        task_checked=task.map(task => task.checked),
      )
    CodeBlock(info~, value~) => NodeView::CodeBlock(info~, value~)
    HtmlBlock(value~) => NodeView::HtmlBlock(value~)
    ThematicBreak => NodeView::ThematicBreak
    Text(value~) => NodeView::Text(value~)
    Strong => NodeView::Strong
    Emphasis => NodeView::Emphasis
    InlineCode(value~) => NodeView::InlineCode(value~)
    Link(destination~, title~, surface~) =>
      NodeView::Link(destination~, title~, reference_form=surface.form)
    Image(destination~, title~, surface~) =>
      NodeView::Image(destination~, title~, reference_form=surface.form)
    Autolink(kind~, display~, destination~, ..) =>
      NodeView::Autolink(kind~, display~, destination~)
    InlineHtml(value~) => NodeView::InlineHtml(value~)
    SoftBreak => NodeView::SoftBreak
    HardBreak(surface~) => NodeView::HardBreak(form=surface)
    Unsupported(message~) => NodeView::Unsupported(message~)
    Raw(value~) => NodeView::Raw(value~)
    Recovered(value~) => NodeView::Recovered(value~)
  }
}

///|
pub extend NodeView with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend NodeView with Eq::{equal, not_equal}
