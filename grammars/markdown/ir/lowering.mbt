///|
fn is_literal_emphasis_marker_text(text : String) -> Bool {
  text.length() > 0 &&
  (text.code_unit_at(0) == '*' || text.code_unit_at(0) == '_')
}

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
fn trim_inline_backslash_end_before_newline(children : Array[Node]) -> Unit {
  guard children.pop() is Some({ node: Text(value), .. } as last) else {
    abort("hard-break backslash must follow inline text")
  }
  guard value.has_suffix("\\") else {
    abort("hard-break backslash must end inline text")
  }
  if value.length() > 1 {
    children.push(last.cut_text(end=1))
  }
}

///|
fn flush_pending_inline_newline(
  children : Array[Node],
  origin : Origin,
  soft_breaks : Bool,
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
  } else if @line_metrics.preceded_by_odd_backslashes(source, origin.start) {
    trim_inline_backslash_end_before_newline(children)
    children.push(
      Node::hard_break(
        Backslash,
        Origin(start=origin.start - 1, end=origin.end),
      ),
    )
  } else if soft_breaks {
    children.push(Node::soft_break(origin))
  }
}

///|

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
/// How the previous sibling token constrains the next one.
priv struct InlineAdjacency {
  /// The previous text ends in an unpaired backslash, escaping what follows.
  ends_escaped : Bool
  /// The previous token was a literal delimiter that merges with what follows.
  joins_next : Bool
}

///|
let not_adjacent : InlineAdjacency = { ends_escaped: false, joins_next: false, }

///|
fn push_inline_text_token(
  children : Array[Node],
  token : @seam.SyntaxToken,
  previous : InlineAdjacency,
  can_join~ : Bool = true,
  push~ : (Node) -> Unit,
) -> InlineAdjacency {
  let raw = token.text().to_owned()
  let origin = origin_from_token(token)
  let text = @unicode.strip_backslash_escapes(raw)
  let literal_marker = is_literal_emphasis_marker_text(raw)
  if can_join && (previous.joins_next || literal_marker) {
    append_inline_text_ir(children, text, origin)
  } else {
    push(Node::text(text, origin))
  }
  {
    ends_escaped: @line_metrics.text_ends_with_odd_backslashes(raw),
    joins_next: literal_marker,
  }
}

///|
fn push_inline_backtick_token(
  children : Array[Node],
  token : @seam.SyntaxToken,
  previous : InlineAdjacency,
  push~ : (Node) -> Unit,
) -> InlineAdjacency {
  let text = token.text().to_owned()
  let origin = origin_from_token(token)
  if previous.ends_escaped {
    append_escaped_inline_delimiter_ir(children, text, origin)
  } else {
    push(Node::text(text, origin))
  }
  { ends_escaped: false, joins_next: previous.ends_escaped, }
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
fn lower_inline_text_token(token : @seam.SyntaxToken) -> Node {
  Node::text(
    @unicode.strip_backslash_escapes(token.text().to_owned()),
    origin_from_token(token),
  )
}

///|
/// Context for parser-recovery delimiters that remain literal because their
/// opener was backslash-escaped. CST recovery stays lossless; this state only
/// controls the semantic MarkdownIR projection.
priv enum EscapedInlineRecoveryState {
  NoEscapedInlineRecovery
  EscapedBracketRecovery(Int32)
  AfterEscapedBracketRecovery(Int32)
  EscapedParenthesisRecovery(Int32)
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
fn escaped_inline_recovery_after_text(
  state : EscapedInlineRecoveryState,
  source : String,
  origin : Origin,
) -> EscapedInlineRecoveryState {
  let mut next = match state {
    AfterEscapedBracketRecovery(_) => NoEscapedInlineRecovery
    _ => state
  }
  let mut offset = origin.start
  while offset < origin.end {
    match source.get_char(offset) {
      Some('\n') | Some('\r') => next = NoEscapedInlineRecovery
      Some('[') if @line_metrics.preceded_by_odd_backslashes(source, offset) =>
        match next {
          EscapedBracketRecovery(depth) =>
            next = EscapedBracketRecovery(depth + 1)
          EscapedParenthesisRecovery(_) => ()
          _ => next = EscapedBracketRecovery(1)
        }
      _ => ()
    }
    offset = offset + 1
  }
  next
}

///|
fn escaped_inline_recovery_after_inline(
  state : EscapedInlineRecoveryState,
) -> EscapedInlineRecoveryState {
  match state {
    AfterEscapedBracketRecovery(_) => NoEscapedInlineRecovery
    _ => state
  }
}

///|
fn escaped_inline_recovery_transition(
  state : EscapedInlineRecoveryState,
  text : String,
  origin : Origin,
) -> (EscapedInlineRecoveryState, Bool) {
  match state {
    EscapedBracketRecovery(depth) if text == "]" =>
      if depth == 1 {
        (AfterEscapedBracketRecovery(origin.end), true)
      } else {
        (EscapedBracketRecovery(depth - 1), true)
      }
    AfterEscapedBracketRecovery(previous_end) if text == "(" &&
      origin.start == previous_end => (EscapedParenthesisRecovery(1), true)
    EscapedParenthesisRecovery(depth) if text == "(" =>
      (EscapedParenthesisRecovery(depth + 1), true)
    EscapedParenthesisRecovery(depth) if text == ")" =>
      if depth == 1 {
        (NoEscapedInlineRecovery, true)
      } else {
        (EscapedParenthesisRecovery(depth - 1), true)
      }
    _ => (NoEscapedInlineRecovery, false)
  }
}

///|
/// Reclassify only recovery artifacts proven to continue an escaped opener.
/// Incoming diagnostics win over the contextual literal classification so
/// callers never lose externally supplied recovery information.
fn normalize_escaped_inline_recoveries(
  children : Array[Node],
  source : String,
  diagnostics_in_origin : (Origin) -> Array[@diagnostic.Diagnostic],
) -> Array[Node] {
  let normalized : Array[Node] = []
  let mut state = NoEscapedInlineRecovery
  for child in children {
    let origin = child.origin()
    match child.node {
      Text(value) => {
        let continues_escaped_parentheses = state
          is EscapedParenthesisRecovery(_)
        if continues_escaped_parentheses {
          append_inline_text_ir(normalized, value, origin)
        } else {
          normalized.push(child)
        }
        state = escaped_inline_recovery_after_text(state, source, origin)
      }
      Raw(value, _) | Recovered(value, _) => {
        let (next, literal) = escaped_inline_recovery_transition(
          state, value, origin,
        )
        if literal && diagnostics_in_origin(origin).length() == 0 {
          state = next
          append_inline_text_ir(normalized, value, origin)
        } else {
          state = if literal { NoEscapedInlineRecovery } else { next }
          normalized.push(child)
        }
      }
      SoftBreak | HardBreak(_) => {
        state = NoEscapedInlineRecovery
        normalized.push(child)
      }
      _ => {
        state = escaped_inline_recovery_after_inline(state)
        normalized.push(child)
      }
    }
  }
  normalized
}

///|
fn finalize_inline_reference_children(
  children : Array[Node],
  context : LoweringContext,
) -> Array[Node] {
  children
  |> normalize_escaped_inline_recoveries(
    context.source,
    context.diagnostics_in_origin,
  )
  |> resolve_shortcut_references(context)
  |> resolve_emphasis_boundary_shortcuts(context)
  |> literalize_balanced_raw_parentheses
  |> resolve_inline_images(context.source)
}

///|
fn lower_direct_inline_node(
  node : @seam.SyntaxNode,
  context : LoweringContext,
) -> Node? {
  match @syntax.SyntaxKind::from_raw(node.kind()) {
    LinkReferenceDefinitionNode => None
    TaskListMarkerNode if context.extensions.has_task_list() => None
    kind if is_flow_block_kind(kind) => None
    _ => Some(lower_inline_node(node, context, soft_breaks=true))
  }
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
  | CodeBlockNode
  | BlockQuoteNode)
}

///|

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
fn lower_literal_link_token(token : @seam.SyntaxToken) -> Node? {
  let kind = @syntax.SyntaxKind::from_raw(token.kind())
  let origin = origin_from_token(token)
  match kind {
    TextToken => Some(lower_inline_text_token(token))
    NewlineToken => Some(Node::soft_break(origin))
    // This helper is used exclusively for the parser-confirmed
    // LiteralLinkDisposition envelope.  Its recovery tokens spell literal
    // Markdown, unlike recovery elsewhere in the document.
    BacktickToken | ErrorToken | ErrorNode =>
      Some(Node::text(token.text().to_owned(), origin))
    _ => delimiter_text(kind).map(text => Node::text(text, origin))
  }
}

///|
/// Inspect only an already-lowered inline subtree. The explicit stack keeps
/// this bounded by the subtree's MarkdownIR nodes without recursive CST or
/// source traversal.
fn node_contains_link(node : Node) -> Bool {
  let pending : Array[Node] = [node]
  while pending.length() > 0 {
    let current = pending.pop().unwrap()
    if current.node is Link(_, _, _, _) {
      return true
    }
    for child in current.children() {
      pending.push(child)
    }
  }
  false
}

///|
/// Hide an outer literal link opener from shortcut-reference resolution by
/// joining it to its contiguous label prefix so nested-link precedence holds.
fn hide_nested_link_opener(atoms : Array[Node]) -> Array[Node] {
  if atoms
    is [
      { node: Text("["), origin: opener, },
      { node: Text(prefix), origin: label, },
      .. rest,
    ] &&
    opener.end == label.start {
    let joined = Node::text(
      "[" + prefix,
      Origin(start=opener.start, end=label.end),
    )
    [joined, ..rest]
  } else {
    atoms
  }
}

///|
fn lower_literal_link_node_atoms(
  node : @seam.SyntaxNode,
  context : LoweringContext,
) -> Array[Node] {
  let atoms : Array[Node] = []
  let mut preceding_text_ends_escaped = false
  let mut contains_nested_link = false
  for element in node.elements() {
    let escaped = preceding_text_ends_escaped
    preceding_text_ends_escaped = false
    match element {
      Token(token) => {
        let kind = @syntax.SyntaxKind::from_raw(token.kind())
        if escaped &&
          (kind is BacktickToken || (kind is TextToken && token.text() == ">")) {
          // The lexer may split an escaped inline delimiter from the
          // preceding @syntax.TextToken. Reuse the normal inline recovery path so the
          // escape is removed while the merged origin still covers both
          // source tokens.
          append_escaped_inline_delimiter_ir(
            atoms,
            token.text().to_owned(),
            origin_from_token(token),
          )
          continue
        }
        if lower_literal_link_token(token) is Some(atom) {
          atoms.push(atom)
        }
        preceding_text_ends_escaped = kind is TextToken &&
          @line_metrics.text_ends_with_odd_backslashes(token.text())
      }
      Node(child) => {
        let lowered = match @syntax.SyntaxKind::from_raw(child.kind()) {
          // A nested candidate in a LiteralLinkDisposition envelope is
          // literal source, but preserve every already-typed non-recovery
          // atom (notably inline HTML and any nested image/link result).
          LinkNode =>
            lower_link_node_atoms(child, context, soft_breaks=false).map(atom => {
              match atom.node {
                Raw(value, _) | Recovered(value, _) =>
                  Node::text(value, atom.origin())
                _ => atom
              }
            })
          // See lower_literal_link_token: only this literal @syntax.LinkNode fallback
          // has authority to turn parser recovery into visible text.
          ErrorNode => [Node::text(child.text(), origin_from_node(child))]
          _ => [lower_inline_node(child, context, soft_breaks=false)]
        }
        contains_nested_link = contains_nested_link ||
          lowered.any(node_contains_link)
        atoms.append(lowered)
      }
    }
  }
  // The parser marks an outer candidate containing an active nested link as a
  // literal envelope.  Hide only its primary opener from the later shortcut
  // pass by joining it to the contiguous label prefix; any suffix `[ref]`
  // remains a separate exact bracket atom and can resolve normally.
  if contains_nested_link {
    hide_nested_link_opener(atoms)
  } else {
    atoms
  }
}

///|
/// A parser-confirmed LiteralLinkDisposition keeps the label brackets
/// structural but lowers every suffix token as @syntax.TextToken.  Valid inline and
/// full/collapsed-reference candidates always retain a structural suffix
/// opener, so this shape is unambiguous without rereading source text.
fn is_literal_link_node_envelope(node : @seam.SyntaxNode) -> Bool {
  let kinds = node
    .direct_tokens()
    .map(token => @syntax.SyntaxKind::from_raw(token.kind()))
    .collect()
  guard kinds.search(RightBracketToken) is Some(label_closer) else {
    return false
  }
  let suffix = kinds[label_closer + 1:]
  suffix.contains(TextToken) &&
  !suffix.contains(LeftParenToken) &&
  !suffix.contains(LeftBracketToken)
}

///|
fn origin_between(start : Int32?, end : Int32?) -> Origin? {
  if start is Some(start) && end is Some(end) && start <= end {
    Some(Origin(start~, end~))
  } else {
    None
  }
}

///|
fn lower_link_node_atoms(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  soft_breaks~ : Bool,
) -> Array[Node] {
  if is_literal_link_node_envelope(node) {
    return lower_literal_link_node_atoms(node, context)
  }
  let display : Array[Node] = []
  let mut label_start : Int32? = None
  let mut label_end : Int32? = None
  let mut target_start : Int32? = None
  let mut target_end : Int32? = None
  let mut reference_start : Int32? = None
  let mut reference_end : Int32? = None
  let mut target_depth = 0
  let mut in_angle_destination = false
  let mut adjacency = not_adjacent
  for element in node.elements() {
    let previous = adjacency
    adjacency = not_adjacent
    match element {
      Token(token) => {
        let origin = origin_from_token(token)
        let in_label = label_end is None
        let in_target = target_depth > 0
        match @syntax.SyntaxKind::from_raw(token.kind()) {
          LeftBracketToken if in_label => label_start = Some(origin.end)
          RightBracketToken if in_label => label_end = Some(origin.start)
          LeftBracketToken if !in_target => reference_start = Some(origin.end)
          RightBracketToken if !in_target && reference_start is Some(_) =>
            reference_end = Some(origin.start)
          LeftParenToken if !in_label && !in_target => {
            target_depth = 1
            target_start = Some(origin.end)
            in_angle_destination = false
          }
          LeftParenToken if in_target && !in_angle_destination =>
            target_depth += 1
          RightParenToken if in_target && !in_angle_destination => {
            target_depth -= 1
            if target_depth == 0 {
              target_end = Some(origin.start)
            }
          }
          TextToken if in_target => {
            if target_start == Some(origin.start) &&
              token.text().has_prefix("<") {
              in_angle_destination = true
            }
            if in_angle_destination && token.text().has_suffix(">") {
              in_angle_destination = false
            }
          }
          TextToken if in_label =>
            adjacency = push_inline_text_token(display, token, previous, push=child => {
              display.push(child)
            })
          BacktickToken if in_label =>
            adjacency = push_inline_backtick_token(display, token, previous, push=child => {
              display.push(child)
            })
          ErrorToken | ErrorNode if in_label => display.push(context.raw(token))
          _ => ()
        }
      }
      Node(child) =>
        if label_end is None {
          display.append(lower_inline_atoms(child, context, soft_breaks~))
        }
    }
  }
  let normalized_display = finalize_inline_reference_children(display, context)
  let label = origin_between(label_start, label_end)
  let label_origin = label.bind(label => {
    contiguous_label_origin(normalized_display, label.start, label.end)
  })
  if origin_between(target_start, target_end)
    is Some({ start, .. } as target_origin) {
    guard parse_inline_link_target(source_slice(context.source, target_origin))
      is Some(target) else {
      return lower_literal_link_node_atoms(node, context)
    }
    let link = Node::link_with_metadata(
      normalized_display,
      target.destination,
      target.title,
      Inline,
      origin_from_node(node),
      label_origin,
      None,
      Some(
        Origin(
          start=start + target.destination_start,
          end=start + target.destination_end,
        ),
      ),
      if target.title_start is Some(title_start) &&
        target.title_end is Some(title_end) {
        Some(Origin(start=start + title_start, end=start + title_end))
      } else {
        None
      },
    )
    return [link]
  }
  let reference_label_origin = origin_between(reference_start, reference_end)
  guard label is Some(label) &&
    (reference_label_origin is Some(_) || reference_start is None) else {
    return lower_literal_link_node_atoms(node, context)
  }
  let (lookup_origin, form) : (Origin, LinkReferenceForm) = match
    reference_label_origin {
    None => (label, ShortcutReference)
    Some(reference) if reference.start == reference.end =>
      (label, CollapsedReference)
    Some(reference) => (reference, FullReference)
  }
  guard lookup_bounded_link_reference_definition(context, lookup_origin)
    is Some(definition) else {
    return lower_literal_link_node_atoms(node, context)
  }
  let link = Node::link_with_metadata(
    normalized_display,
    definition.destination_value,
    definition.title_value,
    form,
    origin_from_node(node),
    label_origin,
    reference_label_origin,
    Some(definition.destination_value_origin),
    definition.title_value_origin,
  )
  [link]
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
/// Lower an inline child; a link that falls back to literal text spans several
/// atoms so later passes can still pair its brackets.
fn lower_inline_atoms(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  soft_breaks~ : Bool,
) -> Array[Node] {
  if @syntax.SyntaxKind::from_raw(node.kind()) is LinkNode {
    lower_link_node_atoms(node, context, soft_breaks~)
  } else {
    [lower_inline_node(node, context, soft_breaks~)]
  }
}

///|
fn lower_inline_node(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  soft_breaks~ : Bool,
) -> Node {
  let origin = origin_from_node(node)
  let emphasis_children = () => {
    finalize_inline_reference_children(
      collect_inline_children(
        node,
        context,
        skip_kind=EmphasisDelimiterToken,
        soft_breaks~,
      ),
      context,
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
    TaskListMarkerNode => Node::text(node.text(), origin)
    ReferenceLinkOpenerNode => Node::text("[", origin)
    LinkNode => lower_link_node_atoms(node, context, soft_breaks~)[0]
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
  let origin = if node.kind() == @syntax.ListItemNode.to_raw() {
    list_item_paragraph_origin(node, content_origin)
  } else {
    origin_from_node(node)
  }
  Node::paragraph(
    finalize_inline_reference_children(children, context),
    origin,
    content_origin,
  )
}

///|
fn lower_paragraph(
  node : @seam.SyntaxNode,
  context : LoweringContext,
  trim_start~ : Bool = false,
) -> Node {
  let children = normalize_paragraph_boundary_spaces(
    collect_inline_children(node, context, soft_breaks=true),
  )
  complete_paragraph(
    node,
    if trim_start {
      trim_container_inline_start(children)
    } else {
      children
    },
    context,
  )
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
fn task_from_list_item_node(
  node : @seam.SyntaxNode,
  allow_prefixed~ : Bool,
  extensions : Extensions,
) -> Task? {
  guard extensions.has_task_list() else { return None }
  let task_kind = @syntax.TaskListMarkerNode.to_raw()
  let marker = match node.child(task_kind) {
    None if allow_prefixed &&
      node
      .children()
      .find_first(child => {
        child.kind() != @syntax.LinkReferenceDefinitionNode.to_raw()
      })
      is Some(first_block) &&
      first_block.kind() == @syntax.ParagraphNode.to_raw() =>
      first_block.child(task_kind)
    direct => direct
  }
  guard marker is Some(marker) else { return None }
  let checked = match marker.text().trim_start(chars=" ") {
    ['[', 'x' | 'X', ']'] => true
    ['[', ' ' | '\t', ']'] => false
    _ => return None
  }
  Some(Task(checked~, marker_origin=origin_from_node(marker)))
}

///|
fn list_item_paragraph_origin(
  node : @seam.SyntaxNode,
  content_origin : Origin?,
) -> Origin {
  match (content_origin, list_item_marker_token(node)) {
    (Some(origin), _) => origin
    (None, Some(marker)) => zero_width_origin_at(marker.end())
    (None, None) => zero_width_origin_at(node.end())
  }
}

///|
fn trim_container_inline_start(children : Array[Node]) -> Array[Node] {
  update_first(children, first => first.trim_text_start(" \t"))
}

///|
fn has_non_blank_inline_content(ir : Node) -> Bool {
  match ir.node {
    Text(text) => @line_metrics.has_non_blank_inline_content(text)
    SoftBreak => false
    _ => true
  }
}

///|
fn remove_task_marker_line_break(
  node : @seam.SyntaxNode,
  children : Array[Node],
  extensions : Extensions,
) -> Array[Node] {
  guard task_from_list_item_node(node, allow_prefixed=false, extensions)
    is Some(_) else {
    return children
  }
  match children {
    [{ node: SoftBreak, .. }, .. rest] => rest.to_owned()
    _ => children
  }
}

///|
fn remove_selected_task_marker(
  children : Array[Node],
  task : Task?,
) -> Array[Node] {
  guard task is Some({ marker_origin, .. }) else { return children }
  let mut prefixed = false
  let retained_children = children.map(child => {
    guard child.node is Paragraph([first, .. rest], _) &&
      first.origin() == marker_origin else {
      return child
    }
    prefixed = true
    guard first.node is Text(_) else { return child }
    let retained = trim_container_inline_start(rest.to_owned())
    Node::paragraph(retained, child.origin(), span_origin_of_children(retained))
  })
  match retained_children {
    [{ node: Paragraph([], _), .. }, .. rest] if prefixed => rest.to_owned()
    _ => retained_children
  }
}

///|
fn lower_list_item_children(
  node : @seam.SyntaxNode,
  context : LoweringContext,
) -> Array[Node] {
  let collected_inline_children = normalize_paragraph_boundary_spaces(
    remove_task_marker_line_break(
      node,
      collect_inline_children(
        node,
        context,
        soft_breaks=true,
        direct_list_item=true,
      ),
      context.extensions,
    ),
  )
  let inline_children = trim_container_inline_start(
    if collected_inline_children.any(has_non_blank_inline_content) {
      collected_inline_children
    } else {
      []
    },
  )
  [
    complete_paragraph(node, inline_children, context),
    ..node
    .children()
    .filter_map(child => {
      if @syntax.SyntaxKind::from_raw(child.kind()) is ErrorNode {
        None
      } else {
        lower_flow_child(child, context, trim_paragraph_start=true)
      }
    }),
  ]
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
/// The offset is a structural prefix token, before any HTML content.
fn html_quote_content_column_before(source : String, offset : Int32) -> Int32 {
  let line_start = @line_metrics.line_start_offset_before(source, offset)
  match source[line_start:offset].rev_find(">") {
    Some(relative) => {
      let after_marker = line_start + relative + 1
      let column = @line_metrics.visual_column_at_offset(source, after_marker)
      match source.get_char(after_marker) {
        Some(' ' | '\t') => column + 1
        _ => column
      }
    }
    None => 0
  }
}

///|
/// Extract HTML content while removing list-owned physical indentation.
/// Relative HTML indentation and line endings remain content.
fn html_block_value(node : @seam.SyntaxNode, source : String) -> String {
  let list_owner = node
    .parent()
    .filter(parent => parent.kind() == @syntax.ListItemNode.to_raw())
  let container_indent = match list_owner {
    Some(owner) =>
      nearest_container_content_column(node, source) -
      list_item_marker_token(owner).map_or(0, marker => {
        html_quote_content_column_before(source, marker.start())
      })
    None => 0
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
          html_quote_content_column_before(source, token.start())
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
        collect_inline_children(node, context, soft_breaks=true),
        node,
        setext=is_setext_heading(node),
      )
      Node::heading(
        depth,
        finalize_inline_reference_children(children, context),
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
    CodeBlockNode => lower_code_block(node, context.source)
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
  let children = lower_list_item_children(node, context)
  let own_content_origin = children[0].content_origin()
  let task = task_from_list_item_node(
    node,
    allow_prefixed=children[0].node is Paragraph(inlines, _) &&
      !inlines.iter().any(has_non_blank_inline_content),
    context.extensions,
  )
  let children = remove_selected_task_marker(children, task)
  let content_origin = match children {
    [first, ..] => first.content_origin()
    [] => own_content_origin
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
fn lower_code_block(node : @seam.SyntaxNode, source : String) -> Node {
  let origin = origin_from_node(node)
  if node.token(@syntax.CodeFenceOpenToken.to_raw()) is Some(open_token) &&
    !code_block_is_indented_fence(node, source) {
    let info = fenced_code_block_info(open_token)
    let closed = node.token(@syntax.CodeFenceCloseToken.to_raw()) is Some(_)
    Node::code_block(
      fenced_code_block_value(node, source),
      Fenced(info~, closed~),
      origin,
      fenced_code_block_content_origin(node),
    )
  } else {
    // Indented code content is visually deindented using CommonMark tab stops;
    // that mapping is not necessarily a single source slice, so content_origin
    // remains None until indented-code local rewrites reindent per line.
    Node::code_block(
      indented_code_block_value(node, source),
      Indented,
      origin,
      None,
    )
  }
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
