///|
/// Cut characters from the edges of a text node, keeping its origin aligned
/// with the remaining source. Other nodes have no text edge and are unchanged.
fn Node::cut_text(self : Node, start~ : Int32 = 0, end~ : Int32 = 0) -> Node {
  guard self.node is Text(value) && start + end > 0 else { return self }
  Node::text(
    value[start:value.length() - end].to_owned(),
    Origin(start=self.origin.start + start, end=self.origin.end - end),
  )
}

///|
fn Node::trim_text_start(
  self : Node,
  chars : StringView,
  limit? : Int32,
) -> Node {
  guard self.node is Text(value) else { return self }
  let count = value.length() - value.trim_start(chars~).length()
  self.cut_text(start=limit.map_or(count, limit => count.min(limit)))
}

///|
fn Node::trim_text_end(self : Node, chars : StringView) -> Node {
  guard self.node is Text(value) else { return self }
  self.cut_text(end=value.length() - value.trim_end(chars~).length())
}

///|
fn update_first(children : Array[Node], f : (Node) -> Node) -> Array[Node] {
  children.mapi((index, child) => if index == 0 { f(child) } else { child })
}

///|
fn update_last(children : Array[Node], f : (Node) -> Node) -> Array[Node] {
  let last = children.length() - 1
  children.mapi((index, child) => if index == last { f(child) } else { child })
}

///|
fn trim_inline_text_end_before_newline(children : Array[Node]) -> Int32 {
  guard children.last() is Some({ node: Text(value), .. } as last) else {
    return 0
  }
  children[children.length() - 1] = last.trim_text_end(" \t")
  value.length() - value.trim_end(chars=" ").length()
}

///|
/// Take the unescaped backslash that turns the line ending at `offset` into a
/// hard break. Only inline text can end in one: a backslash that closes raw
/// HTML belongs to that HTML.
fn take_hard_break_backslash(
  children : Array[Node],
  source : String,
  offset : Int32,
) -> Bool {
  guard children.last() is Some({ node: Text(value), .. } as last) &&
    value.has_suffix("\\") &&
    @line_metrics.preceded_by_odd_backslashes(source, offset) else {
    return false
  }
  ignore(children.pop())
  if value.length() > 1 {
    children.push(last.cut_text(end=1))
  }
  true
}

///|
fn flush_pending_inline_newline(
  children : Array[Node],
  origin : Origin,
  source : String,
) -> Unit {
  let hard_break_spaces = trim_inline_text_end_before_newline(children)
  if hard_break_spaces >= 2 {
    children.push(
      Node::hard_break(
        TrailingSpaces(hard_break_spaces),
        Origin(start=origin.start - hard_break_spaces, end=origin.end),
      ),
    )
  } else if take_hard_break_backslash(children, source, origin.start) {
    children.push(
      Node::hard_break(
        Backslash,
        Origin(start=origin.start - 1, end=origin.end),
      ),
    )
  } else {
    children.push(Node::soft_break(origin))
  }
}

///|
/// Append a delimiter the lexer split from its escaping backslash: it replaces
/// that backslash, which ends the preceding text.
fn append_escaped_inline_delimiter_ir(
  children : Array[Node],
  text : String,
  origin : Origin,
) -> Unit {
  if children.last() is Some({ node: Text(value), origin: previous, }) &&
    value.length() > 0 {
    children[children.length() - 1] = Node::text(
      value[:value.length() - 1].to_owned() + text,
      Origin(start=previous.start, end=origin.end),
    )
  } else {
    children.push(Node::text(text, origin))
  }
}

///|
fn append_inline_text_ir(
  children : Array[Node],
  text : String,
  origin : Origin,
) -> Unit {
  if children.last() is Some({ node: Text(value), origin: previous, }) &&
    previous.end == origin.start {
    children[children.length() - 1] = Node::text(
      value + text,
      Origin(start=previous.start, end=origin.end),
    )
  } else {
    children.push(Node::text(text, origin))
  }
}

///|
/// Remove the part of `text` that lies left of the container's content column.
fn strip_container_columns(
  source : String,
  token : @seam.SyntaxToken,
  content_column : Int32,
  text : String,
) -> String {
  let token_column = @line_metrics.visual_column_at_offset(
    source,
    token.start(),
  )
  @line_metrics.strip_visual_columns(
    text,
    token_column,
    (content_column - token_column).max(0),
  )
}

///|
fn typed_inline_html_semantic_text(
  node : @seam.SyntaxNode,
  source : String,
) -> (String, Bool) {
  let content_column = nearest_container_content_column(node, source)
  if content_column == 0 {
    return (node.text(), false)
  }
  let buf = StringBuilder()
  let mut crosses_structural_prefix = false
  for element in node.elements() {
    match element {
      Token(token) => {
        let text = token.text().to_owned()
        match @syntax.SyntaxKind::from_raw(token.kind()) {
          BlockQuoteMarkerToken => crosses_structural_prefix = true
          IndentationToken => {
            let stripped = strip_container_columns(
              source, token, content_column, text,
            )
            if stripped != text {
              crosses_structural_prefix = true
            }
            buf.write_string(stripped)
          }
          _ => buf.write_string(text)
        }
      }
      Node(child) => buf.write_string(child.text())
    }
  }
  (buf.to_string(), crosses_structural_prefix)
}

///|
fn lower_typed_inline_angle_node(
  node : @seam.SyntaxNode,
  source : String,
) -> Node {
  let kind = @syntax.SyntaxKind::from_raw(node.kind())
  let origin = origin_from_node(node)
  if kind is InlineHtmlNode {
    let (text, crosses_structural_prefix) = typed_inline_html_semantic_text(
      node, source,
    )
    let content_origin = if crosses_structural_prefix {
      None
    } else {
      Some(origin)
    }
    return Node::inline_html(text, origin, content_origin)
  }
  let text = node.text()
  guard text.length() >= 2 else { return Node::text(text, origin) }
  let value = text[1:text.length() - 1].to_owned()
  let value_origin = Some(Origin(start=origin.start + 1, end=origin.end - 1))
  match kind {
    UriAutolinkNode =>
      Node::autolink(
        Uri,
        value,
        @inline_angle.normalize_autolink_uri_destination(value),
        origin,
        value_origin,
        value_origin,
      )
    EmailAutolinkNode =>
      Node::autolink(
        Email,
        value,
        "mailto:" + value,
        origin,
        value_origin,
        None,
      )
    _ => Node::text(text, origin)
  }
}

///|
/// Immutable inputs shared by one MarkdownIR lowering pass.
///
/// `source` is reconstructed once at the public boundary so nested inline
/// recovery normalization never walks and joins the entire syntax root again.
priv struct LoweringContext {
  source_id : @diagnostic.SourceId
  source : String
  reference_definition_lookup : (String) -> LinkReferenceDefinition?
  diagnostics_in_origin : (Origin) -> Array[@diagnostic.Diagnostic]
  extensions : Extensions
}

///|
fn LoweringContext::recovered(
  self : LoweringContext,
  node : @seam.SyntaxNode,
) -> Node {
  let origin = origin_from_node(node)
  Node::recovered(
    self.source_id,
    source_slice(self.source, origin),
    origin,
    (self.diagnostics_in_origin)(origin),
  )
}

///|
fn LoweringContext::raw(
  self : LoweringContext,
  token : @seam.SyntaxToken,
) -> Node {
  let origin = origin_from_token(token)
  Node::raw(
    self.source_id,
    token.text().to_owned(),
    origin,
    (self.diagnostics_in_origin)(origin),
  )
}

///|
fn is_flow_block_kind(kind : @syntax.SyntaxKind) -> Bool {
  kind
  is (HeadingNode
  | ParagraphNode
  | UnorderedListNode
  | OrderedListNode
  | HtmlBlockNode
  | ThematicBreakNode
  | FencedCodeBlockNode
  | IndentedCodeBlockNode
  | BlockQuoteNode)
}

///|
fn normalize_inline_code_value(value : String) -> String {
  let normalized = value
    .replace_all(old="\r\n", new=" ")
    .replace_all(old="\r", new=" ")
    .replace_all(old="\n", new=" ")
  if normalized is [' ', .. interior, ' '] &&
    !interior.iter().all(ch => ch == ' ') {
    interior.to_owned()
  } else {
    normalized
  }
}

///|
fn lower_code_span(
  node : @seam.SyntaxNode,
  source : String,
) -> (String, Origin?) {
  let mut crosses_structural_prefix = false
  let buf = StringBuilder()
  let content_tokens : Array[Origin] = []
  for token in node.direct_tokens() {
    let text = token.text().to_owned()
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      BlockQuoteMarkerToken | ListMarkerToken | OrderedListMarkerToken =>
        crosses_structural_prefix = true
      IndentationToken => {
        let stripped = strip_container_columns(
          source,
          token,
          nearest_container_content_column(node, source),
          text,
        )
        if stripped != text {
          crosses_structural_prefix = true
        }
        buf.write_string(stripped)
      }
      BacktickToken if token.start() == node.start() ||
        token.end() == node.end() => ()
      _ => {
        buf.write_string(text)
        content_tokens.push(origin_from_token(token))
      }
    }
  }
  let content_origin = if crosses_structural_prefix {
    None
  } else {
    span_token_origins(content_tokens)
  }
  (normalize_inline_code_value(buf.to_string()), content_origin)
}

///|
fn span_token_origins(origins : Array[Origin]) -> Origin? {
  match origins {
    [] => None
    [only] => Some(only)
    [first, .., last] => Some(Origin(start=first.start, end=last.end))
  }
}

///|
fn contiguous_label_origin(
  children : Array[Node],
  start : Int32,
  end : Int32,
) -> Origin? {
  let mut cursor = start
  for child in children {
    let origin = child.origin()
    guard origin.start == cursor else { return None }
    cursor = origin.end
  }
  if cursor == end {
    Some(Origin(start~, end~))
  } else {
    None
  }
}

///|
/// Lower a link that the parser confirmed. It has a label, then nothing, a
/// `(target)` or a `[reference]`.
fn lower_link_node(node : @seam.SyntaxNode, context : LoweringContext) -> Node {
  let elements = node.elements().collect()
  // Any other bracket in the label is text, so these two are the link's own.
  guard elements.search_by(element => {
      element is Token(token) &&
      token.kind() == @syntax.RightBracketToken.to_raw()
    })
    is Some(closer) &&
    elements[0] is Token(label_open) &&
    elements[closer] is Token(label_close) else {
    return context.recovered(node)
  }
  let children = resolve_inline_images(
    collect_inline_children(
      node,
      context,
      elements=elements[1:closer + 1].iter(),
      skip_kind=RightBracketToken,
    ),
    context.source,
  )
  let label = Origin(start=label_open.end(), end=label_close.start())
  let label_origin = contiguous_label_origin(children, label.start, label.end)
  let raw = (start : Int32, end : Int32) => UnquotedText(node, start~, end~)
  let suffix = elements.get(closer + 1)
  if suffix is Some(Token(open)) &&
    open.kind() == @syntax.LeftParenToken.to_raw() {
    let target = raw(open.start(), node.end())
    guard @link_syntax.scan_inline_link_target(target.text, 0) is Some(spans) else {
      return context.recovered(node)
    }
    let decode = (start : Int32, end : Int32) => {
      decode_markdown_inline_text(target.text[start:end].to_owned())
    }
    let origin = (start : Int32, end : Int32) => {
      Origin(start=target.source_offset(start), end=target.source_offset(end))
    }
    let title = match (spans.title_start, spans.title_end) {
      (Some(start), Some(end)) => Some((decode(start, end), origin(start, end)))
      _ => None
    }
    return Node::link_with_metadata(
      children,
      decode(spans.destination_start, spans.destination_end),
      title.map(title => title.0),
      Inline,
      origin_from_node(node),
      label_origin,
      None,
      Some(origin(spans.destination_start, spans.destination_end)),
      title.map(title => title.1),
    )
  }
  let reference = match suffix {
    Some(Token(open)) => Some(Origin(start=open.end(), end=node.end() - 1))
    _ => None
  }
  let (lookup, form) : (Origin, LinkReferenceForm) = match reference {
    None => (label, ShortcutReference)
    Some(reference) if reference.start == reference.end =>
      (label, CollapsedReference)
    Some(reference) => (reference, FullReference)
  }
  // The parser found this definition before it made the node.
  guard @link_syntax.reference_label(raw(lookup.start, lookup.end).text).bind(
      context.reference_definition_lookup,
    )
    is Some(definition) else {
    return context.recovered(node)
  }
  Node::link_with_metadata(
    children,
    definition.destination_value,
    definition.title_value,
    form,
    origin_from_node(node),
    label_origin,
    reference,
    Some(definition.destination_value_origin),
    definition.title_value_origin,
  )
}

///|
fn emphasis_content_origin_from_boundaries(
  node : @seam.SyntaxNode,
  boundary_width : Int32,
) -> Origin? {
  let boundaries : Array[Origin] = [
    for token in node.direct_tokens() if token.kind() ==
    @syntax.EmphasisDelimiterToken.to_raw() => origin_from_token(token)
  ]
  guard boundary_width > 0 && boundaries.length() == boundary_width * 2 else {
    return None
  }
  Some(
    Origin(
      start=boundaries[boundary_width - 1].end,
      end=boundaries[boundary_width].start,
    ),
  )
}

///|
fn lower_inline_node(
  node : @seam.SyntaxNode,
  context : LoweringContext,
) -> Node {
  let origin = origin_from_node(node)
  let emphasis_children = () => {
    resolve_inline_images(
      collect_inline_children(node, context, skip_kind=EmphasisDelimiterToken),
      context.source,
    )
  }
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    BoldNode =>
      Node::bold(
        emphasis_children(),
        origin,
        emphasis_content_origin_from_boundaries(node, 2),
      )
    ItalicNode =>
      Node::italic(
        emphasis_children(),
        origin,
        emphasis_content_origin_from_boundaries(node, 1),
      )
    InlineCodeNode => {
      let (value, content_origin) = lower_code_span(node, context.source)
      Node::inline_code(value, origin, content_origin)
    }
    UriAutolinkNode | EmailAutolinkNode | InlineHtmlNode =>
      lower_typed_inline_angle_node(node, context.source)
    LinkNode => lower_link_node(node, context)
    ErrorNode => context.recovered(node)
    kind =>
      Node::unsupported("unsupported inline node: " + kind.to_string(), origin)
  }
}

///|
fn is_setext_heading(node : @seam.SyntaxNode) -> Bool {
  node.token(@syntax.SetextHeadingUnderlineToken.to_raw()) is Some(_)
}

///|
fn heading_depth_from_marker(node : @seam.CstNode) -> Int32? {
  guard node.token(@syntax.AtxHeadingMarkerToken.to_raw()) is Some(marker) else {
    return node
      .token(@syntax.SetextHeadingUnderlineToken.to_raw())
      .bind(underline => {
        @line_metrics.parse_setext_underline_depth(underline.text())
      })
  }
  let text = marker.text().to_owned()
  let marker_start = @line_metrics.skip_leading_spaces(text, 0)
  // @line_metrics.count_hashes caps at 6, so depth <= 6 is guaranteed.
  let depth = @line_metrics.count_hashes(text, marker_start)
  if depth >= 1 {
    Some(depth)
  } else {
    None
  }
}

///|
// Complete a source-normalized paragraph in one place.
fn complete_paragraph(
  node : @seam.SyntaxNode,
  children : Array[Node],
  context : LoweringContext,
) -> Node {
  let content_origin = span_origin_of_children(children)
  Node::paragraph(
    resolve_inline_images(children, context.source),
    origin_from_node(node),
    content_origin,
  )
}

///|
/// Split a GFM task marker off the inline content of a list item: `[ ]` or
/// `[x]`, then a blank, then something else. The parser reads `[x]` as a link if
/// the document defines `x`, and the marker still wins.
fn split_task_marker(
  children : Array[Node],
  source : String,
) -> (Task, Array[Node])? {
  let children = trim_container_inline_start(children)
  guard children.search_by(child => child.node != Text("")) is Some(start) else {
    return None
  }
  let children = children[start:].to_owned()
  let first = children[0]
  let start = first.origin.start
  // Read the source, where an escaped bracket looks different.
  guard source[start:] is ['[', ' ' | '\t' | 'x' | 'X' as mark, ']', ..] else {
    return None
  }
  let marker_origin = Origin(start~, end=start + 3)
  let body = match first.node {
    Text(_) => update_first(children, first => first.cut_text(start=3))
    Link(_, _, _, _) if first.origin == marker_origin => children[1:].to_owned()
    _ => return None
  }
  guard body.iter().find_first(child => child.node != Text("")) is Some(next) &&
    (
      next.node is (SoftBreak | HardBreak(TrailingSpaces(_))) ||
      (next.node is Text(value) && value is [' ' | '\t', ..])
    ) else {
    return None
  }
  let is_content = (child : Node) => {
    match child.node {
      SoftBreak | HardBreak(TrailingSpaces(_)) => false
      Text(value) => @line_metrics.has_non_blank_inline_content(value)
      _ => true
    }
  }
  guard body.search_by(is_content) is Some(content) else { return None }
  let task = Task(checked=mark is ('x' | 'X'), marker_origin~)
  Some((task, body[content:].to_owned()))
}

///|
fn lower_paragraph_with_task(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  trim_start~ : Bool = false,
  extract_task~ : Bool = false,
) -> (Node, Task?) {
  let normalized = normalize_paragraph_boundary_spaces(
    collect_inline_children(node, context),
  )
  let (children, task) = if extract_task &&
    split_task_marker(normalized, context.source) is Some((task, body)) {
    (body, Some(task))
  } else {
    (normalized, None)
  }
  let trimmed = if trim_start || task is Some(_) {
    trim_container_inline_start(children)
  } else {
    children
  }
  (complete_paragraph(node, trimmed, context), task)
}

///|
fn lower_paragraph(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  trim_start~ : Bool = false,
) -> Node {
  lower_paragraph_with_task(node, context, trim_start~).0
}

///|
/// Lower a block child of a flow container, skipping structural-only nodes.
fn lower_flow_child(
  child : @seam.SyntaxNode,
  context : LoweringContext,
  trim_paragraph_start~ : Bool = false,
) -> Node? {
  match @syntax.SyntaxKind::from_raw(child.kind()) {
    ParagraphNode =>
      Some(lower_paragraph(child, context, trim_start=trim_paragraph_start))
    kind if is_flow_block_kind(kind) || kind is ErrorNode =>
      Some(lower_node(child, context))
    _ => None
  }
}

///|
fn list_marker_from_node(
  node : @seam.SyntaxNode,
) -> @token.UnorderedListMarker? {
  node
  .token(@syntax.ListMarkerToken.to_raw())
  .bind(marker => {
    @token.UnorderedListMarker::from_text(marker.text().to_owned())
  })
}

///|
fn ordered_list_marker_from_node(
  node : @seam.SyntaxNode,
) -> @token.OrderedListMarker? {
  node
  .token(@syntax.OrderedListMarkerToken.to_raw())
  .bind(marker => @token.OrderedListMarker::from_text(marker.text().to_owned()))
}

///|
fn ordered_list_marker_from_ir(ir : Node) -> @token.OrderedListMarker? {
  match ir.node {
    OrderedListItem(_, _, _, marker, _) => marker
    _ => None
  }
}

///|
fn trim_container_inline_start(children : Array[Node]) -> Array[Node] {
  update_first(children, first => first.trim_text_start(" \t"))
}

///|
fn commonmark_info_string_language(info : StringView) -> String? {
  match info.to_owned().replace(old="\t", new=" ").split(" ").nth(0) {
    Some(word) if !word.is_empty() => Some(word.to_owned())
    _ => None
  }
}

///|
fn fenced_code_block_info(fence_token : @seam.SyntaxToken) -> String? {
  let text = fence_token.text()
  guard text is [fence_character, ..] else { return None }
  let info = text.trim_start(chars=fence_character.to_string())
  guard !info.is_empty() else { return None }
  commonmark_info_string_language(
    decode_markdown_info_string_entities(info.to_owned()).trim(chars=" \t"),
  )
}

///|
/// CommonMark permits up to three literal spaces of block indentation before
/// paragraph/setext heading content, and excludes trailing literal spaces.
/// Tabs and four-space indented-code semantics are parser concerns and
/// intentionally stay outside this MarkdownIR normalization.
fn normalize_paragraph_boundary_spaces(children : Array[Node]) -> Array[Node] {
  children
  |> update_first(first => first.trim_text_start(" ", limit=3))
  |> update_last(last => last.trim_text_end(" "))
}

///|
/// Width of the ATX closing sequence, with the blanks before it, that ends a
/// heading's last text. `raw` is the heading source up to the end of `value`.
fn atx_closing_sequence_width(value : String, raw : StringView) -> Int32 {
  let before_hashes = value.trim_end(chars="#")
  let content = before_hashes.trim_end(chars=" \t")
  guard before_hashes.length() < value.length() else { return 0 }
  // Escaped trailing hashes are content, not an ATX closing sequence. The raw
  // source still contains the backslash while `value` has already been unescaped.
  if raw is [.., '#'] &&
    raw.trim_end(chars="#") is [.., ' ' | '\t'] &&
    (before_hashes.is_empty() || content.length() < before_hashes.length()) {
    value.length() - content.length()
  } else {
    0
  }
}

///|
fn normalize_heading_whitespace(
  children : Array[Node],
  heading : @seam.SyntaxNode,
  setext~ : Bool,
) -> Array[Node] {
  if setext {
    // Leading indentation and trailing whitespace on content lines are not
    // part of a Setext heading's text content.
    return children
      |> normalize_paragraph_boundary_spaces
      |> update_first(first => first.trim_text_start(" \t"))
      |> update_last(last => last.trim_text_end(" \t"))
  }
  children
  |> trim_container_inline_start
  |> update_last(last => {
    let last = last.trim_text_end(" ")
    guard last.node is Text(value) else { return last }
    let raw = heading.text()[:last.origin().end - heading.start()]
    last.cut_text(end=atx_closing_sequence_width(value, raw))
  })
}

///|
/// Extract HTML content while removing list-owned physical indentation.
/// Relative HTML indentation and line endings remain content.
fn html_block_value(node : @seam.SyntaxNode, source : String) -> String {
  let list_owner = node
    .parent()
    .filter(parent => parent.kind() == @syntax.ListItemNode.to_raw())
  let container_indent = if list_owner is Some(_) {
    container_indent_in_quote(node, source)
  } else {
    0
  }
  let buf = StringBuilder()
  let mut in_html = false
  let elements = node.elements().to_array()
  for index, element in elements {
    guard element is Token(token) else { continue }
    let text = token.text().to_owned()
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      IndentationToken if list_owner is Some(_) => {
        if elements.get(index + 1) is Some(Token(next)) &&
          next.kind() == @syntax.BlockQuoteMarkerToken.to_raw() {
          continue
        }
        let container_column = container_indent +
          quote_content_column_before(source, token.start())
        buf.write_string(
          strip_container_columns(source, token, container_column, text),
        )
      }
      IndentationToken if !in_html => buf.write_string(text)
      HtmlBlockOpenToken => {
        in_html = true
        // NB: HtmlBlockOpen text does not include the trailing newline;
        // the lexer emits that separately as a @syntax.NewlineToken.
        buf.write_string(text)
      }
      // Defensive: the parser guarantees @syntax.HtmlBlockOpenToken is first, so
      // in_html is always true here for well-formed CSTs.
      HtmlTextToken | TextToken if in_html => buf.write_string(text)
      // HTML block parsing emits newline runs as @syntax.NewlineToken; @syntax.BlankLineToken
      // remains structural outside code blocks.
      NewlineToken if in_html => buf.write_string("\n")
      _ => ()
    }
  }
  buf.to_string()
}

///|
fn html_block_content_origin(node : @seam.SyntaxNode) -> Origin? {
  // Unlike code_block_content_origin, include @syntax.HtmlBlockOpenToken: HTML blocks
  // have no close fence, and the opening line is content.
  span_token_origins(
    [
      for token in node.direct_tokens() if @syntax.SyntaxKind::from_raw(
        token.kind(),
      )
      is (IndentationToken
      | HtmlBlockOpenToken
      | HtmlTextToken
      | TextToken
      | NewlineToken) => origin_from_token(token)
    ],
  )
}

///|
/// The origin excludes the line break after the opening fence and the one
/// before the closing fence.
fn fenced_code_block_content_origin(node : @seam.SyntaxNode) -> Origin? {
  let mut in_code = false
  let mut last_end : Int32? = None
  let content_tokens : Array[@seam.SyntaxToken] = []
  for token in node.direct_tokens() {
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      CodeFenceOpenToken => {
        in_code = true
        if last_end is None {
          last_end = Some(token.end())
        }
        continue
      }
      CodeFenceCloseToken => in_code = false
      IndentationToken => {
        in_code = true
        content_tokens.push(token)
      }
      CodeTextToken | NewlineToken | BlankLineToken if in_code =>
        content_tokens.push(token)
      _ => ()
    }
  }
  let is_newline = fn(token : @seam.SyntaxToken) {
    token.kind() == @syntax.NewlineToken.to_raw()
  }
  let content = match content_tokens[:] {
    [first, .. rest] if is_newline(first) => rest
    all => all
  }
  let trimmed = match content {
    [.. rest, last] if is_newline(last) => rest
    all => all
  }
  match (trimmed, content, content_tokens) {
    ([first, ..], _, _) =>
      Some(Origin(start=first.start(), end=trimmed[trimmed.length() - 1].end()))
    (_, [first, ..], _) => Some(zero_width_origin_at(first.start()))
    (_, _, [.., last]) => Some(zero_width_origin_at(last.end()))
    _ => last_end.map(zero_width_origin_at)
  }
}

///|
fn lower_list_children(
  node : @seam.SyntaxNode,
  context : LoweringContext,
) -> Array[Node] {
  [
    for child in node.children() if child.kind() ==
    @syntax.ListItemNode.to_raw() => lower_node(child, context)
  ]
}

///|
fn list_node_has_structural_blank_line(node : @seam.SyntaxNode) -> Bool {
  let mut previous_was_setext_heading = false
  for element in node.elements() {
    match element {
      Node(child) => previous_was_setext_heading = is_setext_heading(child)
      Token(token) => {
        // A @syntax.BlankLineToken immediately after a setext heading is the
        // heading's structural line ending, not a loose-list separator.
        if token.kind() == @syntax.BlankLineToken.to_raw() &&
          !previous_was_setext_heading {
          return true
        }
        previous_was_setext_heading = false
      }
    }
  }
  false
}

///|
fn list_spread_from_node(
  node : @seam.SyntaxNode,
  children : Array[Node],
) -> Bool {
  list_node_has_structural_blank_line(node) ||
  children.any(child => child.spread() == Some(true))
}

///|
/// Lower one Markdown syntax node, and its descendants, into IR.
///
/// Constructs without a MarkdownIR counterpart lower to explicit `Unsupported`
/// nodes instead of cloned CST token piles.
fn lower_node(node : @seam.SyntaxNode, context : LoweringContext) -> Node {
  let origin = origin_from_node(node)
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    DocumentNode =>
      Node::document(
        node
        .children()
        .filter_map(child => lower_flow_child(child, context))
        .collect(),
        origin,
      )
    HeadingNode => {
      guard heading_depth_from_marker(node.cst_node()) is Some(depth) else {
        return Node::unsupported("invalid heading marker", origin)
      }
      let children = normalize_heading_whitespace(
        collect_inline_children(node, context),
        node,
        setext=is_setext_heading(node),
      )
      Node::heading(
        depth,
        resolve_inline_images(children, context.source),
        origin,
        span_origin_of_children(children),
      )
    }
    ParagraphNode => lower_paragraph(node, context)
    BlockQuoteNode =>
      Node::block_quote(
        node
        .children()
        .filter_map(child => {
          lower_flow_child(child, context, trim_paragraph_start=true)
        })
        .collect(),
        origin,
      )
    UnorderedListNode => {
      let children = lower_list_children(node, context)
      Node::unordered_list(
        children,
        origin,
        spread=list_spread_from_node(node, children),
        marker=children.get(0).bind(first => first.list_marker()),
      )
    }
    OrderedListNode => {
      let children = lower_list_children(node, context)
      Node::ordered_list(
        children,
        origin,
        spread=list_spread_from_node(node, children),
        marker=children.get(0).bind(ordered_list_marker_from_ir),
      )
    }
    ListItemNode => lower_list_item(node, context)
    FencedCodeBlockNode => lower_fenced_code_block(node, context.source)
    IndentedCodeBlockNode => lower_indented_code_block(node, context.source)
    HtmlBlockNode =>
      Node::html_block(
        html_block_value(node, context.source),
        origin,
        html_block_content_origin(node),
      )
    ThematicBreakNode => Node::thematic_break(origin)
    ErrorNode => context.recovered(node)
    kind => Node::unsupported("unsupported node: " + kind.to_string(), origin)
  }
}

///|
fn lower_list_item(node : @seam.SyntaxNode, context : LoweringContext) -> Node {
  let children : Array[Node] = []
  let mut task : Task? = None
  let mut checked_first_block = false
  for child in node.children() {
    let kind = @syntax.SyntaxKind::from_raw(child.kind())
    match kind {
      LinkReferenceDefinitionNode | ErrorNode => ()
      ParagraphNode if !checked_first_block => {
        checked_first_block = true
        let (paragraph, extracted_task) = lower_paragraph_with_task(
          child,
          context,
          trim_start=true,
          extract_task=context.extensions.has_task_list(),
        )
        task = extracted_task
        children.push(paragraph)
      }
      _ => {
        if is_flow_block_kind(kind) {
          checked_first_block = true
        }
        if lower_flow_child(child, context, trim_paragraph_start=true)
          is Some(lowered) {
          children.push(lowered)
        }
      }
    }
  }
  let content_origin = match children {
    [first, ..] => first.content_origin()
    [] => None
  }
  let origin = origin_from_node(node)
  let spread = list_node_has_structural_blank_line(node)
  match ordered_list_marker_from_node(node) {
    Some(_) as marker =>
      Node::ordered_list_item(
        children,
        origin,
        spread~,
        content_origin,
        marker~,
        task?,
      )
    None =>
      Node::list_item(
        children,
        origin,
        spread~,
        content_origin,
        marker=list_marker_from_node(node),
        task?,
      )
  }
}

///|
fn lower_fenced_code_block(node : @seam.SyntaxNode, source : String) -> Node {
  let origin = origin_from_node(node)
  let info = match node.token(@syntax.CodeFenceOpenToken.to_raw()) {
    Some(open_token) => fenced_code_block_info(open_token)
    None => None
  }
  let closed = node.token(@syntax.CodeFenceCloseToken.to_raw()) is Some(_)
  Node::code_block(
    fenced_code_block_value(node, source),
    Fenced(info~, closed~),
    origin,
    fenced_code_block_content_origin(node),
  )
}

///|
fn lower_indented_code_block(node : @seam.SyntaxNode, source : String) -> Node {
  // Indented code content is visually deindented using CommonMark tab stops;
  // that mapping is not necessarily a single source slice, so content_origin
  // remains None until indented-code local rewrites reindent per line.
  Node::code_block(
    indented_code_block_value(node, source),
    Indented,
    origin_from_node(node),
    None,
  )
}

///|
fn diagnostics_in_origin(
  source_id : @diagnostic.SourceId,
  diagnostics : @loom.DiagnosticSet,
  origin : Origin,
) -> Array[@diagnostic.Diagnostic] {
  let overlaps = fn(label : @diagnostic.DiagnosticLabel) {
    let start = label.span.range.start.value
    let end = label.span.range.end.value
    label.style == Primary &&
    label.span.source_id == source_id &&
    (if start == end && origin.start == origin.end {
      start == origin.start
    } else {
      start < origin.end && origin.start < end
    })
  }
  [
    for diagnostic in diagnostics.items() if diagnostic.labels.any(overlaps) =>
      diagnostic
  ]
}

///|
/// Lower a Markdown `SyntaxNode` into an IR `Node`.
///
/// Built by a direct recursive walk rather than `CstFold` because MarkdownIR
/// stores absolute source origins, and `CstFold` reuses cached results
/// verbatim based on position-independent structural hashes. CommonMark
/// semantics are used unless `extensions` explicitly enables more. Using `CstFold`
/// would return stale origins after position-shifting edits. See
/// `docs/decisions/2026-06-16-markdown-ir-performance-policy.md`.
fn from_syntax_core(
  source_id : @diagnostic.SourceId,
  root : @seam.SyntaxNode,
  source : String,
  diagnostics : @loom.DiagnosticSet?,
  extensions : Extensions,
) -> Node {
  let reference_definitions = collect_link_reference_definitions(
    syntax_root(root),
  )
  let context : LoweringContext = {
    source_id,
    source,
    reference_definition_lookup: label => reference_definitions.lookup(label),
    diagnostics_in_origin: match diagnostics {
      Some(value) => origin => diagnostics_in_origin(source_id, value, origin)
      None => _ => []
    },
    extensions,
  }
  decode_text_entities(lower_node(root, context), source)
}

///|
/// Source-aware lowering from one coherent parser snapshot.
pub fn from_syntax_snapshot(
  snapshot : @loom.ParseSnapshot,
  extensions~ : Extensions = Extensions::none(),
) -> Node {
  from_syntax_core(
    snapshot.source_id,
    snapshot.syntax,
    snapshot.source,
    Some(snapshot.diagnostics),
    extensions,
  )
}

///|
/// Lower a parsed syntax tree with optional diagnostics and extensions.
pub fn from_syntax(
  source_id : @diagnostic.SourceId,
  root : @seam.SyntaxNode,
  diagnostics? : @loom.DiagnosticSet,
  extensions~ : Extensions = Extensions::none(),
) -> Node {
  from_syntax_core(
    source_id,
    root,
    syntax_root(root).text(),
    diagnostics,
    extensions,
  )
}

///|
/// Lower a parsed CST node with its authoritative source string and optional diagnostics.
pub fn from_cst(
  source_id : @diagnostic.SourceId,
  cst : @seam.CstNode,
  source : String,
  diagnostics? : @loom.DiagnosticSet,
  extensions~ : Extensions = Extensions::none(),
) -> Node {
  from_syntax_core(
    source_id,
    @seam.SyntaxNode(cst),
    source,
    diagnostics,
    extensions,
  )
}
