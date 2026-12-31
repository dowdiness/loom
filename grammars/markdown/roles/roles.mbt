///|
/// Editor-facing roles projected from the Markdown CST.
#derive(Eq, Debug)
pub(all) enum Role {
  HeadingMarker
  HeadingText
  ListMarker
  ListContent
  CodeFenceDelimiter
  CodeFenceContent
  InlineCodeDelimiter
  InlineCodeContent
  EmphasisDelimiter
  EmphasisContent
  LinkText
  LinkDestination
  Punctuation
  Error
}

///|
/// Stable lower-kebab role name used by editor-neutral exports.
fn Role::export_name(self : Role) -> String {
  match self {
    HeadingMarker => "heading-marker"
    HeadingText => "heading-text"
    ListMarker => "list-marker"
    ListContent => "list-content"
    CodeFenceDelimiter => "code-fence-delimiter"
    CodeFenceContent => "code-fence-content"
    InlineCodeDelimiter => "inline-code-delimiter"
    InlineCodeContent => "inline-code-content"
    EmphasisDelimiter => "emphasis-delimiter"
    EmphasisContent => "emphasis-content"
    LinkText => "link-text"
    LinkDestination => "link-destination"
    Punctuation => "punctuation"
    Error => "error"
  }
}

///|
/// A Markdown role assigned to a UTF-16 source span.
#valtype
#derive(Eq, Debug)
struct RoleSpan {
  role : Role
  start : Int32
  end : Int32
}

///|
fn RoleSpan::RoleSpan(role~ : Role, start~ : Int32, end~ : Int32) -> RoleSpan {
  { role, start, end, }
}

///|
pub fn RoleSpan::role(self : RoleSpan) -> Role {
  self.role
}

///|
pub fn RoleSpan::start(self : RoleSpan) -> Int32 {
  self.start
}

///|
pub fn RoleSpan::end(self : RoleSpan) -> Int32 {
  self.end
}

///|
fn role_span_to_json(span : RoleSpan) -> Json {
  {
    "start": (span.start : Int32),
    "end": (span.end : Int32),
    "role": span.role.export_name(),
  }
}

///|
/// Convert typed Markdown role spans to an ordered JSON array.
pub fn export_json(spans : ArrayView[RoleSpan]) -> Json {
  Json::array(spans.map(fn(span) { role_span_to_json(span) }))
}

///|
fn role_for_token(
  parent_kind : @syntax.SyntaxKind,
  token_kind : @syntax.SyntaxKind,
  in_list_item~ : Bool = false,
) -> Role? {
  match (parent_kind, token_kind) {
    (
      @syntax.HeadingNode,
      @syntax.AtxHeadingMarkerToken
      | @syntax.SetextHeadingUnderlineToken,
    ) => Some(HeadingMarker)
    (@syntax.HeadingNode, @syntax.TextToken | @syntax.EscapedDelimiterToken) =>
      Some(HeadingText)
    (
      @syntax.ListItemNode,
      @syntax.ListMarkerToken
      | @syntax.OrderedListMarkerToken,
    ) => Some(ListMarker)
    // Pure CommonMark CST projection: direct ParagraphNode text tokens inside
    // a ListItemNode map to ListContent (GFM task markers are lowered in IR,
    // so `[x]` brackets remain ordinary inline tokens in the CST).
    (@syntax.ParagraphNode, @syntax.TextToken | @syntax.EscapedDelimiterToken) if in_list_item =>
      Some(ListContent)
    (
      @syntax.FencedCodeBlockNode,
      @syntax.CodeFenceOpenToken
      | @syntax.CodeFenceCloseToken,
    ) => Some(CodeFenceDelimiter)
    (@syntax.FencedCodeBlockNode, @syntax.CodeTextToken) =>
      Some(CodeFenceContent)
    (@syntax.InlineCodeNode, @syntax.BacktickToken) => Some(InlineCodeDelimiter)
    (@syntax.InlineCodeNode, _) => Some(InlineCodeContent)
    (@syntax.BoldNode | @syntax.ItalicNode, @syntax.EmphasisDelimiterToken) =>
      Some(EmphasisDelimiter)
    (@syntax.BoldNode | @syntax.ItalicNode, _) => Some(EmphasisContent)
    (
      @syntax.LinkNode,
      @syntax.LeftBracketToken
      | @syntax.RightBracketToken
      | @syntax.LeftParenToken
      | @syntax.RightParenToken,
    ) => Some(Punctuation)
    _ => None
  }
}

///|
fn role_span_for_token(
  parent_kind : @syntax.SyntaxKind,
  token : @seam.SyntaxToken,
  error_context : Bool,
  in_list_item~ : Bool = false,
) -> RoleSpan? {
  let start = token.start()
  let end = token.end()
  guard end > start else { None }
  let token_kind = @syntax.SyntaxKind::from_raw(token.kind())
  let role = if error_context || token_kind == @syntax.ErrorToken {
    Some(Role::Error)
  } else {
    match token_kind {
      @syntax.BlankLineToken
      | @syntax.NewlineToken
      | @syntax.IndentationToken
      | @syntax.EofToken => None
      _ => role_for_token(parent_kind, token_kind, in_list_item~)
    }
  }
  role.map(fn(role) { RoleSpan(role~, start~, end~) })
}

///|
fn link_span(role : Role, token : @seam.SyntaxToken) -> RoleSpan? {
  let start = token.start()
  let end = token.end()
  guard end > start else { None }
  Some(RoleSpan(role~, start~, end~))
}

///|
/// Link phases are driven by ordered direct elements, not reconstructed text.
#derive(Eq)
priv enum LinkPhase {
  Label
  AfterLabel
  Destination
  Complete
}

///|
/// Walk a @syntax.LinkNode with the state needed to distinguish its outer delimiters
/// from balanced parentheses inside the destination.
fn link_role_spans_iter(
  node : @seam.SyntaxNode,
  error_context : Bool,
) -> Iter[RoleSpan] {
  // Direct elements are ordered because the first right bracket, first left
  // parenthesis, and balanced destination parentheses have distinct roles.
  let mut phase = LinkPhase::Label
  let mut depth = 0
  let mut previous_direct_token_kind : @syntax.SyntaxKind? = None
  let spans : Array[RoleSpan] = []
  for element in node.elements() {
    match element {
      Node(child) => {
        for span in role_spans_iter_with_error(child, error_context) {
          spans.push(span)
        }
        previous_direct_token_kind = None
      }
      Token(token) => {
        let kind = @syntax.SyntaxKind::from_raw(token.kind())
        let role = if error_context || kind == @syntax.ErrorToken {
          role_span_for_token(@syntax.LinkNode, token, true)
        } else {
          match phase {
            Label =>
              match kind {
                @syntax.LeftBracketToken | @syntax.RightBracketToken =>
                  role_span_for_token(@syntax.LinkNode, token, false)
                @syntax.BlankLineToken
                | @syntax.NewlineToken
                | @syntax.IndentationToken
                | @syntax.EofToken => None
                _ => link_span(LinkText, token)
              }
            AfterLabel =>
              match kind {
                @syntax.LeftParenToken => {
                  phase = LinkPhase::Destination
                  depth = 1
                  role_span_for_token(@syntax.LinkNode, token, false)
                }
                _ => link_span(LinkDestination, token)
              }
            Destination =>
              match kind {
                @syntax.LeftParenToken => {
                  depth = depth + 1
                  link_span(LinkDestination, token)
                }
                @syntax.RightParenToken if depth > 1 => {
                  depth = depth - 1
                  link_span(LinkDestination, token)
                }
                @syntax.RightParenToken => {
                  phase = LinkPhase::Complete
                  role_span_for_token(@syntax.LinkNode, token, false)
                }
                @syntax.BlankLineToken
                | @syntax.NewlineToken
                | @syntax.IndentationToken
                | @syntax.EofToken => None
                _ => link_span(LinkDestination, token)
              }
            Complete => link_span(Punctuation, token)
          }
        }
        match role {
          Some(span) => {
            let merge_text_destination = span.role == LinkDestination &&
              kind == @syntax.TextToken &&
              previous_direct_token_kind == Some(@syntax.TextToken) &&
              (match spans.last() {
                Some(previous) =>
                  previous.role == LinkDestination && previous.end == span.start
                None => false
              })
            if merge_text_destination {
              let previous = spans[spans.length() - 1]
              spans[spans.length() - 1] = RoleSpan(
                role=LinkDestination,
                start=previous.start,
                end=span.end,
              )
            } else {
              spans.push(span)
            }
          }
          None => ()
        }
        previous_direct_token_kind = Some(kind)
        if phase == LinkPhase::Label && kind == @syntax.RightBracketToken {
          phase = LinkPhase::AfterLabel
        }
      }
    }
  }
  spans.iter()
}

///|
fn role_spans_iter_with_error(
  node : @seam.SyntaxNode,
  error_context : Bool,
  in_list_item~ : Bool = false,
) -> Iter[RoleSpan] {
  let parent_kind = @syntax.SyntaxKind::from_raw(node.kind())
  let current_error = error_context || parent_kind == @syntax.ErrorNode
  let child_in_list_item = parent_kind == @syntax.ListItemNode
  if parent_kind == @syntax.LinkNode {
    link_role_spans_iter(node, current_error)
  } else {
    node
    .elements()
    .flat_map(element => {
      match element {
        Node(child) =>
          role_spans_iter_with_error(
            child,
            current_error,
            in_list_item=child_in_list_item,
          )
        Token(token) =>
          role_span_for_token(parent_kind, token, current_error, in_list_item~)
          .map(Iter::singleton)
          .unwrap_or(Iter::empty())
      }
    })
  }
}

///|
fn role_spans_iter(node : @seam.SyntaxNode) -> Iter[RoleSpan] {
  role_spans_iter_with_error(node, false)
}

///|
/// Make one span of a delimiter that the lexer split into several tokens.
fn coalesce_delimiter_spans(spans : Array[RoleSpan]) -> Array[RoleSpan] {
  let result : Array[RoleSpan] = []
  for span in spans {
    match result.last() {
      Some(previous) if span.role is (EmphasisDelimiter | InlineCodeDelimiter) &&
        previous.role == span.role &&
        previous.end == span.start =>
        result[result.length() - 1] = RoleSpan(
          role=span.role,
          start=previous.start,
          end=span.end,
        )
      _ => result.push(span)
    }
  }
  result
}

///|
/// Project a Markdown syntax tree to ordered editor role spans.
///
/// Spans use the source-backed UTF-16 token ranges. Trivia and synthetic
/// zero-width recovery tokens are omitted; source-backed recovery tokens keep
/// the parser's existing error provenance without consulting diagnostics.
pub fn project(syntax : @seam.SyntaxNode) -> ReadOnlyArray[RoleSpan] {
  ReadOnlyArray::from_array(
    coalesce_delimiter_spans(role_spans_iter(syntax).to_array()),
  )
}
