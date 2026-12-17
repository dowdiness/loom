///|
pub using @ir {
  type Extensions,
  type View,
  type Origin,
  type Task,
  type LinkSurface,
  type LinkReferenceForm,
  type AutolinkKind,
  type HardBreakSurface,
  type UnorderedListMarker,
  type OrderedListMarker,
  type OrderedListDelimiter,
  type RawHtmlPolicy,
  type RawHtmlSurface,
  type HtmlRenderError,
}

///|
/// A detached Markdown document from one complete parser snapshot.
///
/// The document owns source text, diagnostics, and its complete semantic root.
/// It does not retain a parser runtime or require one for later reads.
pub struct Document {
  priv source_id : @diagnostic.SourceId
  priv source : String
  priv diagnostics : @loom.DiagnosticSet
  priv ir : @ir.Node
  priv node_marker : Ref[Unit]
}

///|
/// Parse one source snapshot into a detached semantic document.
///
/// Malformed Markdown is represented by recovered nodes and diagnostics. A
/// raised `Failure` indicates an internal parser or tree-construction defect.
///
/// ```mbt check
/// test {
///   let doc = @markdown.parse("# Hello\n")
///   assert_eq(doc.html(), "<h1>Hello</h1>\n")
/// }
/// ```
pub fn parse(
  source : String,
  source_id~ : @diagnostic.SourceId = @diagnostic.SourceId("markdown"),
  extensions~ : @ir.Extensions = @ir.Extensions::none(),
) -> Document {
  let (cst, diagnostics) = @cst.parse(source_id, source)
  let ir = @ir.from_cst(source_id, cst, source, diagnostics~, extensions~)
  { source_id, source, diagnostics, ir, node_marker: Ref::Ref(()), }
}

///|
/// Build a document from one parser-owned complete snapshot.
fn document_from_snapshot(
  snapshot : @loom.ParseSnapshot,
  ir : @ir.Node,
) -> Document {
  {
    source_id: snapshot.source_id,
    source: snapshot.source,
    diagnostics: snapshot.diagnostics,
    ir,
    node_marker: Ref::Ref(()),
  }
}

///|
pub fn Document::source_id(self : Document) -> @diagnostic.SourceId {
  self.source_id
}

///|
pub fn Document::source(self : Document) -> String {
  self.source
}

///|
pub fn Document::diagnostics(self : Document) -> @loom.DiagnosticSet {
  self.diagnostics
}

///|
/// Return the underlying semantic IR root for advanced consumers.
pub fn Document::ir(self : Document) -> @ir.Node {
  self.ir
}

///|
/// Render this detached Markdown document as HTML.
///
/// Raw HTML is escaped by default.
pub fn Document::html(self : Document) -> String {
  @ir.to_html(self.ir)
}

///|
/// Render this detached Markdown document as HTML with an explicit raw HTML
/// policy.
///
/// Raises `@ir.HtmlRenderError` when `raw_html_policy` is `Reject` and the
/// document contains raw HTML.
pub fn Document::html_checked(
  self : Document,
  raw_html_policy : @ir.RawHtmlPolicy,
) -> String raise @ir.HtmlRenderError {
  @ir.to_html_checked(self.ir, raw_html_policy)
}

///|
/// Convert this detached document to the editor-facing `@ast.Block` projection.
pub fn Document::to_block(self : Document) -> @ast.Block {
  @ir.to_block(self.ir, source=self.source)
}

///|
/// Convert this detached document to mdast-shaped JSON with unist positions.
pub fn Document::to_mdast_json(self : Document) -> Json {
  @ir.to_mdast_json(self.ir, source=self.source)
}

///|
/// Preserve the exact source spelling represented by this detached document.
pub fn Document::preserve_rewrite(self : Document) -> String {
  @ir.preserve_rewrite(self.ir, self.source)
}

///|
/// The semantic region a source-aware consumer may rewrite.
#derive(Eq, Debug)
pub(all) enum SelectionKind {
  WholeNode
  Content
  Destination
  Title
  AutolinkDisplay
}

///|
/// An opaque source selection retained from one `Document`.
#valtype
pub struct Selection {
  priv document : Document
  priv origin : @ir.Origin
}

///|
/// Rewrite this source-owned selection without accepting a free origin.
pub fn Selection::rewrite(
  self : Selection,
  replacement_text : String,
) -> String {
  @ir.local_transform_rewrite(
    self.document.ir,
    self.document.source,
    target_origin=self.origin,
    replacement_text~,
  )
}

///|
fn selection_origin(node : @ir.Node, kind : SelectionKind) -> @ir.Origin? {
  match kind {
    WholeNode => Some(node.origin())
    Content =>
      match node.view() {
        Link(..) | Image(..) => node.label_origin()
        _ => node.content_origin()
      }
    Destination => node.destination_origin()
    Title =>
      match node.view() {
        Link(surface~, ..) => surface.title_origin
        Image(surface~, ..) => surface.title_origin
        _ => None
      }
    AutolinkDisplay =>
      match node.view() {
        Autolink(label_origin~, ..) => label_origin
        _ => None
      }
  }
}

///|
/// Return the source span of a node produced by this exact document snapshot.
pub fn Document::source_span(
  self : Document,
  node : Node,
) -> @diagnostic.SourceSpan? {
  guard physical_equal(self.node_marker, node.document_marker) else {
    return None
  }
  let origin = node.node.origin()
  let range = try
    @diagnostic.TextRange::from_offsets(origin.start, origin.end)
  catch {
    _ => abort("invalid retained Markdown node origin")
  } noraise {
    range => range
  }
  Some(@diagnostic.SourceSpan::SourceSpan(self.source_id, range))
}

///|
/// Select one source-owned semantic region from a node in this document.
pub fn Document::selection(
  self : Document,
  node : Node,
  kind : SelectionKind,
) -> Selection? {
  guard physical_equal(self.node_marker, node.document_marker) else {
    return None
  }
  match selection_origin(node.node, kind) {
    Some(origin) => Some({ document: self, origin, })
    None => None
  }
}

///|
/// Resolve the source snapshot owned by this detached document.
pub impl @diagnostic.SourceResolver for Document with fn resolve_source(
  self,
  source_id,
) {
  guard source_id == self.source_id else { return None }
  Some(
    @diagnostic.SourceSnapshot::SourceSnapshot(
      source_id.value(),
      self.source,
      @diagnostic.LineIndex(self.source),
    ),
  )
}

///|
pub extend Document with @dowdiness/diagnostic.SourceResolver::{resolve_source}

///|
pub extend SelectionKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend SelectionKind with Eq::{equal, not_equal}
