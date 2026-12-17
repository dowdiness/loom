///|
/// Experimental source origin for MarkdownIR nodes.
///
/// Offsets are half-open UTF-16 code-unit source ranges, matching
/// `@seam.SyntaxNode::start` / `end`. Origins point back to the original
/// source; MarkdownIR does not copy CST tokens or trivia.
#derive(Eq, Debug)
pub struct Origin {
  priv start : Int32
  priv end : Int32
}

///|
fn Origin::Origin(
  start~ : Int32,
  end~ : Int32,
) -> Origin {
  guard start >= 0 && start <= end else { abort("invalid MarkdownIR origin") }
  { start, end, }
}

///|
pub fn Origin::start(self : Origin) -> Int32 {
  self.start
}

///|
pub fn Origin::end(self : Origin) -> Int32 {
  self.end
}

///|
/// Experimental semantic form retained by a Markdown link or image.
#derive(Eq, Debug)
pub(all) enum LinkReferenceForm {
  InlineLinkForm
  FullReferenceLinkForm
  CollapsedReferenceLinkForm
  ShortcutReferenceLinkForm
}

///|
/// Experimental source-aware surface metadata for a Markdown link or image.
///
/// These origins identify semantic source regions. Exact punctuation and
/// trivia remain the responsibility of the CST and source text.
#derive(Eq, Debug)
pub(all) struct LinkSurface {
  form : LinkReferenceForm
  label_origin : Origin?
  reference_label_origin : Origin?
  destination_origin : Origin?
  title_origin : Origin?
}

///|
/// Experimental semantic kind of an autolink.
#derive(Eq, Debug)
pub(all) enum AutolinkKind {
  UriAutolink
  EmailAutolink
}

///|
/// Experimental semantic state and source marker for a GFM task list item.
#derive(Eq, Debug)
pub struct Task {
  priv checked : Bool
  priv marker_origin : Origin
}

///|
fn Task::Task(
  checked~ : Bool,
  marker_origin~ : Origin,
) -> Task {
  { checked, marker_origin, }
}

///|
pub fn Task::checked(self : Task) -> Bool {
  self.checked
}

///|
pub fn Task::marker_origin(self : Task) -> Origin {
  self.marker_origin
}

///|
/// Experimental source form retained for a hard line break.
#derive(Eq, Debug)
pub(all) enum HardBreakSurface {
  TrailingSpaces(Int32)
  Backslash
}

///|
/// Experimental exhaustive read view of one MarkdownIR node.
///
/// Child nodes, whole-node origins, content origins, and diagnostics remain
/// available through their common `MarkdownIR` accessors instead of being
/// repeated in every variant.
#derive(Eq, Debug)
pub(all) enum View {
  Document
  Heading(depth~ : Int32)
  Paragraph
  BlockQuote
  UnorderedList(spread~ : Bool, marker~ : @token.UnorderedListMarker?)
  OrderedList(spread~ : Bool, marker~ : @token.OrderedListMarker?)
  ListItem(
    spread~ : Bool,
    marker~ : @token.UnorderedListMarker?,
    task~ : Task?,
  )
  OrderedListItem(
    spread~ : Bool,
    marker~ : @token.OrderedListMarker?,
    task~ : Task?,
  )
  CodeBlock(info~ : String, value~ : String)
  HtmlBlock(value~ : String)
  ThematicBreak
  Text(value~ : String)
  Bold
  Italic
  InlineCode(value~ : String)
  Link(
    destination~ : String,
    title~ : String?,
    surface~ : LinkSurface,
  )
  Image(
    destination~ : String,
    title~ : String?,
    surface~ : LinkSurface,
  )
  Autolink(
    kind~ : AutolinkKind,
    display~ : String,
    destination~ : String,
    label_origin~ : Origin?,
    destination_origin~ : Origin?,
  )
  InlineHtml(value~ : String)
  SoftBreak
  HardBreak(surface~ : HardBreakSurface)
  Unsupported(message~ : String)
  Raw(value~ : String)
  Recovered(value~ : String)
}

///|
fn Origin::contains(
  self : Origin,
  other : Origin,
) -> Bool {
  self.start <= other.start && other.end <= self.end
}

///|
const RECOVERED_PARSE_ERROR = "parse error"

///|
#derive(Eq, Debug)
priv struct InternalLinkSurface {
  form : LinkReferenceForm
  label_origin : Origin?
  reference_label_origin : Origin?
  destination_origin : Origin?
  title_origin : Origin?
  target_origin : Origin?
}

///|
fn hard_break_surface_text(surface : HardBreakSurface) -> String {
  match surface {
    HardBreakSurface::TrailingSpaces(count) => " ".repeat(count) + "\n"
    HardBreakSurface::Backslash => "\\\n"
  }
}

///|
#derive(Eq, Debug)
priv enum MarkdownIRNode {
  Document(ReadOnlyArray[Node])
  Heading(Int32, ReadOnlyArray[Node], Origin?)
  Paragraph(ReadOnlyArray[Node], Origin?)
  BlockQuote(ReadOnlyArray[Node])
  UnorderedList(ReadOnlyArray[Node], Bool, @token.UnorderedListMarker?)
  OrderedList(ReadOnlyArray[Node], Bool, @token.OrderedListMarker?)
  ListItem(
    ReadOnlyArray[Node],
    Bool,
    Origin?,
    @token.UnorderedListMarker?,
    Task?,
  )
  OrderedListItem(
    ReadOnlyArray[Node],
    Bool,
    Origin?,
    @token.OrderedListMarker?,
    Task?,
  )
  CodeBlock(String, String, Origin?)
  HtmlBlock(String, Origin?)
  ThematicBreak
  Text(String)
  ReferenceLinkOpener
  Bold(ReadOnlyArray[Node], Origin?)
  Italic(ReadOnlyArray[Node], Origin?)
  InlineCode(String, Origin?)
  Link(ReadOnlyArray[Node], String, String?, InternalLinkSurface)
  Image(ReadOnlyArray[Node], String, String?, InternalLinkSurface)
  Autolink(AutolinkKind, String, String, Origin?, Origin?)
  InlineHtml(String, Origin?)
  SoftBreak(Origin?)
  HardBreak(HardBreakSurface, Origin?)
  Unsupported(String)
  Raw(String, ReadOnlyArray[@diagnostic.Diagnostic])
  Recovered(String, ReadOnlyArray[@diagnostic.Diagnostic])
}

///|
/// Experimental Markdown semantic IR for the M1 heading/paragraph slice.
///
/// Public construction is intentionally withheld while the IR contract is
/// experimental. Build values through `experimental_markdown_ir_from_syntax`,
/// then consume them through the experimental adapters in this package.
#derive(Eq, Debug)
pub struct Node {
  priv node : MarkdownIRNode
  priv origin : Origin
}

///|
fn Node::document(
  children : Array[Node],
  origin : Origin,
) -> Node {
  { node: Document(ReadOnlyArray::from_array(children)), origin, }
}

///|
fn Node::heading(
  depth : Int32,
  children : Array[Node],
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  guard depth >= 1 && depth <= 6 else {
    abort("MarkdownIR heading depth must be in 1..6")
  }
  {
    node: Heading(depth, ReadOnlyArray::from_array(children), content_origin),
    origin,
  }
}

///|
fn Node::paragraph(
  children : Array[Node],
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  {
    node: Paragraph(ReadOnlyArray::from_array(children), content_origin),
    origin,
  }
}

///|
fn Node::block_quote(
  children : Array[Node],
  origin : Origin,
) -> Node {
  { node: BlockQuote(ReadOnlyArray::from_array(children)), origin, }
}

///|
fn Node::unordered_list(
  children : Array[Node],
  origin : Origin,
  spread~ : Bool,
  marker~ : @token.UnorderedListMarker?,
) -> Node {
  {
    node: UnorderedList(ReadOnlyArray::from_array(children), spread, marker),
    origin,
  }
}

///|
fn Node::ordered_list(
  children : Array[Node],
  origin : Origin,
  spread~ : Bool,
  marker~ : @token.OrderedListMarker?,
) -> Node {
  {
    node: OrderedList(ReadOnlyArray::from_array(children), spread, marker),
    origin,
  }
}

///|
fn Node::list_item(
  children : Array[Node],
  origin : Origin,
  spread~ : Bool,
  content_origin : Origin?,
  marker~ : @token.UnorderedListMarker?,
  task? : Task,
) -> Node {
  {
    node: ListItem(
      ReadOnlyArray::from_array(children),
      spread,
      content_origin,
      marker,
      task,
    ),
    origin,
  }
}

///|
fn Node::ordered_list_item(
  children : Array[Node],
  origin : Origin,
  spread~ : Bool,
  content_origin : Origin?,
  marker~ : @token.OrderedListMarker?,
  task? : Task,
) -> Node {
  {
    node: OrderedListItem(
      ReadOnlyArray::from_array(children),
      spread,
      content_origin,
      marker,
      task,
    ),
    origin,
  }
}

///|
fn Node::code_block(
  info : String,
  value : String,
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: CodeBlock(info, value, content_origin), origin, }
}

///|
fn Node::thematic_break(origin : Origin) -> Node {
  { node: ThematicBreak, origin, }
}

///|
fn Node::html_block(
  value : String,
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: HtmlBlock(value, content_origin), origin, }
}

///|
fn Node::text(value : String, origin : Origin) -> Node {
  { node: Text(value), origin, }
}

///|
fn Node::reference_link_opener(origin : Origin) -> Node {
  { node: ReferenceLinkOpener, origin, }
}

///|
fn Node::bold(
  children : Array[Node],
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: Bold(ReadOnlyArray::from_array(children), content_origin), origin, }
}

///|
fn Node::italic(
  children : Array[Node],
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: Italic(ReadOnlyArray::from_array(children), content_origin), origin, }
}

///|
fn Node::inline_code(
  value : String,
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: InlineCode(value, content_origin), origin, }
}

///|
#warnings("-unused_value")
fn Node::link(
  children : Array[Node],
  destination : String,
  origin : Origin,
  label_origin : Origin?,
  destination_origin : Origin?,
) -> Node {
  Node::link_with_metadata(
    children,
    destination,
    None,
    LinkReferenceForm::InlineLinkForm,
    origin,
    label_origin,
    None,
    destination_origin,
    None,
  )
}

///|
fn Node::link_with_metadata(
  children : Array[Node],
  destination : String,
  title : String?,
  form : LinkReferenceForm,
  origin : Origin,
  label_origin : Origin?,
  reference_label_origin : Origin?,
  destination_origin : Origin?,
  title_origin : Origin?,
) -> Node {
  Node::link_with_target_metadata(
    children,
    destination,
    title,
    form,
    origin,
    label_origin,
    reference_label_origin,
    destination_origin,
    title_origin,
    None,
  )
}

///|
fn Node::link_with_target_metadata(
  children : Array[Node],
  destination : String,
  title : String?,
  form : LinkReferenceForm,
  origin : Origin,
  label_origin : Origin?,
  reference_label_origin : Origin?,
  destination_origin : Origin?,
  title_origin : Origin?,
  target_origin : Origin?,
) -> Node {
  {
    node: Link(ReadOnlyArray::from_array(children), destination, title, {
      form,
      label_origin,
      reference_label_origin,
      destination_origin,
      title_origin,
      target_origin,
    }),
    origin,
  }
}

///|
fn Node::image_from_link(
  link : Node,
  origin : Origin,
) -> Node {
  match link.node {
    Link(children, destination, title, surface) =>
      { node: Image(children, destination, title, surface), origin, }
    _ => abort("MarkdownIR::image_from_link requires a Link node")
  }
}

///|
fn Node::autolink(
  kind : AutolinkKind,
  display : String,
  destination : String,
  origin : Origin,
  display_origin : Origin?,
  destination_origin : Origin?,
) -> Node {
  {
    node: Autolink(
      kind, display, destination, display_origin, destination_origin,
    ),
    origin,
  }
}

///|
fn Node::inline_html(
  value : String,
  origin : Origin,
  content_origin : Origin?,
) -> Node {
  { node: InlineHtml(value, content_origin), origin, }
}

///|
fn Node::soft_break(origin : Origin) -> Node {
  { node: SoftBreak(Some(origin)), origin, }
}

///|
fn Node::hard_break(
  surface : HardBreakSurface,
  origin : Origin,
) -> Node {
  match surface {
    HardBreakSurface::TrailingSpaces(count) if count < 2 =>
      abort("trailing-space hard break requires at least two spaces")
    _ => ()
  }
  { node: HardBreak(surface, Some(origin)), origin, }
}

///|
fn Node::unsupported(
  message : String,
  origin : Origin,
) -> Node {
  { node: Unsupported(message), origin, }
}

///|
fn Node::raw(
  source_id : @diagnostic.SourceId,
  value : String,
  origin : Origin,
  diagnostics : Array[@diagnostic.Diagnostic],
) -> Node {
  {
    node: Raw(
      value,
      recovery_diagnostics(
        source_id, "raw recovered Markdown", origin, diagnostics,
      ),
    ),
    origin,
  }
}

///|
fn Node::recovered(
  source_id : @diagnostic.SourceId,
  value : String,
  origin : Origin,
  diagnostics : Array[@diagnostic.Diagnostic],
) -> Node {
  {
    node: Recovered(
      value,
      recovery_diagnostics(
        source_id, "recovered malformed Markdown", origin, diagnostics,
      ),
    ),
    origin,
  }
}

///|
pub fn Node::origin(self : Node) -> Origin {
  self.origin
}

///|
fn InternalLinkSurface::public_view(self : InternalLinkSurface) -> LinkSurface {
  {
    form: self.form,
    label_origin: self.label_origin,
    reference_label_origin: self.reference_label_origin,
    destination_origin: self.destination_origin,
    title_origin: self.title_origin,
  }
}

///|
/// Return an exhaustive typed read view of this semantic node.
///
/// The view contains only meaning-bearing scalar and surface metadata. Use
/// `children`, `origin`, `content_origin`, and `diagnostics` for common tree
/// and source-attachment facts.
pub fn Node::view(self : Node) -> View {
  match self.node {
    Document(_) => View::Document
    Heading(depth, _, _) => View::Heading(depth~)
    Paragraph(_, _) => View::Paragraph
    BlockQuote(_) => View::BlockQuote
    UnorderedList(_, spread, marker) =>
      View::UnorderedList(spread~, marker~)
    OrderedList(_, spread, marker) =>
      View::OrderedList(spread~, marker~)
    ListItem(_, spread, _, marker, task) =>
      View::ListItem(spread~, marker~, task~)
    OrderedListItem(_, spread, _, marker, task) =>
      View::OrderedListItem(spread~, marker~, task~)
    CodeBlock(info, value, _) => View::CodeBlock(info~, value~)
    HtmlBlock(value, _) => View::HtmlBlock(value~)
    ThematicBreak => View::ThematicBreak
    Text(value) => View::Text(value~)
    ReferenceLinkOpener => View::Text(value="[")
    Bold(_, _) => View::Bold
    Italic(_, _) => View::Italic
    InlineCode(value, _) => View::InlineCode(value~)
    Link(_, destination, title, surface) =>
      View::Link(destination~, title~, surface=surface.public_view())
    Image(_, destination, title, surface) =>
      View::Image(destination~, title~, surface=surface.public_view())
    Autolink(kind, display, destination, label_origin, destination_origin) =>
      View::Autolink(
        kind~,
        display~,
        destination~,
        label_origin~,
        destination_origin~,
      )
    InlineHtml(value, _) => View::InlineHtml(value~)
    SoftBreak(_) => View::SoftBreak
    HardBreak(surface, _) =>
      View::HardBreak(surface~)
    Unsupported(message) => View::Unsupported(message~)
    Raw(value, _) => View::Raw(value~)
    Recovered(value, _) => View::Recovered(value~)
  }
}

///|
pub fn Node::kind_tag(self : Node) -> String {
  match self.node {
    Document(_) => "Document"
    Heading(_, _, _) => "Heading"
    Paragraph(_, _) => "Paragraph"
    BlockQuote(_) => "BlockQuote"
    UnorderedList(_, _, _) => "UnorderedList"
    OrderedList(_, _, _) => "OrderedList"
    ListItem(_, _, _, _, _) => "ListItem"
    OrderedListItem(_, _, _, _, _) => "OrderedListItem"
    CodeBlock(_, _, _) => "CodeBlock"
    HtmlBlock(_, _) => "HtmlBlock"
    ThematicBreak => "ThematicBreak"
    Text(_) | ReferenceLinkOpener => "Text"
    Bold(_, _) => "Bold"
    Italic(_, _) => "Italic"
    InlineCode(_, _) => "InlineCode"
    Link(_, _, _, _) => "Link"
    Image(_, _, _, _) => "Image"
    Autolink(_, _, _, _, _) => "Autolink"
    InlineHtml(_, _) => "InlineHtml"
    SoftBreak(_) => "SoftBreak"
    HardBreak(_, _) => "HardBreak"
    Unsupported(_) => "Unsupported"
    Raw(_, _) => "Raw"
    Recovered(_, _) => "Recovered"
  }
}

///|
pub fn Node::children(self : Node) -> ReadOnlyArray[Node] {
  match self.node {
    Document(children)
    | Heading(_, children, _)
    | Paragraph(children, _)
    | BlockQuote(children)
    | UnorderedList(children, _, _)
    | OrderedList(children, _, _)
    | ListItem(children, _, _, _, _)
    | OrderedListItem(children, _, _, _, _)
    | Bold(children, _)
    | Italic(children, _)
    | Link(children, _, _, _)
    | Image(children, _, _, _) => children
    CodeBlock(_, _, _)
    | HtmlBlock(_, _)
    | ThematicBreak
    | Text(_)
    | ReferenceLinkOpener
    | InlineCode(_, _)
    | Autolink(_, _, _, _, _)
    | InlineHtml(_, _)
    | SoftBreak(_)
    | HardBreak(_, _)
    | Unsupported(_)
    | Raw(_, _)
    | Recovered(_, _) => []
  }
}

///|
pub fn Node::heading_depth(self : Node) -> Int32? {
  match self.node {
    Heading(depth, _, _) => Some(depth)
    _ => None
  }
}

///|
pub fn Node::text_value(self : Node) -> String? {
  match self.node {
    Text(value)
    | Autolink(_, value, _, _, _)
    | InlineHtml(value, _)
    | Raw(value, _) => Some(value)
    ReferenceLinkOpener => Some("[")
    _ => None
  }
}

///|
pub fn Node::content_origin(self : Node) -> Origin? {
  match self.node {
    Heading(_, _, origin)
    | Paragraph(_, origin)
    | ListItem(_, _, origin, _, _)
    | OrderedListItem(_, _, origin, _, _)
    | CodeBlock(_, _, origin)
    | HtmlBlock(_, origin)
    | Bold(_, origin)
    | Italic(_, origin)
    | InlineCode(_, origin)
    | InlineHtml(_, origin)
    | SoftBreak(origin)
    | HardBreak(_, origin) => origin
    _ => None
  }
}

///|
pub fn Node::spread(self : Node) -> Bool? {
  match self.node {
    UnorderedList(_, spread, _)
    | OrderedList(_, spread, _)
    | ListItem(_, spread, _, _, _)
    | OrderedListItem(_, spread, _, _, _) => Some(spread)
    _ => None
  }
}

///|
pub fn Node::list_marker(
  self : Node,
) -> @token.UnorderedListMarker? {
  match self.node {
    UnorderedList(_, _, marker) | ListItem(_, _, _, marker, _) => marker
    _ => None
  }
}

///|
pub fn Node::label_origin(self : Node) -> Origin? {
  match self.node {
    Link(_, _, _, surface) | Image(_, _, _, surface) => surface.label_origin
    Autolink(_, _, _, origin, _) => origin
    _ => None
  }
}

///|
pub fn Node::destination_origin(self : Node) -> Origin? {
  match self.node {
    Link(_, _, _, surface) | Image(_, _, _, surface) =>
      surface.destination_origin
    Autolink(_, _, _, _, origin) => origin
    _ => None
  }
}

///|
fn markdown_ir_plain_text(children : ReadOnlyArray[Node]) -> String {
  let builder = StringBuilder::StringBuilder()
  fn append(node : Node) -> Unit {
    match node.node {
      Text(value)
      | InlineCode(value, _)
      | InlineHtml(value, _)
      | Raw(value, _) => builder.write_string(value)
      ReferenceLinkOpener => builder.write_char('[')
      Autolink(_, display, _, _, _) => builder.write_string(display)
      SoftBreak(_) | HardBreak(_, _) => builder.write_char('\n')
      Bold(children, _)
      | Italic(children, _)
      | Link(children, _, _, _)
      | Image(children, _, _, _) =>
        for child in children {
          append(child)
        }
      Recovered(value, _) => builder.write_string(value)
      Unsupported(message) => builder.write_string(message)
      Document(children)
      | Heading(_, children, _)
      | Paragraph(children, _)
      | BlockQuote(children)
      | UnorderedList(children, _, _)
      | OrderedList(children, _, _)
      | ListItem(children, _, _, _, _)
      | OrderedListItem(children, _, _, _, _) =>
        for child in children {
          append(child)
        }
      CodeBlock(_, value, _) | HtmlBlock(value, _) =>
        builder.write_string(value)
      ThematicBreak => ()
    }
  }
  for child in children {
    append(child)
  }
  builder.to_string()
}

///|
pub fn Node::is_raw(self : Node) -> Bool {
  match self.node {
    Raw(_, _) => true
    _ => false
  }
}

///|
pub fn Node::is_recovered(self : Node) -> Bool {
  match self.node {
    Recovered(_, _) => true
    _ => false
  }
}

///|
pub fn Node::is_unsupported(self : Node) -> Bool {
  match self.node {
    Unsupported(_) => true
    _ => false
  }
}

///|
pub fn Node::diagnostics(
  self : Node,
) -> ReadOnlyArray[@diagnostic.Diagnostic] {
  match self.node {
    Raw(_, diagnostics) | Recovered(_, diagnostics) => diagnostics
    _ => []
  }
}

///|
fn recovery_diagnostic(
  source_id : @diagnostic.SourceId,
  message : String,
  origin : Origin,
) -> @diagnostic.Diagnostic {
  let range = try! @diagnostic.TextRange::from_offsets(
    origin.start(),
    origin.end(),
  )
  @diagnostic.Diagnostic::Diagnostic(
    origin=@diagnostic.DiagnosticOrigin("parser"),
    severity=@diagnostic.DiagnosticSeverity::Error,
    code=Some(@diagnostic.DiagnosticCode("markdown-ir.recovery")),
    message~,
    labels=[
      @diagnostic.DiagnosticLabel::DiagnosticLabel(
        @diagnostic.LabelStyle::Primary,
        @diagnostic.SourceSpan::SourceSpan(source_id, range),
        None,
      ),
    ],
  )
}

///|
fn recovery_diagnostics(
  source_id : @diagnostic.SourceId,
  message : String,
  origin : Origin,
  diagnostics : Array[@diagnostic.Diagnostic],
) -> ReadOnlyArray[@diagnostic.Diagnostic] {
  if diagnostics.length() > 0 {
    ReadOnlyArray::from_array(diagnostics)
  } else {
    [recovery_diagnostic(source_id, message, origin)]
  }
}

///|
fn origin_from_node(node : @seam.SyntaxNode) -> Origin {
  Origin(start=node.start(), end=node.end())
}

///|
fn origin_from_token(token : @seam.SyntaxToken) -> Origin {
  Origin(start=token.start(), end=token.end())
}

///|
fn span_origin_of_children(children : Array[Node]) -> Origin? {
  match children {
    [] => None
    [first, ..] => {
      // Safe: the match arm guarantees children is non-empty.
      let last = children.last().unwrap()
      Some(
        Origin(start=first.origin().start(), end=last.origin().end()),
      )
    }
  }
}

///|
fn delimiter_text(kind : @syntax.SyntaxKind) -> String? {
  match kind {
    @syntax.StarToken => Some("*")
    @syntax.StarStarToken => Some("**")
    @syntax.BacktickToken => Some("`")
    @syntax.LeftBracketToken => Some("[")
    @syntax.RightBracketToken => Some("]")
    @syntax.LeftParenToken => Some("(")
    @syntax.RightParenToken => Some(")")
    _ => None
  }
}

///|
fn zero_width_origin_at(offset : Int32) -> Origin {
  Origin(start=offset, end=offset)
}

///|
fn source_slice_between(source : String, start : Int32, end : Int32) -> String {
  guard start >= 0 && start <= end && end <= source.length() else {
    abort("invalid MarkdownIR origin bounds")
  }
  source[start:end].to_owned()
}

///|
fn source_slice(source : String, origin : Origin) -> String {
  source_slice_between(source, origin.start(), origin.end())
}

///|
pub extend Node with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Node with Eq::{equal, not_equal}

///|
pub extend AutolinkKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend AutolinkKind with Eq::{equal, not_equal}

///|
pub extend HardBreakSurface with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub extend HardBreakSurface with Eq::{equal, not_equal}

///|
pub extend LinkReferenceForm with @moonbitlang/core/debug.Debug::{
  to_repr,
}

///|
pub extend LinkReferenceForm with Eq::{equal, not_equal}

///|
pub extend LinkSurface with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend LinkSurface with Eq::{equal, not_equal}

///|
pub extend Origin with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Origin with Eq::{equal, not_equal}

///|
pub extend Task with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Task with Eq::{equal, not_equal}

///|
pub extend View with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend View with Eq::{equal, not_equal}
