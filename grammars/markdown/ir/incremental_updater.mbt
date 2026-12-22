///|
priv struct ReactiveMarkdownDocumentRoot {
  cst : @seam.CstNode
  start : Int32
}

///|
priv struct ReactiveMarkdownBlockSlot {
  cst : @seam.CstNode
  start : Int32
  document_child_index : Int32
}

///|
priv struct ReactiveMarkdownDocumentLayout {
  origin : Origin
  blocks : Array[ReactiveMarkdownBlockSlot]
}

///|
fn is_document_flow_block(node : @seam.SyntaxNode) -> Bool {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    @syntax.HeadingNode
    | @syntax.ParagraphNode
    | @syntax.BlockQuoteNode
    | @syntax.UnorderedListNode
    | @syntax.OrderedListNode
    | @syntax.CodeBlockNode
    | @syntax.HtmlBlockNode
    | @syntax.ThematicBreakNode
    | @syntax.ErrorNode => true
    _ => false
  }
}

///|
fn reactive_markdown_document_root(
  syntax : @seam.SyntaxNode,
) -> ReactiveMarkdownDocumentRoot {
  let root = syntax_root(syntax)
  { cst: root.cst_node(), start: root.start(), }
}

///|
fn reactive_markdown_syntax_root(
  root : ReactiveMarkdownDocumentRoot,
) -> @seam.SyntaxNode {
  @seam.SyntaxNode(root.cst, offset=root.start)
}

///|
fn reactive_markdown_document_layout(
  root : ReactiveMarkdownDocumentRoot,
) -> ReactiveMarkdownDocumentLayout {
  let syntax = reactive_markdown_syntax_root(root)
  let blocks : Array[ReactiveMarkdownBlockSlot] = [
    for child_index, child in syntax.children() if is_document_flow_block(child) => {
      {
        cst: child.cst_node(),
        start: child.start(),
        document_child_index: child_index,
      }
    }
  ]
  { origin: origin_from_node(syntax), blocks, }
}

///|
priv struct CachedDocument {
  root : ReactiveMarkdownDocumentRoot
  document : Node
  diagnostics_clean : Bool
}

///|
/// Result of advancing an `IncrementalUpdater` to a new parser snapshot.
#derive(Eq, Debug)
pub struct IncrementalUpdate {
  root : Node
  matched_previous_block_indices : ReadOnlyArray[Int32?]
}

///|
pub extend IncrementalUpdate with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend IncrementalUpdate with Eq::{equal, not_equal}

///|
/// Stateful incremental IR updater that reuses unchanged top-level blocks
/// across consecutive parser snapshots and reports safe previous-block indices.
pub struct IncrementalUpdater {
  priv extensions : Extensions
  priv mut previous : CachedDocument?
}

///|
pub fn IncrementalUpdater::IncrementalUpdater(
  extensions~ : Extensions = Extensions::none(),
) -> IncrementalUpdater {
  { extensions, previous: None, }
}

///|
fn IncrementalUpdater::direct_document(
  self : IncrementalUpdater,
  snapshot : @loom.ParseSnapshot,
) -> (Node, Array[Int32?], CachedDocument) {
  let root = reactive_markdown_document_root(snapshot.syntax)
  let document = from_syntax_snapshot(snapshot, extensions=self.extensions)
  (
    document,
    Array::make(document.children().length(), None),
    { root, document, diagnostics_clean: snapshot.diagnostics.is_empty(), },
  )
}

///|
fn document_update_node_can_shift(ir : Node) -> Bool {
  // Keep this match exhaustive: every new semantic variant must make an
  // explicit origin-shift decision before it can enter the reuse path.
  match ir.view() {
    Link(surface~, ..) | Image(surface~, ..) =>
      surface.form is LinkReferenceForm::Inline
    Raw(..) | Recovered(..) => false
    Document
    | Heading(..)
    | Paragraph
    | BlockQuote
    | UnorderedList(..)
    | OrderedList(..)
    | ListItem(..)
    | OrderedListItem(..)
    | CodeBlock(..)
    | HtmlBlock(..)
    | ThematicBreak
    | Text(..)
    | Strong
    | Emphasis
    | InlineCode(..)
    | Autolink(..)
    | InlineHtml(..)
    | SoftBreak
    | HardBreak(..)
    | Unsupported(..) => true
  }
}

///|
fn document_update_can_shift(ir : Node) -> Bool {
  let pending = [ir]
  while !pending.is_empty() {
    let current = pending.pop().unwrap()
    if !document_update_node_can_shift(current) {
      return false
    }
    for child in current.children() {
      pending.push(child)
    }
  }
  true
}

///|
fn document_update_first_cst_child(cst : @seam.CstNode) -> @seam.CstNode? {
  cst.first_child()
}

///|
fn document_update_last_cst_child(cst : @seam.CstNode) -> @seam.CstNode? {
  let children = cst.elements()
  for index in children.length()>..0 {
    match children[index] {
      @seam.CstElement::Node(node) => return Some(node)
      @seam.CstElement::Token(_) => ()
    }
  }
  None
}

///|
fn document_update_has_boundary_continuity(
  previous : ReactiveMarkdownDocumentRoot,
  current : ReactiveMarkdownDocumentRoot,
) -> Bool {
  match
    (
      document_update_first_cst_child(previous.cst),
      document_update_first_cst_child(current.cst),
    ) {
    (Some(before), Some(after)) if before == after => return true
    _ => ()
  }
  match
    (
      document_update_last_cst_child(previous.cst),
      document_update_last_cst_child(current.cst),
    ) {
    (Some(before), Some(after)) => before == after
    _ => false
  }
}

///|
fn IncrementalUpdater::next_document(
  self : IncrementalUpdater,
  snapshot : @loom.ParseSnapshot,
  previous : CachedDocument,
) -> (Node, Array[Int32?], CachedDocument) {
  let current_root = reactive_markdown_document_root(snapshot.syntax)
  if previous.diagnostics_clean &&
    snapshot.diagnostics.is_empty() &&
    previous.root.start == current_root.start &&
    previous.root.cst == current_root.cst {
    return (
      previous.document,
      Array::makei(previous.document.children().length(), index => Some(index)),
      previous,
    )
  }
  if !document_update_has_boundary_continuity(previous.root, current_root) ||
    !previous.diagnostics_clean ||
    !snapshot.diagnostics.is_empty() {
    return self.direct_document(snapshot)
  }
  let current_syntax = reactive_markdown_syntax_root(current_root)
  let current_layout = reactive_markdown_document_layout(current_root)
  let definitions = collect_link_reference_definitions(current_syntax)
  let previous_definitions = collect_link_reference_definitions(
    reactive_markdown_syntax_root(previous.root),
  )
  if definitions != previous_definitions {
    return self.direct_document(snapshot)
  }
  let previous_layout = reactive_markdown_document_layout(previous.root)
  let previous_children = previous.document.children()
  guard previous_children.length() == previous_layout.blocks.length() else {
    abort("Markdown document update layout mismatch")
  }
  let block_count = current_layout.blocks.length()
  if previous_layout.blocks.length() != block_count {
    return self.direct_document(snapshot)
  }
  fn reusable(index : Int32) -> Bool {
    let before = previous_layout.blocks[index]
    let after = current_layout.blocks[index]
    before.cst == after.cst &&
    (
      before.start == after.start ||
      document_update_can_shift(previous_children[index])
    )
  }
  let mut hit_count = 0
  for index in 0..<block_count {
    if reusable(index) {
      hit_count += 1
    }
  }
  if block_count - hit_count != 1 {
    return self.direct_document(snapshot)
  }
  let current_children = current_syntax.children().to_array()
  let children : Array[Node] = []
  let matches : Array[Int32?] = []
  for index, slot in current_layout.blocks {
    if reusable(index) {
      let before = previous_layout.blocks[index]
      let cached = previous_children[index]
      children.push(
        if before.start == slot.start {
          cached
        } else {
          shift_node_origins(cached, slot.start - before.start)
        },
      )
      matches.push(Some(index))
    } else {
      let current = current_children[slot.document_child_index]
      guard current.cst_node() == slot.cst else {
        abort("Markdown document update CST mismatch")
      }
      children.push(
        lower_document_block(
          snapshot.source_id,
          current,
          snapshot.source,
          label => definitions.lookup(label),
          origin => {
            diagnostics_in_origin(
              snapshot.source_id,
              snapshot.diagnostics,
              origin,
            )
          },
          extensions=self.extensions,
        ),
      )
      matches.push(None)
    }
  }
  let document = Node::document(children, current_layout.origin)
  (
    document,
    matches,
    { root: current_root, document, diagnostics_clean: true, },
  )
}

///|
/// Validate the partial injective match relation before it reaches a consumer.
fn validated_document_update_matches(
  matches : Array[Int32?],
  previous_block_count : Int32?,
) -> Array[Int32?] {
  guard previous_block_count is Some(count) else {
    return Array::make(matches.length(), None)
  }
  let seen = Array::make(count, false)
  for match_index in matches {
    guard match_index is Some(index) else { continue }
    if index < 0 || index >= count || seen[index] {
      return Array::make(matches.length(), None)
    }
    seen[index] = true
  }
  matches
}

///|
/// Advance the updater to `snapshot` and return the canonical IR document
/// alongside validated previous top-level block matches.
pub fn IncrementalUpdater::update(
  self : IncrementalUpdater,
  snapshot : @loom.ParseSnapshot,
) -> IncrementalUpdate {
  let previous_block_count = self.previous.map(previous => {
    previous.document.children().length()
  })
  let (ir, raw_matches, next) = match self.previous {
    Some(previous) => self.next_document(snapshot, previous)
    None => self.direct_document(snapshot)
  }
  let matches = validated_document_update_matches(
    raw_matches, previous_block_count,
  )
  self.previous = Some(next)
  {
    root: ir,
    matched_previous_block_indices: ReadOnlyArray::from_array(matches),
  }
}

///|
fn lower_document_block(
  source_id : @diagnostic.SourceId,
  block : @seam.SyntaxNode,
  source : String,
  lookup : (String) -> LinkReferenceDefinition?,
  diagnostics_in_block : (Origin) -> Array[@diagnostic.Diagnostic],
  extensions~ : Extensions = Extensions::none(),
) -> Node {
  let context : LoweringContext = {
    source_id,
    source,
    reference_definition_lookup: lookup,
    diagnostics_in_origin: diagnostics_in_block,
    extensions,
  }
  fn lower(node : @seam.SyntaxNode) -> Node {
    fold_node_with_diags(node, lower, context)
  }
  decode_text_entities(lower(block), source)
}

///|
fn shift_origin(origin : Origin, delta : Int32) -> Origin {
  Origin(start=origin.start + delta, end=origin.end + delta)
}

///|
fn shift_optional_origin(origin : Origin?, delta : Int32) -> Origin? {
  origin.map(value => shift_origin(value, delta))
}

///|
fn shift_task(task : Task?, delta : Int32) -> Task? {
  task.map(task => {
    Task(
      checked=task.checked,
      marker_origin=shift_origin(task.marker_origin, delta),
    )
  })
}

///|
fn shift_link_surface(surface : LinkSurface, delta : Int32) -> LinkSurface {
  let destination_is_block_owned = surface.form is LinkReferenceForm::Inline
  {
    form: surface.form,
    label_origin: shift_optional_origin(surface.label_origin, delta),
    reference_label_origin: shift_optional_origin(
      surface.reference_label_origin,
      delta,
    ),
    destination_origin: if destination_is_block_owned {
      shift_optional_origin(surface.destination_origin, delta)
    } else {
      surface.destination_origin
    },
    title_origin: if destination_is_block_owned {
      shift_optional_origin(surface.title_origin, delta)
    } else {
      surface.title_origin
    },
  }
}

///|
fn shift_node_origins(ir : Node, delta : Int32) -> Node {
  let node : NodeKind = match ir.node {
    Document(children) =>
      Document(children.map(child => shift_node_origins(child, delta)))
    Heading(depth, children, content_origin) =>
      Heading(
        depth,
        children.map(child => shift_node_origins(child, delta)),
        shift_optional_origin(content_origin, delta),
      )
    Paragraph(children, content_origin) =>
      Paragraph(
        children.map(child => shift_node_origins(child, delta)),
        shift_optional_origin(content_origin, delta),
      )
    BlockQuote(children) =>
      BlockQuote(children.map(child => shift_node_origins(child, delta)))
    UnorderedList(children, spread, marker) =>
      UnorderedList(
        children.map(child => shift_node_origins(child, delta)),
        spread,
        marker,
      )
    OrderedList(children, spread, marker) =>
      OrderedList(
        children.map(child => shift_node_origins(child, delta)),
        spread,
        marker,
      )
    ListItem(children, spread, content_origin, marker, task) =>
      ListItem(
        children.map(child => shift_node_origins(child, delta)),
        spread,
        shift_optional_origin(content_origin, delta),
        marker,
        shift_task(task, delta),
      )
    OrderedListItem(children, spread, content_origin, marker, task) =>
      OrderedListItem(
        children.map(child => shift_node_origins(child, delta)),
        spread,
        shift_optional_origin(content_origin, delta),
        marker,
        shift_task(task, delta),
      )
    CodeBlock(value, kind, content_origin) =>
      CodeBlock(value, kind, shift_optional_origin(content_origin, delta))
    HtmlBlock(value, content_origin) =>
      HtmlBlock(value, shift_optional_origin(content_origin, delta))
    ThematicBreak => ThematicBreak
    Text(value) => Text(value)
    Bold(children, content_origin) =>
      Bold(
        children.map(child => shift_node_origins(child, delta)),
        shift_optional_origin(content_origin, delta),
      )
    Italic(children, content_origin) =>
      Italic(
        children.map(child => shift_node_origins(child, delta)),
        shift_optional_origin(content_origin, delta),
      )
    InlineCode(value, content_origin) =>
      InlineCode(value, shift_optional_origin(content_origin, delta))
    Link(children, destination, title, surface) =>
      Link(
        children.map(child => shift_node_origins(child, delta)),
        destination,
        title,
        shift_link_surface(surface, delta),
      )
    Image(children, destination, title, surface) =>
      Image(
        children.map(child => shift_node_origins(child, delta)),
        destination,
        title,
        shift_link_surface(surface, delta),
      )
    Autolink(kind, display, destination, display_origin, destination_origin) =>
      Autolink(
        kind,
        display,
        destination,
        shift_optional_origin(display_origin, delta),
        shift_optional_origin(destination_origin, delta),
      )
    InlineHtml(value, content_origin) =>
      InlineHtml(value, shift_optional_origin(content_origin, delta))
    SoftBreak => SoftBreak
    HardBreak(surface) => HardBreak(surface)
    Unsupported(message) => Unsupported(message)
    Raw(value, diagnostics) => Raw(value, diagnostics)
    Recovered(message, diagnostics) => Recovered(message, diagnostics)
  }
  { node, origin: shift_origin(ir.origin, delta), }
}
