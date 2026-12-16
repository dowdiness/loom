///|
fn trim_inline_text_end_before_newline(children : Array[MarkdownIR]) -> Int32 {
  match children.last() {
    Some({ node: Text(value), origin, }) => {
      let hard_break_spaces = value.length() -
        value.trim_end(chars=" "[:]).length()
      let trimmed = value.trim_end(chars=" \t"[:])
      let removed = value.length() - trimmed.length()
      if removed > 0 {
        children[children.length() - 1] = MarkdownIR::text(
          trimmed.to_owned(),
          MarkdownIROrigin(start=origin.start(), end=origin.end() - removed),
        )
      }
      hard_break_spaces
    }
    _ => 0
  }
}

///|
fn trim_inline_backslash_end_before_newline(
  children : Array[MarkdownIR],
) -> Unit {
  match children.pop() {
    Some({ node: Text(value), origin, }) => {
      guard value.has_suffix("\\") else {
        abort("hard-break backslash must end inline text")
      }
      let retained = value[:value.length() - 1].to_owned()
      if retained.length() > 0 {
        children.push(
          MarkdownIR::text(
            retained,
            MarkdownIROrigin(start=origin.start(), end=origin.end() - 1),
          ),
        )
      }
    }
    _ => abort("hard-break backslash must follow inline text")
  }
}

///|
fn flush_pending_inline_newline(
  children : Array[MarkdownIR],
  origin : MarkdownIROrigin,
  newline_text : String?,
  source : String,
) -> Unit {
  let hard_break_spaces = trim_inline_text_end_before_newline(children)
  if hard_break_spaces >= 2 {
    children.push(
      MarkdownIR::hard_break(
        HardBreakSurface::TrailingSpaces(hard_break_spaces),
        MarkdownIROrigin(
          start=origin.start() - hard_break_spaces,
          end=origin.end(),
        ),
      ),
    )
  } else if @line_metrics.preceded_by_odd_backslashes(source, origin.start()) {
    trim_inline_backslash_end_before_newline(children)
    children.push(
      MarkdownIR::hard_break(
        HardBreakSurface::Backslash,
        MarkdownIROrigin(start=origin.start() - 1, end=origin.end()),
      ),
    )
  } else {
    match newline_text {
      Some(_) => children.push(MarkdownIR::soft_break(origin))
      None => ()
    }
  }
}

///|
fn trim_inline_text_start_after_newline(child : MarkdownIR) -> MarkdownIR {
  match child.node {
    Text(value) => {
      let trimmed = value.trim_start(chars=" \t"[:])
      let removed = value.length() - trimmed.length()
      if removed > 0 {
        let origin = child.origin()
        MarkdownIR::text(
          trimmed.to_owned(),
          MarkdownIROrigin(start=origin.start() + removed, end=origin.end()),
        )
      } else {
        child
      }
    }
    _ => child
  }
}

///|

///|
fn append_escaped_inline_delimiter_ir(
  children : Array[MarkdownIR],
  text : String,
  origin : MarkdownIROrigin,
  preceded_by_escaped_text : Bool,
) -> Unit {
  if preceded_by_escaped_text {
    match children.last() {
      Some(previous) =>
        match previous.node {
          Text(value) if value.length() > 0 => {
            let prefix = value[:value.length() - 1].to_owned()
            let merged_origin = MarkdownIROrigin(
              start=previous.origin().start(),
              end=origin.end(),
            )
            children[children.length() - 1] = MarkdownIR::text(
              prefix + text,
              merged_origin,
            )
          }
          _ => children.push(MarkdownIR::text(text, origin))
        }
      None => children.push(MarkdownIR::text(text, origin))
    }
  } else {
    children.push(MarkdownIR::text(text, origin))
  }
}

///|
fn append_inline_text_ir(
  children : Array[MarkdownIR],
  text : String,
  origin : MarkdownIROrigin,
) -> Unit {
  match children.last() {
    Some(previous) =>
      match previous.node {
        Text(value) if previous.origin().end() == origin.start() =>
          children[children.length() - 1] = MarkdownIR::text(
            value + text,
            MarkdownIROrigin(start=previous.origin().start(), end=origin.end()),
          )
        _ => children.push(MarkdownIR::text(text, origin))
      }
    None => children.push(MarkdownIR::text(text, origin))
  }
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
  let buf = StringBuilder::StringBuilder()
  let mut crosses_structural_prefix = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match kind {
          @syntax.BlockQuoteMarkerToken => crosses_structural_prefix = true
          @syntax.IndentationToken => {
            let token_column = @line_metrics.visual_column_at_offset(
              source,
              token.start(),
            )
            let stripped = @line_metrics.strip_visual_columns(
              token.text().to_owned(),
              token_column,
              (content_column - token_column).max(0),
            )
            if stripped != token.text().to_owned() {
              crosses_structural_prefix = true
            }
            buf.write_string(stripped)
          }
          _ => buf.write_stringview(token.text())
        }
      }
      @seam.SyntaxElement::Node(child) => buf.write_string(child.text())
    }
  }
  (buf.to_string(), crosses_structural_prefix)
}

///|
fn lower_typed_inline_angle_node(
  node : @seam.SyntaxNode,
  source : String,
) -> MarkdownIR {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  let origin = origin_from_node(node)
  if kind is @syntax.InlineHtmlNode {
    let (text, crosses_structural_prefix) = typed_inline_html_semantic_text(
      node, source,
    )
    return MarkdownIR::inline_html(
      text,
      origin,
      if crosses_structural_prefix {
        None
      } else {
        Some(origin)
      },
    )
  }
  let text = node.text()
  guard text.length() >= 2 else { return MarkdownIR::text(text, origin) }
  let value = text[1:text.length() - 1].to_owned()
  let value_origin = MarkdownIROrigin(
    start=origin.start() + 1,
    end=origin.end() - 1,
  )
  match kind {
    @syntax.UriAutolinkNode =>
      MarkdownIR::autolink(
        UriAutolinkKind,
        value,
        @inline_angle.normalize_autolink_uri_destination(value),
        origin,
        Some(value_origin),
        Some(value_origin),
      )
    @syntax.EmailAutolinkNode =>
      MarkdownIR::autolink(
        EmailAutolinkKind,
        value,
        "mailto:" + value,
        origin,
        Some(value_origin),
        None,
      )
    @syntax.InlineHtmlNode =>
      abort("typed inline HTML returned before autolink lowering")
    _ => MarkdownIR::text(text, origin)
  }
}

///|
fn lower_inline_text_token(token : @seam.SyntaxToken) -> MarkdownIR {
  MarkdownIR::text(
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
priv struct MarkdownIRLoweringContext {
  source_id : @diagnostic.SourceId
  source : String
  reference_definition_lookup : (String) -> LinkReferenceDefinition?
  diagnostics_in_origin : (MarkdownIROrigin) -> Array[@diagnostic.Diagnostic]
  deferred_reference_candidates : Array[LocalReferenceCandidate]?
  extensions : MarkdownExtensions
}

///|
fn escaped_inline_recovery_after_text(
  state : EscapedInlineRecoveryState,
  source : String,
  origin : MarkdownIROrigin,
) -> EscapedInlineRecoveryState {
  let mut next = match state {
    AfterEscapedBracketRecovery(_) => NoEscapedInlineRecovery
    _ => state
  }
  let mut offset = origin.start()
  while offset < origin.end() {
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
  origin : MarkdownIROrigin,
) -> (EscapedInlineRecoveryState, Bool) {
  match state {
    EscapedBracketRecovery(depth) if text == "]" =>
      if depth == 1 {
        (AfterEscapedBracketRecovery(origin.end()), true)
      } else {
        (EscapedBracketRecovery(depth - 1), true)
      }
    AfterEscapedBracketRecovery(previous_end) if text == "(" &&
      origin.start() == previous_end => (EscapedParenthesisRecovery(1), true)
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
  children : Array[MarkdownIR],
  source : String,
  diagnostics_in_origin : (MarkdownIROrigin) -> Array[@diagnostic.Diagnostic],
) -> Array[MarkdownIR] {
  let normalized : Array[MarkdownIR] = []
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
      SoftBreak(_) | HardBreak(_, _) => {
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
  children : Array[MarkdownIR],
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  let normalized = normalize_escaped_inline_recoveries(
    children,
    context.source,
    context.diagnostics_in_origin,
  )
  if context.deferred_reference_candidates is Some(_) {
    normalized
  } else {
    resolve_normalized_inline_reference_children(normalized, context)
  }
}

///|
fn resolve_normalized_inline_reference_children(
  normalized : Array[MarkdownIR],
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  resolve_inline_images(
    literalize_balanced_raw_parentheses(
      resolve_emphasis_boundary_shortcuts(
        resolve_shortcut_references(normalized, context),
        context,
      ),
    ),
    context.source,
  )
}

///|
fn lower_inline_children_skip_with_diags(
  node : @seam.SyntaxNode,
  skip_kind : @syntax.SyntaxKind?,
  newline_text : String?,
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  finalize_inline_reference_children(
    collect_inline_children(
      node,
      GeneralInlineChildren(skip_kind, newline_text),
      context,
    ),
    context,
  )
}

///|
fn lower_direct_inline_node_with_diags(
  node : @seam.SyntaxNode,
  newline_text : String?,
  context : MarkdownIRLoweringContext,
) -> MarkdownIR? {
  let node_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match node_kind {
    @syntax.HeadingNode
    | @syntax.ParagraphNode
    | @syntax.UnorderedListNode
    | @syntax.OrderedListNode
    | @syntax.HtmlBlockNode
    | @syntax.ThematicBreakNode
    | @syntax.CodeBlockNode
    | @syntax.BlockQuoteNode
    | @syntax.LinkReferenceDefinitionNode => None
    @syntax.ReferenceLinkOpenerNode =>
      Some(MarkdownIR::reference_link_opener(origin_from_node(node)))
    @syntax.TaskListMarkerNode =>
      if context.extensions.has_task_list() {
        None
      } else {
        Some(MarkdownIR::text(node.text(), origin_from_node(node)))
      }
    _ => Some(lower_inline_node_with_diags(node, newline_text, context))
  }
}

///|

///|
fn normalize_inline_code_value(value : String) -> String {
  let line_normalized = StringBuilder::StringBuilder()
  let mut pending_carriage_return = false
  for ch in value {
    if pending_carriage_return {
      line_normalized.write_char(' ')
      pending_carriage_return = false
      if ch == '\n' {
        continue
      }
    }
    if ch == '\r' {
      pending_carriage_return = true
    } else if ch == '\n' {
      line_normalized.write_char(' ')
    } else {
      line_normalized.write_char(ch)
    }
  }
  if pending_carriage_return {
    line_normalized.write_char(' ')
  }
  let normalized = line_normalized.to_string()
  if normalized.length() >= 2 &&
    normalized.has_prefix(" ") &&
    normalized.has_suffix(" ") {
    let interior = normalized[1:normalized.length() - 1].to_owned()
    let has_non_space = for ch in interior {
      if ch != ' ' {
        break true
      }
    } nobreak {
      false
    }
    if has_non_space {
      interior
    } else {
      normalized
    }
  } else {
    normalized
  }
}

///|
fn lower_code_span_with_source(
  node : @seam.SyntaxNode,
  source : String?,
) -> (String, MarkdownIROrigin?) {
  let mut crosses_structural_prefix = false
  let buf = StringBuilder::StringBuilder()
  let content_tokens : Array[MarkdownIROrigin] = []
  let mut continuation_source : String? = None
  let mut continuation_content_column = 0
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.BlockQuoteMarkerToken
          | @syntax.ListMarkerToken
          | @syntax.OrderedListMarkerToken => crosses_structural_prefix = true
          @syntax.IndentationToken => {
            let source = match continuation_source {
              Some(source) => source
              None => {
                let source = source.unwrap_or_else(fn() {
                  syntax_root(node).text()
                })
                continuation_content_column = nearest_container_content_column(
                  node, source,
                )
                continuation_source = Some(source)
                source
              }
            }
            let token_column = @line_metrics.visual_column_at_offset(
              source,
              token.start(),
            )
            let stripped = @line_metrics.strip_visual_columns(
              token.text().to_owned(),
              token_column,
              (continuation_content_column - token_column).max(0),
            )
            if stripped != token.text().to_owned() {
              crosses_structural_prefix = true
            }
            buf.write_string(stripped)
          }
          @syntax.BacktickToken =>
            if token.start() != node.start() && token.end() != node.end() {
              buf.write_stringview(token.text())
              content_tokens.push(origin_from_token(token))
            }
          _ => {
            buf.write_stringview(token.text())
            content_tokens.push(origin_from_token(token))
          }
        }
      }
      _ => ()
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
fn span_token_origins(origins : Array[MarkdownIROrigin]) -> MarkdownIROrigin? {
  match origins {
    [] => None
    [first, ..] => {
      let last = origins.last().unwrap()
      Some(MarkdownIROrigin(start=first.start(), end=last.end()))
    }
  }
}

///|
fn contiguous_label_origin(
  children : Array[MarkdownIR],
  start : Int32,
  end : Int32,
) -> MarkdownIROrigin? {
  let mut cursor = start
  for child in children {
    let origin = child.origin()
    guard origin.start() == cursor else { return None }
    cursor = origin.end()
  }
  if cursor == end {
    Some(MarkdownIROrigin(start~, end~))
  } else {
    None
  }
}

///|
fn lower_literal_link_token(
  token : @seam.SyntaxToken,
  _context : MarkdownIRLoweringContext,
) -> MarkdownIR? {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(token.kind())
  let origin = origin_from_token(token)
  match kind {
    @syntax.TextToken => Some(lower_inline_text_token(token))
    @syntax.BacktickToken =>
      Some(MarkdownIR::text(token.text().to_owned(), origin))
    @syntax.NewlineToken => Some(MarkdownIR::soft_break(origin))
    // This helper is used exclusively for the parser-confirmed
    // LiteralLinkDisposition envelope.  Its recovery tokens spell literal
    // Markdown, unlike recovery elsewhere in the document.
    @syntax.ErrorToken | @syntax.ErrorNode =>
      Some(MarkdownIR::text(token.text().to_owned(), origin))
    _ => delimiter_text(kind).map(text => MarkdownIR::text(text, origin))
  }
}

///|
/// Inspect only an already-lowered inline subtree. The explicit stack keeps
/// this bounded by the subtree's MarkdownIR nodes without recursive CST or
/// source traversal.
fn markdown_ir_contains_link(node : MarkdownIR) -> Bool {
  let pending : Array[MarkdownIR] = [node]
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
/// joining it to its contiguous label prefix. Both direct and deferred local
/// lowering use this rule so nested-link precedence cannot drift.
fn hide_nested_link_opener(atoms : Array[MarkdownIR]) -> Array[MarkdownIR] {
  match atoms {
    [first, second, ..] =>
      match (first.node, second.node) {
        (Text("["), Text(prefix)) if first.origin().end() ==
          second.origin().start() => {
          atoms[0] = MarkdownIR::text(
            "[" + prefix,
            MarkdownIROrigin(
              start=first.origin().start(),
              end=second.origin().end(),
            ),
          )
          ignore(atoms.remove(1))
        }
        _ => ()
      }
    _ => ()
  }
  atoms
}

///|
fn lower_literal_link_node_atoms(
  node : @seam.SyntaxNode,
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  let atoms : Array[MarkdownIR] = []
  let mut contains_nested_link = false
  let mut preceding_text_ends_escaped = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        if preceding_text_ends_escaped &&
          (
            kind == @syntax.BacktickToken ||
            (kind == @syntax.TextToken && token.text() == ">")
          ) {
          // The lexer may split an escaped inline delimiter from the
          // preceding @syntax.TextToken. Reuse the normal inline recovery path so the
          // escape is removed while the merged origin still covers both
          // source tokens.
          append_escaped_inline_delimiter_ir(
            atoms,
            token.text().to_owned(),
            origin_from_token(token),
            true,
          )
          preceding_text_ends_escaped = false
        } else {
          match lower_literal_link_token(token, context) {
            Some(atom) => atoms.push(atom)
            None => ()
          }
          preceding_text_ends_escaped = if kind == @syntax.TextToken {
            @line_metrics.text_ends_with_odd_backslashes(token.text())
          } else {
            false
          }
        }
      }
      @seam.SyntaxElement::Node(child_node) => {
        preceding_text_ends_escaped = false
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          child_node.kind(),
        )
        if kind == @syntax.LinkNode {
          for
            atom in lower_link_node_atoms_with_diags(child_node, None, context) {
            if markdown_ir_contains_link(atom) {
              contains_nested_link = true
            }
            // A nested candidate in a LiteralLinkDisposition envelope is
            // literal source, but preserve every already-typed non-recovery
            // atom (notably inline HTML and any nested image/link result).
            match atom.node {
              Raw(value, _) | Recovered(value, _) =>
                atoms.push(MarkdownIR::text(value, atom.origin()))
              _ => atoms.push(atom)
            }
          }
        } else if kind == @syntax.ErrorNode {
          // See lower_literal_link_token: only this literal @syntax.LinkNode fallback
          // has authority to turn parser recovery into visible text.
          atoms.push(
            MarkdownIR::text(child_node.text(), origin_from_node(child_node)),
          )
        } else {
          let atom = lower_inline_node_with_diags(child_node, None, context)
          if markdown_ir_contains_link(atom) {
            contains_nested_link = true
          }
          atoms.push(atom)
        }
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
  let mut saw_label_closer = false
  let mut saw_post_label_text = false
  let mut saw_structural_suffix = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        if !saw_label_closer {
          if kind == @syntax.RightBracketToken {
            saw_label_closer = true
          }
        } else {
          match kind {
            @syntax.LeftParenToken | @syntax.LeftBracketToken =>
              saw_structural_suffix = true
            @syntax.TextToken => saw_post_label_text = true
            _ => ()
          }
        }
      }
      @seam.SyntaxElement::Node(_) => ()
    }
  }
  saw_label_closer && saw_post_label_text && !saw_structural_suffix
}

///|
fn lower_link_node_atoms_with_diags(
  node : @seam.SyntaxNode,
  newline_text : String?,
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  if is_literal_link_node_envelope(node) {
    return lower_literal_link_node_atoms(node, context)
  }
  let display : Array[MarkdownIR] = []
  let destination_buf = StringBuilder::StringBuilder()
  let destination_origins : Array[MarkdownIROrigin] = []
  let mut label_start : Int32? = None
  let mut label_end : Int32? = None
  let mut url_depth = 0
  let mut past_bracket = false
  let mut target_start : Int32? = None
  let mut target_end : Int32? = None
  let mut in_angle_destination = false
  let mut reference_label_start : Int32? = None
  let mut reference_label_end : Int32? = None
  let mut preceding_text_ends_escaped = false
  let mut previous_was_escaped_backtick = false
  let mut previous_was_literal_emphasis_marker = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.LeftBracketToken if !past_bracket && url_depth == 0 => {
            label_start = Some(origin_from_token(token).end())
            previous_was_literal_emphasis_marker = false
          }
          @syntax.RightBracketToken if !past_bracket && url_depth == 0 => {
            label_end = Some(origin_from_token(token).start())
            past_bracket = true
            previous_was_literal_emphasis_marker = false
          }
          @syntax.LeftBracketToken if past_bracket && url_depth == 0 =>
            reference_label_start = Some(origin_from_token(token).end())
          @syntax.RightBracketToken if past_bracket &&
            url_depth == 0 &&
            reference_label_start is Some(_) =>
            reference_label_end = Some(origin_from_token(token).start())
          @syntax.LeftParenToken if past_bracket && url_depth == 0 => {
            url_depth = 1
            target_start = Some(origin_from_token(token).end())
            in_angle_destination = false
          }
          @syntax.LeftParenToken if past_bracket && in_angle_destination => {
            destination_buf.write_stringview(token.text())
            destination_origins.push(origin_from_token(token))
          }
          @syntax.LeftParenToken if past_bracket => {
            url_depth = url_depth + 1
            destination_buf.write_stringview(token.text())
            destination_origins.push(origin_from_token(token))
          }
          @syntax.RightParenToken if url_depth > 1 || in_angle_destination => {
            url_depth = url_depth - 1
            if in_angle_destination {
              url_depth = url_depth + 1
            }
            destination_buf.write_stringview(token.text())
            destination_origins.push(origin_from_token(token))
          }
          @syntax.RightParenToken if url_depth == 1 => {
            url_depth = 0
            target_end = Some(origin_from_token(token).start())
          }
          @syntax.TextToken if url_depth > 0 => {
            let origin = origin_from_token(token)
            if target_start == Some(origin.start()) &&
              token.text().has_prefix("<") {
              in_angle_destination = true
            }
            destination_buf.write_stringview(token.text())
            destination_origins.push(origin)
            if in_angle_destination && token.text().has_suffix(">") {
              in_angle_destination = false
            }
          }
          _ if url_depth > 0 => {
            destination_buf.write_stringview(token.text())
            destination_origins.push(origin_from_token(token))
          }
          @syntax.TextToken if !past_bracket => {
            let origin = origin_from_token(token)
            let text = @unicode.strip_backslash_escapes(token.text().to_owned())
            let literal_marker = is_literal_emphasis_marker_text(
              token.text().to_owned(),
            )
            if previous_was_escaped_backtick ||
              previous_was_literal_emphasis_marker ||
              literal_marker {
              append_inline_text_ir(display, text, origin)
            } else {
              display.push(MarkdownIR::text(text, origin))
            }
            preceding_text_ends_escaped = @line_metrics.text_ends_with_odd_backslashes(
              token.text().to_owned(),
            )
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = literal_marker
          }
          @syntax.BacktickToken if !past_bracket => {
            let origin = origin_from_token(token)
            let escaped = preceding_text_ends_escaped
            if escaped {
              append_escaped_inline_delimiter_ir(
                display,
                token.text().to_owned(),
                origin,
                true,
              )
            } else {
              display.push(MarkdownIR::text(token.text().to_owned(), origin))
            }
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = escaped
            previous_was_literal_emphasis_marker = false
          }
          @syntax.ErrorToken | @syntax.ErrorNode if !past_bracket => {
            let origin = origin_from_token(token)
            display.push(
              MarkdownIR::raw(
                context.source_id,
                token.text().to_owned(),
                origin,
                (context.diagnostics_in_origin)(origin),
              ),
            )
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
          }
          _ => {
            preceding_text_ends_escaped = false
            previous_was_escaped_backtick = false
            previous_was_literal_emphasis_marker = false
          }
        }
      }
      @seam.SyntaxElement::Node(child_node) => {
        if !past_bracket && url_depth == 0 {
          let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
            child_node.kind(),
          )
          if child_kind == @syntax.LinkNode {
            for
              atom in lower_link_node_atoms_with_diags(
                child_node, newline_text, context,
              ) {
              display.push(atom)
            }
          } else {
            display.push(
              lower_inline_node_with_diags(child_node, newline_text, context),
            )
          }
        }
        preceding_text_ends_escaped = false
        previous_was_escaped_backtick = false
        previous_was_literal_emphasis_marker = false
      }
    }
  }
  let normalized_display = finalize_inline_reference_children(display, context)
  let label_origin = match (label_start, label_end) {
    (Some(start), Some(end)) if start <= end =>
      contiguous_label_origin(normalized_display, start, end)
    _ => None
  }
  match (target_start, target_end) {
    (Some(start), Some(end)) if start <= end =>
      match parse_inline_link_target(context.source[start:end].to_owned()) {
        Some(target) =>
          [
            MarkdownIR::link_with_target_metadata(
              normalized_display,
              target.destination,
              target.title,
              LinkReferenceForm::InlineLinkForm,
              origin_from_node(node),
              label_origin,
              None,
              Some(
                MarkdownIROrigin(
                  start=start + target.destination_start,
                  end=start + target.destination_end,
                ),
              ),
              match (target.title_start, target.title_end) {
                (Some(title_start), Some(title_end)) =>
                  Some(
                    MarkdownIROrigin(
                      start=start + title_start,
                      end=start + title_end,
                    ),
                  )
                _ => None
              },
              Some(MarkdownIROrigin(start~, end~)),
            ),
          ]
        None => lower_literal_link_node_atoms(node, context)
      }
    _ => {
      let reference_candidate = match
        (label_start, label_end, reference_label_start, reference_label_end) {
        (
          Some(label_start),
          Some(label_end),
          Some(reference_start),
          Some(reference_end),
        ) if label_start <= label_end && reference_start <= reference_end => {
          let collapsed = reference_start == reference_end
          let lookup_start = if collapsed {
            label_start
          } else {
            reference_start
          }
          let lookup_end = if collapsed { label_end } else { reference_end }
          Some(
            (
              MarkdownIROrigin(start=lookup_start, end=lookup_end),
              if collapsed {
                LinkReferenceForm::CollapsedReferenceLinkForm
              } else {
                LinkReferenceForm::FullReferenceLinkForm
              },
              Some(MarkdownIROrigin(start=reference_start, end=reference_end)),
            ),
          )
        }
        (Some(label_start), Some(label_end), None, None) if label_start <=
          label_end =>
          Some(
            (
              MarkdownIROrigin(start=label_start, end=label_end),
              LinkReferenceForm::ShortcutReferenceLinkForm,
              None,
            ),
          )
        _ => None
      }
      match reference_candidate {
        Some((lookup_origin, form, reference_label_origin)) =>
          match context.deferred_reference_candidates {
            Some(candidates) =>
              [
                register_local_reference_candidate(
                  candidates,
                  bounded_link_reference_label(context, lookup_origin),
                  normalized_display,
                  lower_literal_link_node_atoms(node, context),
                  form,
                  origin_from_node(node),
                  label_origin,
                  reference_label_origin,
                ),
              ]
            None =>
              match
                lookup_bounded_link_reference_definition(context, lookup_origin) {
                Some(definition) =>
                  [
                    MarkdownIR::link_with_metadata(
                      normalized_display,
                      definition.destination_value,
                      definition.title_value,
                      form,
                      origin_from_node(node),
                      label_origin,
                      reference_label_origin,
                      Some(definition.destination_value_origin),
                      definition.title_value_origin,
                    ),
                  ]
                None => lower_literal_link_node_atoms(node, context)
              }
          }
        None => lower_literal_link_node_atoms(node, context)
      }
    }
  }
}

///|
fn emphasis_content_origin_from_boundaries(
  node : @seam.SyntaxNode,
  boundary_width : Int32,
) -> MarkdownIROrigin? {
  let boundaries : Array[MarkdownIROrigin] = []
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        if kind == @syntax.EmphasisDelimiterToken {
          boundaries.push(origin_from_token(token))
        }
      }
      @seam.SyntaxElement::Node(_) => ()
    }
  }
  guard boundary_width > 0 && boundaries.length() == boundary_width * 2 else {
    return None
  }
  Some(
    MarkdownIROrigin(
      start=boundaries[boundary_width - 1].end(),
      end=boundaries[boundary_width].start(),
    ),
  )
}

///|
fn lower_inline_node_with_diags(
  node : @seam.SyntaxNode,
  newline_text : String?,
  context : MarkdownIRLoweringContext,
) -> MarkdownIR {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    @syntax.BoldNode => {
      let children = lower_inline_children_skip_with_diags(
        node,
        Some(@syntax.EmphasisDelimiterToken),
        newline_text,
        context,
      )
      MarkdownIR::bold(
        children,
        origin_from_node(node),
        emphasis_content_origin_from_boundaries(node, 2),
      )
    }
    @syntax.ItalicNode => {
      let children = lower_inline_children_skip_with_diags(
        node,
        Some(@syntax.EmphasisDelimiterToken),
        newline_text,
        context,
      )
      MarkdownIR::italic(
        children,
        origin_from_node(node),
        emphasis_content_origin_from_boundaries(node, 1),
      )
    }
    @syntax.InlineCodeNode => {
      let (value, content_origin) = lower_code_span_with_source(
        node,
        Some(context.source),
      )
      MarkdownIR::inline_code(value, origin_from_node(node), content_origin)
    }
    @syntax.UriAutolinkNode
    | @syntax.EmailAutolinkNode
    | @syntax.InlineHtmlNode =>
      lower_typed_inline_angle_node(node, context.source)
    @syntax.TaskListMarkerNode =>
      MarkdownIR::text(node.text(), origin_from_node(node))
    @syntax.ReferenceLinkOpenerNode =>
      MarkdownIR::reference_link_opener(origin_from_node(node))
    @syntax.LinkNode =>
      lower_link_node_atoms_with_diags(node, newline_text, context)[0]
    @syntax.ErrorNode => {
      let origin = origin_from_node(node)
      MarkdownIR::recovered(
        context.source_id,
        source_slice(context.source, origin),
        origin,
        (context.diagnostics_in_origin)(origin),
      )
    }
    _ =>
      MarkdownIR::unsupported(
        "unsupported inline node: " + kind.to_string(),
        origin_from_node(node),
      )
  }
}

///|
fn is_setext_heading(node : @seam.SyntaxNode) -> Bool {
  node.token_of_kind(@syntax.SetextHeadingUnderlineToken.to_raw()) is Some(_)
}

///|
/// Trim leading and trailing whitespace from setext heading inline children.
/// CommonMark spec: leading indentation (up to 3 spaces) and trailing
/// whitespace on content lines are not part of the heading's text content.
/// Also adjusts each child's origin so that position-aware consumers (mdast,
/// content-origin) receive ranges that match the trimmed text value.
fn trim_setext_heading_children(
  children : Array[MarkdownIR],
) -> Array[MarkdownIR] {
  let len = children.length()
  if len == 0 {
    return children
  }
  children.mapi((i, child) => {
    match child.node {
      Text(value) => {
        let mut trimmed = value
        let mut origin = child.origin()
        // Trim leading whitespace on first child
        if i == 0 {
          let trimmed_view = value.trim_start(chars=" \t"[:])
          let removed = value.length() - trimmed_view.length()
          if removed > 0 {
            trimmed = trimmed_view.to_owned()
            origin = MarkdownIROrigin(
              start=origin.start() + removed,
              end=origin.end(),
            )
          }
        }
        // Trim trailing whitespace on last child
        if i == len - 1 {
          let trimmed_view = trimmed.trim_end(chars=" \t"[:])
          let removed = trimmed.length() - trimmed_view.length()
          if removed > 0 {
            trimmed = trimmed_view.to_owned()
            origin = MarkdownIROrigin(
              start=origin.start(),
              end=origin.end() - removed,
            )
          }
        }
        if trimmed.length() != value.length() {
          MarkdownIR::text(trimmed, origin)
        } else {
          child
        }
      }
      _ => child
    }
  })
}

///|
fn heading_depth_from_marker(node : @seam.CstNode) -> Int32? {
  match node.token_of_kind(@syntax.AtxHeadingMarkerToken.to_raw()) {
    Some(marker) => {
      let text = marker.text().to_owned()
      let marker_start = @line_metrics.skip_leading_spaces(text, 0)
      let n = @line_metrics.count_hashes(text, marker_start)
      // @line_metrics.count_hashes caps at 6, so n <= 6 is guaranteed.
      if n >= 1 {
        Some(n)
      } else {
        None
      }
    }
    None =>
      match node.token_of_kind(@syntax.SetextHeadingUnderlineToken.to_raw()) {
        Some(underline) =>
          @line_metrics.parse_setext_underline_depth(underline.text())
        None => None
      }
  }
}

///|
// Complete a source-normalized paragraph in one place.
fn complete_paragraph(
  node : @seam.SyntaxNode,
  children : Array[MarkdownIR],
  context : MarkdownIRLoweringContext,
) -> MarkdownIR {
  let content_origin = span_origin_of_children(children)
  let origin = if node.kind() == @syntax.ListItemNode.to_raw() {
    list_item_paragraph_origin(node, content_origin)
  } else {
    origin_from_node(node)
  }
  MarkdownIR::paragraph(
    finalize_inline_reference_children(children, context),
    origin,
    content_origin,
  )
}

///|
fn lower_paragraph_with_newline_and_diags(
  node : @seam.SyntaxNode,
  newline_text : String,
  context : MarkdownIRLoweringContext,
  trim_start~ : Bool = false,
) -> MarkdownIR {
  let children = normalize_paragraph_boundary_spaces(
    collect_inline_children(
      node,
      GeneralInlineChildren(None, Some(newline_text)),
      context,
    ),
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
fn lower_container_child_with_diags(
  child : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  paragraph_newline_text : String,
  context : MarkdownIRLoweringContext,
  trim_paragraph_start~ : Bool = false,
) -> MarkdownIR? {
  let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
    child.kind(),
  )
  match child_kind {
    @syntax.ParagraphNode =>
      Some(
        lower_paragraph_with_newline_and_diags(
          child,
          paragraph_newline_text,
          context,
          trim_start=trim_paragraph_start,
        ),
      )
    @syntax.HeadingNode
    | @syntax.BlockQuoteNode
    | @syntax.UnorderedListNode
    | @syntax.OrderedListNode
    | @syntax.CodeBlockNode
    | @syntax.HtmlBlockNode
    | @syntax.ThematicBreakNode => Some(recurse(child))
    @syntax.ErrorNode => {
      let origin = origin_from_node(child)
      Some(
        MarkdownIR::recovered(
          context.source_id,
          source_slice(context.source, origin),
          origin,
          (context.diagnostics_in_origin)(origin),
        ),
      )
    }
    _ => None
  }
}

///|
fn list_marker_from_node(
  node : @seam.SyntaxNode,
) -> @token.UnorderedListMarker? {
  match node.token_of_kind(@syntax.ListMarkerToken.to_raw()) {
    Some(marker) =>
      @token.UnorderedListMarker::from_text(marker.text().to_owned())
    None => None
  }
}

///|
fn ordered_list_marker_from_node(
  node : @seam.SyntaxNode,
) -> @token.OrderedListMarker? {
  match node.token_of_kind(@syntax.OrderedListMarkerToken.to_raw()) {
    Some(marker) =>
      @token.OrderedListMarker::from_text(marker.text().to_owned())
    None => None
  }
}

///|
fn ordered_list_marker_from_ir(ir : MarkdownIR) -> @token.OrderedListMarker? {
  match ir.node {
    OrderedListItem(_, _, _, marker, _) => marker
    _ => None
  }
}

///|
fn task_from_list_item_node(
  node : @seam.SyntaxNode,
  allow_prefixed~ : Bool,
  extensions : MarkdownExtensions,
) -> MarkdownIRTask? {
  guard extensions.has_task_list() else { return None }
  let task_kind = @seam.ToRawKind::to_raw(@syntax.TaskListMarkerNode)
  let marker = match node.child_of_kind(task_kind) {
    Some(marker) => Some(marker)
    None if allow_prefixed =>
      match
        node
        .children()
        .iter()
        .find_first(child => {
          @seam.FromRawKind::from_raw(child.kind()) !=
          @syntax.LinkReferenceDefinitionNode
        }) {
        Some(first_block) if @seam.FromRawKind::from_raw(first_block.kind()) ==
          @syntax.ParagraphNode => first_block.child_of_kind(task_kind)
        _ => None
      }
    None => None
  }
  match marker {
    Some(marker) =>
      match marker.text().trim_start(chars=" "[:]) {
        ['[', 'x' | 'X', ']'] =>
          Some(
            MarkdownIRTask(checked=true, marker_origin=origin_from_node(marker)),
          )
        ['[', ' ' | '\t', ']'] =>
          Some(
            MarkdownIRTask(
              checked=false,
              marker_origin=origin_from_node(marker),
            ),
          )
        _ => None
      }
    None => None
  }
}

///|
fn list_item_paragraph_origin(
  node : @seam.SyntaxNode,
  content_origin : MarkdownIROrigin?,
) -> MarkdownIROrigin {
  match content_origin {
    Some(origin) => origin
    None =>
      match node.token_of_kind(@syntax.ListMarkerToken.to_raw()) {
        Some(marker) => zero_width_origin_at(marker.end())
        None =>
          match node.token_of_kind(@syntax.OrderedListMarkerToken.to_raw()) {
            Some(marker) => zero_width_origin_at(marker.end())
            None => zero_width_origin_at(node.end())
          }
      }
  }
}

///|
fn trim_container_inline_start(
  children : Array[MarkdownIR],
) -> Array[MarkdownIR] {
  match children {
    [{ node: Text(value), origin, }, ..] => {
      let trimmed_value = value.trim_start(chars=" \t"[:])
      let removed = value.length() - trimmed_value.length()
      if removed == 0 {
        children
      } else {
        children.mapi((index, child) => {
          if index == 0 {
            MarkdownIR::text(
              trimmed_value.to_owned(),
              MarkdownIROrigin(start=origin.start() + removed, end=origin.end()),
            )
          } else {
            child
          }
        })
      }
    }
    _ => children
  }
}

///|
fn append_list_item_flow_block_children(
  node : @seam.SyntaxNode,
  children : Array[MarkdownIR],
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  context : MarkdownIRLoweringContext,
) -> Unit {
  for child in node.children() {
    let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
      child.kind(),
    )
    match child_kind {
      @syntax.ParagraphNode =>
        children.push(
          lower_paragraph_with_newline_and_diags(
            child,
            "\n",
            context,
            trim_start=true,
          ),
        )
      @syntax.HeadingNode
      | @syntax.UnorderedListNode
      | @syntax.OrderedListNode
      | @syntax.HtmlBlockNode
      | @syntax.ThematicBreakNode
      | @syntax.CodeBlockNode
      | @syntax.BlockQuoteNode => children.push(recurse(child))
      _ => ()
    }
  }
}

///|
fn markdown_ir_has_non_blank_inline_content(ir : MarkdownIR) -> Bool {
  match ir.node {
    Text(text) => @line_metrics.has_non_blank_inline_content(text)
    SoftBreak(_) => false
    _ => true
  }
}

///|
fn remove_task_marker_line_break(
  node : @seam.SyntaxNode,
  children : Array[MarkdownIR],
  extensions : MarkdownExtensions,
) -> Array[MarkdownIR] {
  guard task_from_list_item_node(node, allow_prefixed=false, extensions)
    is Some(_) else {
    return children
  }
  match children {
    [{ node: SoftBreak(_), .. }, .. rest] => rest.to_owned()
    _ => children
  }
}

///|
fn remove_selected_task_marker(
  children : Array[MarkdownIR],
  task : MarkdownIRTask?,
) -> Array[MarkdownIR] {
  guard task is Some(task) else { return children }
  let prefixed = children
    .iter()
    .any(child => {
      match child.node {
        Paragraph([first, ..], _) => first.origin() == task.marker_origin()
        _ => false
      }
    })
  let retained_children = children.map(child => {
    match child.node {
      Paragraph([{ node: Text(_), origin, }, .. rest], _) if origin ==
        task.marker_origin() => {
        let retained = trim_container_inline_start(rest.to_owned())
        MarkdownIR::paragraph(
          retained,
          child.origin(),
          span_origin_of_children(retained),
        )
      }
      _ => child
    }
  })
  if prefixed {
    match retained_children {
      [{ node: Paragraph([], _), .. }, .. rest] => rest.to_owned()
      _ => retained_children
    }
  } else {
    retained_children
  }
}

///|
fn lower_list_item_flow_children_with_diags(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  context : MarkdownIRLoweringContext,
) -> (Array[MarkdownIR], MarkdownIROrigin?) {
  let collected_inline_children = normalize_paragraph_boundary_spaces(
    remove_task_marker_line_break(
      node,
      collect_inline_children(node, DirectListItemChildren, context),
      context.extensions,
    ),
  )
  let inline_children = trim_container_inline_start(
    retain_direct_list_item_inline_children(
      collected_inline_children, markdown_ir_has_non_blank_inline_content,
    ),
  )
  let paragraph = complete_paragraph(node, inline_children, context)
  let children = [paragraph]
  append_list_item_flow_block_children(node, children, recurse, context)
  (children, paragraph.content_origin())
}

///|
fn commonmark_info_string_language(info : StringView) -> String {
  match info.to_owned().replace(old="\t", new=" ").split(" ").nth(0) {
    Some(word) => word.to_owned()
    None => ""
  }
}

///|
fn code_block_info(node : @seam.SyntaxNode) -> String {
  if code_block_is_indented_form(node) {
    return ""
  }
  match node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) {
    Some(fence_token) => {
      let text = fence_token.text().to_owned()
      let i = count_leading_fence_characters(text)
      if i < text.length() {
        commonmark_info_string_language(
          decode_markdown_info_string_entities(text[i:].to_owned()).trim(
            chars=" \t"[:],
          ),
        )
      } else {
        ""
      }
    }
    None => ""
  }
}

///|
fn count_leading_fence_characters(text : String) -> Int32 {
  match text.get_char(0) {
    None => 0
    Some(fence_character) => {
      let mut count = 0
      while count < text.length() {
        match text.get_char(count) {
          Some(ch) if ch == fence_character => count = count + 1
          _ => break
        }
      }
      count
    }
  }
}

///|
fn trim_commonmark_leading_indent_spaces(value : String) -> (String, Int32) {
  // CommonMark permits up to three literal spaces of block indentation before
  // paragraph/setext heading content. Tabs and four-space indented-code
  // semantics are parser concerns and intentionally stay outside this Slice A
  // MarkdownIR normalization.
  let count = for ch in value; count = 0 {
    match ch {
      ' ' if count < 3 => continue count + 1
      _ => break count
    }
  } nobreak {
    count
  }
  if count == 0 {
    (value, 0)
  } else {
    (value[count:].to_owned(), count)
  }
}

///|
fn trim_commonmark_trailing_spaces(value : String) -> (String, Int32) {
  // Setext heading content excludes trailing literal spaces before the newline.
  // Keep this ASCII-space-only so tab handling remains with the later full
  // indentation semantics slice.
  let count = for pos = value.length() - 1, count = 0 {
    guard pos >= 0 else { break count }
    match value.get_char(pos) {
      Some(' ') => continue pos - 1, count + 1
      _ => break count
    }
  }
  if count == 0 {
    (value, 0)
  } else {
    (value[:value.length() - count].to_owned(), count)
  }
}

///|
fn normalize_paragraph_boundary_spaces(
  children : Array[MarkdownIR],
) -> Array[MarkdownIR] {
  let len = children.length()
  if len == 0 {
    return children
  }
  children.mapi((index, child) => {
    match child.node {
      Text(value) => {
        let (trimmed, origin) = if index == 0 {
          let (leading_trimmed, cut) = trim_commonmark_leading_indent_spaces(
            value,
          )
          if cut > 0 {
            (
              leading_trimmed,
              MarkdownIROrigin(
                start=child.origin().start() + cut,
                end=child.origin().end(),
              ),
            )
          } else {
            (value, child.origin())
          }
        } else {
          (value, child.origin())
        }
        let (trimmed, origin) = if index == len - 1 {
          let (trailing_trimmed, cut) = trim_commonmark_trailing_spaces(trimmed)
          if cut > 0 {
            (
              trailing_trimmed,
              MarkdownIROrigin(start=origin.start(), end=origin.end() - cut),
            )
          } else {
            (trimmed, origin)
          }
        } else {
          (trimmed, origin)
        }
        if trimmed.length() == value.length() {
          child
        } else {
          MarkdownIR::text(trimmed, origin)
        }
      }
      _ => child
    }
  })
}

///|
fn trim_trailing_atx_closing_hashes(
  value : String,
  source_text : String,
  source_offset : Int32,
  origin_end : Int32,
) -> (String, Int32) {
  let hash_count = for pos = value.length() - 1, count = 0 {
    guard pos >= 0 else { break count }
    match value.get_char(pos) {
      Some('#') => continue pos - 1, count + 1
      _ => break count
    }
  }
  guard hash_count > 0 else { return (value, 0) }
  let before_hash_pos = value.length() - hash_count
  let space_count = for pos = before_hash_pos - 1, count = 0 {
    guard pos >= 0 else { break count }
    match value.get_char(pos) {
      Some(' ') | Some('\t') => continue pos - 1, count + 1
      _ => break count
    }
  }
  guard origin_end >= source_offset else { return (value, 0) }
  let raw_end = origin_end - source_offset
  let raw_hash_count = for pos = raw_end - 1, count = 0 {
    guard pos >= 0 else { break count }
    match source_text.get_char(pos) {
      Some('#') => continue pos - 1, count + 1
      _ => break count
    }
  }
  guard raw_hash_count > 0 else { return (value, 0) }
  let raw_hash_start = raw_end - raw_hash_count
  // Escaped trailing hashes are content, not an ATX closing sequence. The raw
  // source still contains the backslash while `value` has already been unescaped.
  guard raw_hash_start > 0 else { return (value, 0) }
  match source_text.get_char(raw_hash_start - 1) {
    Some('\\') => (value, 0)
    Some(' ' | '\t') if before_hash_pos == 0 || space_count > 0 => {
      let cut = hash_count + space_count
      (value[:value.length() - cut].to_owned(), cut)
    }
    _ => (value, 0)
  }
}

///|
fn normalize_heading_leading_whitespace(
  children : Array[MarkdownIR],
  trim_all~ : Bool,
) -> Array[MarkdownIR] {
  if !trim_all {
    return normalize_paragraph_boundary_spaces(children)
  }
  match children {
    [{ node: Text(value), origin, }, ..] => {
      let trimmed_view = value.trim_start(chars=" \t"[:])
      let cut = value.length() - trimmed_view.length()
      if cut == 0 {
        children
      } else {
        children.mapi((index, child) => {
          if index == 0 {
            MarkdownIR::text(
              trimmed_view.to_owned(),
              MarkdownIROrigin(start=origin.start() + cut, end=origin.end()),
            )
          } else {
            child
          }
        })
      }
    }
    _ => children
  }
}

///|
fn normalize_heading_whitespace(
  children : Array[MarkdownIR],
  source_text : String,
  source_offset : Int32,
  trim_all_leading~ : Bool,
  skip_closing_hashes~ : Bool = false,
) -> Array[MarkdownIR] {
  let leading_normalized = normalize_heading_leading_whitespace(
    children,
    trim_all=trim_all_leading,
  )
  match leading_normalized {
    [.., { node: Text(value), origin, }] => {
      let (space_trimmed, space_cut) = trim_commonmark_trailing_spaces(value)
      let trimmed_end = origin.end() - space_cut
      let (trimmed, hash_cut) = if skip_closing_hashes {
        (space_trimmed, 0)
      } else {
        trim_trailing_atx_closing_hashes(
          space_trimmed, source_text, source_offset, trimmed_end,
        )
      }
      let cut = space_cut + hash_cut
      if cut == 0 {
        leading_normalized
      } else {
        let last_index = leading_normalized.length() - 1
        leading_normalized.mapi((index, child) => {
          if index == last_index {
            MarkdownIR::text(
              trimmed,
              MarkdownIROrigin(start=origin.start(), end=origin.end() - cut),
            )
          } else {
            child
          }
        })
      }
    }
    _ => leading_normalized
  }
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
fn html_block_value(node : @seam.SyntaxNode, source : String?) -> String {
  let list_owned = node
    .parent()
    .map_or(false, parent => parent.kind() == @syntax.ListItemNode.to_raw())
  let source = if list_owned {
    match source {
      Some(source) => source
      None => syntax_root(node).text()
    }
  } else {
    ""
  }
  let container_indent = if list_owned {
    let quote_column = node
      .parent()
      .bind(list_item_marker_token)
      .map_or(0, marker => {
        html_quote_content_column_before(source, marker.start())
      })
    nearest_container_content_column(node, source) - quote_column
  } else {
    0
  }
  let buf = StringBuilder::StringBuilder()
  let mut in_html = false
  let elements = node.elements().to_array()
  for index, element in elements {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.IndentationToken if list_owned => {
            if elements.get(index + 1) is Some(@seam.SyntaxElement::Token(next)) &&
              next.kind() == @syntax.BlockQuoteMarkerToken.to_raw() {
              continue
            }
            let container_column = container_indent +
              html_quote_content_column_before(source, token.start())
            let column = @line_metrics.visual_column_at_offset(
              source,
              token.start(),
            )
            buf.write_string(
              @line_metrics.strip_visual_columns(
                token.text().to_owned(),
                column,
                (container_column - column).max(0),
              ),
            )
          }
          @syntax.IndentationToken if !in_html =>
            buf.write_stringview(token.text())
          @syntax.IndentationToken => ()
          @syntax.HtmlBlockOpenToken => {
            in_html = true
            // NB: HtmlBlockOpen text does not include the trailing newline;
            // the lexer emits that separately as a @syntax.NewlineToken.
            buf.write_stringview(token.text())
          }
          // Defensive: the parser guarantees @syntax.HtmlBlockOpenToken is first, so
          // in_html is always true here for well-formed CSTs.
          @syntax.HtmlTextToken | @syntax.TextToken if in_html =>
            buf.write_stringview(token.text())
          // HTML block parsing emits newline runs as @syntax.NewlineToken; @syntax.BlankLineToken
          // remains structural outside code blocks.
          @syntax.NewlineToken if in_html => buf.write_string("\n")
          _ => ()
        }
      }
      _ => ()
    }
  }
  buf.to_string()
}

///|
fn html_block_content_origin(node : @seam.SyntaxNode) -> MarkdownIROrigin? {
  // Unlike code_block_content_origin, include @syntax.HtmlBlockOpenToken: HTML blocks
  // have no close fence, and the opening line is content.
  let content_tokens : Array[@seam.SyntaxToken] = []
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.IndentationToken
          | @syntax.HtmlBlockOpenToken
          | @syntax.HtmlTextToken
          | @syntax.TextToken
          | @syntax.NewlineToken => content_tokens.push(token)
          _ => ()
        }
      }
      _ => ()
    }
  }
  span_token_origins(content_tokens.map(origin_from_token))
}

///|
fn code_block_content_origin(node : @seam.SyntaxNode) -> MarkdownIROrigin? {
  // Indented code content is visually deindented using CommonMark tab stops;
  // that mapping is not necessarily a single source slice. Keep local rewrite
  // targets fenced-only until indented-code rewrites can reindent per line.
  guard !code_block_is_indented_form(node) &&
    node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) is Some(_) else {
    return None
  }
  let mut in_code = false
  let content_tokens : Array[@seam.SyntaxToken] = []
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        match token_kind {
          @syntax.CodeFenceOpenToken => in_code = true
          @syntax.CodeFenceCloseToken => in_code = false
          @syntax.CodeTextToken if in_code => content_tokens.push(token)
          @syntax.IndentationToken => {
            in_code = true
            content_tokens.push(token)
          }
          @syntax.NewlineToken | @syntax.BlankLineToken if in_code =>
            content_tokens.push(token)
          _ => ()
        }
      }
      _ => ()
    }
  }
  let start_offset = if content_tokens.length() > 0 {
    let first_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
      content_tokens[0].kind(),
    )
    if first_kind is @syntax.NewlineToken {
      1
    } else {
      0
    }
  } else {
    0
  }
  let end_offset = if content_tokens.length() > start_offset {
    let last_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
      content_tokens[content_tokens.length() - 1].kind(),
    )
    if last_kind is @syntax.NewlineToken {
      content_tokens.length() - 1
    } else {
      content_tokens.length()
    }
  } else {
    0
  }
  if start_offset < end_offset {
    Some(
      MarkdownIROrigin(
        start=content_tokens[start_offset].start(),
        end=content_tokens[end_offset - 1].end(),
      ),
    )
  } else if content_tokens.length() > start_offset {
    Some(
      MarkdownIROrigin(
        start=content_tokens[start_offset].start(),
        end=content_tokens[start_offset].start(),
      ),
    )
  } else if content_tokens.length() > 0 {
    let last_token = content_tokens[content_tokens.length() - 1]
    Some(MarkdownIROrigin(start=last_token.end(), end=last_token.end()))
  } else {
    match node.token_of_kind(@syntax.CodeFenceOpenToken.to_raw()) {
      Some(fence_token) =>
        Some(MarkdownIROrigin(start=fence_token.end(), end=fence_token.end()))
      None => None
    }
  }
}

///|
fn lower_list_children(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
) -> Array[MarkdownIR] {
  node
  .children()
  .iter()
  .filter_map(child => {
    let child_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
      child.kind(),
    )
    match child_kind {
      @syntax.ListItemNode => Some(recurse(child))
      _ => None
    }
  })
  .collect()
}

///|
fn lower_block_quote_children(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  context : MarkdownIRLoweringContext,
) -> Array[MarkdownIR] {
  node
  .children()
  .iter()
  .filter_map(child => {
    lower_container_child_with_diags(
      child,
      recurse,
      "\n",
      context,
      trim_paragraph_start=true,
    )
  })
  .collect()
}

///|
fn list_node_has_structural_blank_line(node : @seam.SyntaxNode) -> Bool {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  guard kind
    is (@syntax.UnorderedListNode
    | @syntax.OrderedListNode
    | @syntax.ListItemNode) else {
    return false
  }
  let mut previous_was_setext_heading = false
  let mut found_structural_blank = false
  for element in node.elements() {
    match element {
      @seam.SyntaxElement::Node(child) =>
        previous_was_setext_heading = child.token_of_kind(
            @syntax.SetextHeadingUnderlineToken.to_raw(),
          )
          is Some(_)
      @seam.SyntaxElement::Token(token) => {
        let token_kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
          token.kind(),
        )
        if token_kind is @syntax.BlankLineToken {
          // A @syntax.BlankLineToken immediately after a setext heading is the
          // heading's structural line ending, not a loose-list separator.
          if !previous_was_setext_heading {
            found_structural_blank = true
          }
        }
        previous_was_setext_heading = false
      }
    }
  }
  found_structural_blank
}

///|
fn list_spread_from_node(
  node : @seam.SyntaxNode,
  children : Array[MarkdownIR],
) -> Bool {
  list_node_has_structural_blank_line(node) ||
  children.iter().any(child => child.spread() == Some(true))
}

///|
/// Experimental CstFold algebra for the M1 MarkdownIR slice.
///
/// Covers documents, headings, paragraphs, and text. Other Markdown constructs
/// lower to explicit `Unsupported` IR nodes instead of cloned CST token piles.
fn experimental_markdown_ir_fold_node_with_diags(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  context : MarkdownIRLoweringContext,
) -> MarkdownIR {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  match kind {
    @syntax.DocumentNode => {
      let children : Array[MarkdownIR] = node
        .children()
        .iter()
        .filter_map(child => {
          lower_container_child_with_diags(child, recurse, "\n", context)
        })
        .collect()
      MarkdownIR::document(children, origin_from_node(node))
    }
    @syntax.HeadingNode => {
      let setext = is_setext_heading(node)
      let children = normalize_heading_whitespace(
        collect_inline_children(
          node,
          GeneralInlineChildren(None, Some("\n")),
          context,
        ),
        node.text(),
        node.start(),
        trim_all_leading=!setext,
        skip_closing_hashes=setext,
      )
      let content_children = if setext {
        trim_setext_heading_children(children)
      } else {
        children
      }
      match heading_depth_from_marker(node.cst_node()) {
        Some(depth) => {
          let content_origin = span_origin_of_children(content_children)
          MarkdownIR::heading(
            depth,
            finalize_inline_reference_children(content_children, context),
            origin_from_node(node),
            content_origin,
          )
        }
        None =>
          MarkdownIR::unsupported(
            "invalid heading marker",
            origin_from_node(node),
          )
      }
    }
    @syntax.ParagraphNode =>
      lower_paragraph_with_newline_and_diags(node, "\n", context)
    @syntax.BlockQuoteNode =>
      MarkdownIR::block_quote(
        lower_block_quote_children(node, recurse, context),
        origin_from_node(node),
      )
    @syntax.UnorderedListNode => {
      let children = lower_list_children(node, recurse)
      let marker = match children {
        [first, ..] => first.list_marker()
        [] => None
      }
      MarkdownIR::unordered_list(
        children,
        origin_from_node(node),
        spread=list_spread_from_node(node, children),
        marker~,
      )
    }
    @syntax.OrderedListNode => {
      let children = lower_list_children(node, recurse)
      let marker = match children {
        [first, ..] => ordered_list_marker_from_ir(first)
        [] => None
      }
      MarkdownIR::ordered_list(
        children,
        origin_from_node(node),
        spread=list_spread_from_node(node, children),
        marker~,
      )
    }
    @syntax.ListItemNode => {
      let (children, content_origin) = lower_list_item_flow_children_with_diags(
        node, recurse, context,
      )
      let spread = list_node_has_structural_blank_line(node)
      let allow_prefixed_task = match children {
        [{ node: Paragraph(inlines, _), .. }, ..] =>
          !inlines.iter().any(markdown_ir_has_non_blank_inline_content)
        _ => false
      }
      let task = task_from_list_item_node(
        node,
        allow_prefixed=allow_prefixed_task,
        context.extensions,
      )
      let children = remove_selected_task_marker(children, task)
      let content_origin = match children {
        [first, ..] => first.content_origin()
        [] => content_origin
      }
      match ordered_list_marker_from_node(node) {
        Some(marker) =>
          MarkdownIR::ordered_list_item(
            children,
            origin_from_node(node),
            spread~,
            content_origin,
            marker=Some(marker),
            task?,
          )
        None =>
          MarkdownIR::list_item(
            children,
            origin_from_node(node),
            spread~,
            content_origin,
            marker=list_marker_from_node(node),
            task?,
          )
      }
    }
    @syntax.CodeBlockNode =>
      MarkdownIR::code_block(
        code_block_info(node),
        code_block_value_with_source(node, context.source),
        origin_from_node(node),
        code_block_content_origin(node),
      )
    @syntax.HtmlBlockNode =>
      MarkdownIR::html_block(
        html_block_value(node, Some(context.source)),
        origin_from_node(node),
        html_block_content_origin(node),
      )
    @syntax.ThematicBreakNode =>
      MarkdownIR::thematic_break(origin_from_node(node))
    @syntax.ErrorNode => {
      let origin = origin_from_node(node)
      MarkdownIR::recovered(
        context.source_id,
        source_slice(context.source, origin),
        origin,
        (context.diagnostics_in_origin)(origin),
      )
    }
    _ =>
      MarkdownIR::unsupported(
        "unsupported node: " + kind.to_string(),
        origin_from_node(node),
      )
  }
}

///|
fn experimental_markdown_ir_fold_node(
  node : @seam.SyntaxNode,
  recurse : (@seam.SyntaxNode) -> MarkdownIR,
  context : MarkdownIRLoweringContext,
) -> MarkdownIR {
  experimental_markdown_ir_fold_node_with_diags(node, recurse, context)
}

///|
fn diagnostic_primary_overlaps_origin(
  diagnostic : @diagnostic.Diagnostic,
  source_id : @diagnostic.SourceId,
  origin : MarkdownIROrigin,
) -> Bool {
  diagnostic
  .labels()
  .any(label => {
    let span = label.span()
    label.style() == @diagnostic.LabelStyle::Primary &&
    span.source_id() == source_id &&
    ({
      let a_start = span.range().start().value()
      let a_end = span.range().end().value()
      let b_start = origin.start()
      let b_end = origin.end()
      if a_start == a_end && b_start == b_end {
        a_start == b_start
      } else {
        a_start < b_end && b_start < a_end
      }
    })
  })
}

///|
fn diagnostics_in_origin(
  source_id : @diagnostic.SourceId,
  diagnostics : @loom.DiagnosticSet,
  origin : MarkdownIROrigin,
) -> Array[@diagnostic.Diagnostic] {
  diagnostics
  .items()
  .iter()
  .filter(diagnostic => {
    diagnostic_primary_overlaps_origin(diagnostic, source_id, origin)
  })
  .collect()
}

///|
/// Experimental `SyntaxNode -> MarkdownIR` lowering for the M1 slice.
///
/// Built by a direct recursive walk rather than `CstFold` because MarkdownIR
/// stores absolute source origins, and `CstFold` reuses cached results
/// verbatim based on position-independent structural hashes. CommonMark
/// semantics are used unless `extensions` explicitly enables more. Using `CstFold`
/// would return stale origins after position-shifting edits. See
/// `docs/decisions/2026-06-16-markdown-ir-performance-policy.md`.
fn experimental_markdown_ir_from_syntax_core(
  source_id : @diagnostic.SourceId,
  root : @seam.SyntaxNode,
  source : String,
  diagnostics : @loom.DiagnosticSet?,
  extensions : MarkdownExtensions,
) -> MarkdownIR {
  let document_root = syntax_root(root)
  let reference_definitions = collect_link_reference_definitions(document_root)
  let context : MarkdownIRLoweringContext = {
    source_id,
    source,
    reference_definition_lookup: label => reference_definitions.lookup(label),
    diagnostics_in_origin: match diagnostics {
      Some(value) => origin => diagnostics_in_origin(source_id, value, origin)
      None => _ => []
    },
    deferred_reference_candidates: None,
    extensions,
  }
  fn lower(node : @seam.SyntaxNode) -> MarkdownIR {
    match diagnostics {
      Some(_) =>
        experimental_markdown_ir_fold_node_with_diags(node, lower, context)
      None => experimental_markdown_ir_fold_node(node, lower, context)
    }
  }
  finalize_reference_link_openers(
    decode_markdown_ir_text_entities(lower(root), context.source),
  )
}

///|
/// Source-aware lowering from one coherent parser snapshot.
pub fn experimental_markdown_ir_from_syntax_snapshot(
  snapshot : @loom.ParseSnapshot,
  extensions~ : MarkdownExtensions = MarkdownExtensions::none(),
) -> MarkdownIR {
  experimental_markdown_ir_from_syntax_core(
    snapshot.source_id,
    snapshot.syntax,
    snapshot.source,
    Some(snapshot.diagnostics),
    extensions,
  )
}

///|
pub fn experimental_markdown_ir_from_syntax(
  source_id : @diagnostic.SourceId,
  root : @seam.SyntaxNode,
  extensions~ : MarkdownExtensions = MarkdownExtensions::none(),
) -> MarkdownIR {
  experimental_markdown_ir_from_syntax_core(
    source_id,
    root,
    syntax_root(root).text(),
    None,
    extensions,
  )
}

///|
/// Diagnostic-aware direct lowering with CommonMark semantics by default.
///
/// Pass `extensions` to promote supported extension syntax in the returned IR.
pub fn experimental_markdown_ir_from_syntax_with_diagnostics(
  source_id : @diagnostic.SourceId,
  root : @seam.SyntaxNode,
  diagnostics : @loom.DiagnosticSet,
  extensions~ : MarkdownExtensions = MarkdownExtensions::none(),
) -> MarkdownIR {
  experimental_markdown_ir_from_syntax_core(
    source_id,
    root,
    syntax_root(root).text(),
    Some(diagnostics),
    extensions,
  )
}
