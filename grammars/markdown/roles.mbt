///|
/// Editor-facing roles for the Markdown CST.
///
/// These roles remain local to the Markdown example while the parser-backed
/// shape is being evaluated against nested inline syntax and links.
#derive(Eq, Debug)
pub(all) enum MarkdownRole {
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
fn MarkdownRole::export_name(self : MarkdownRole) -> String {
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
#derive(Eq, Debug)
pub struct MarkdownRoleSpan {
  priv role : MarkdownRole
  priv start : Int32
  priv end : Int32
}

///|
fn MarkdownRoleSpan::MarkdownRoleSpan(
  role~ : MarkdownRole,
  start~ : Int32,
  end~ : Int32,
) -> MarkdownRoleSpan {
  { role, start, end, }
}

///|
pub fn MarkdownRoleSpan::role(self : MarkdownRoleSpan) -> MarkdownRole {
  self.role
}

///|
pub fn MarkdownRoleSpan::start(self : MarkdownRoleSpan) -> Int32 {
  self.start
}

///|
pub fn MarkdownRoleSpan::end(self : MarkdownRoleSpan) -> Int32 {
  self.end
}

///|
fn markdown_role_span_to_json(span : MarkdownRoleSpan) -> Json {
  {
    "start": (span.start : Int32),
    "end": (span.end : Int32),
    "role": span.role.export_name(),
  }
}

///|
/// Convert typed Markdown role spans to an ordered JSON array.
pub fn export_markdown_role_spans(spans : Array[MarkdownRoleSpan]) -> Json {
  Json::array(spans.map(fn(span) { markdown_role_span_to_json(span) }))
}

///|
fn markdown_role_for_token(
  parent_kind : @syntax.SyntaxKind,
  token_kind : @syntax.SyntaxKind,
) -> MarkdownRole? {
  match (parent_kind, token_kind) {
    (
      @syntax.HeadingNode,
      @syntax.AtxHeadingMarkerToken
      | @syntax.SetextHeadingUnderlineToken,
    ) => Some(HeadingMarker)
    (@syntax.HeadingNode, @syntax.TextToken) => Some(HeadingText)
    (
      @syntax.ListItemNode,
      @syntax.ListMarkerToken
      | @syntax.OrderedListMarkerToken,
    ) => Some(ListMarker)
    (@syntax.ListItemNode, @syntax.TextToken) => Some(ListContent)
    (
      @syntax.CodeBlockNode,
      @syntax.CodeFenceOpenToken
      | @syntax.CodeFenceCloseToken,
    ) => Some(CodeFenceDelimiter)
    (@syntax.CodeBlockNode, @syntax.CodeTextToken) => Some(CodeFenceContent)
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
fn markdown_role_span_for_token(
  parent_kind : @syntax.SyntaxKind,
  token : @seam.SyntaxToken,
  error_context : Bool,
) -> MarkdownRoleSpan? {
  let start = token.start()
  let end = token.end()
  guard end > start else { None }
  let token_kind = @syntax.SyntaxKind::from_raw(token.kind())
  let role = if error_context || token_kind == @syntax.ErrorToken {
    Some(MarkdownRole::Error)
  } else {
    match token_kind {
      @syntax.BlankLineToken
      | @syntax.NewlineToken
      | @syntax.IndentationToken
      | @syntax.EofToken => None
      _ => markdown_role_for_token(parent_kind, token_kind)
    }
  }
  role.map(fn(role) { MarkdownRoleSpan(role~, start~, end~) })
}

///|
fn markdown_link_span(
  role : MarkdownRole,
  token : @seam.SyntaxToken,
) -> MarkdownRoleSpan? {
  let start = token.start()
  let end = token.end()
  guard end > start else { None }
  Some(MarkdownRoleSpan(role~, start~, end~))
}

///|
/// Link phases are driven by ordered direct elements, not reconstructed text.
#derive(Eq)
priv enum MarkdownLinkPhase {
  Label
  AfterLabel
  Destination
  Complete
}

///|
/// Walk a @syntax.LinkNode with the state needed to distinguish its outer delimiters
/// from balanced parentheses inside the destination.
fn markdown_link_role_spans_iter(
  node : @seam.SyntaxNode,
  error_context : Bool,
) -> Iter[MarkdownRoleSpan] {
  // Direct elements are ordered because the first right bracket, first left
  // parenthesis, and balanced destination parentheses have distinct roles.
  let mut phase = MarkdownLinkPhase::Label
  let mut depth = 0
  let mut previous_direct_token_kind : @syntax.SyntaxKind? = None
  let spans : Array[MarkdownRoleSpan] = []
  for element in node.elements() {
    match element {
      Node(child) => {
        for span in markdown_role_spans_iter_with_error(child, error_context) {
          spans.push(span)
        }
        previous_direct_token_kind = None
      }
      Token(token) => {
        let kind = @syntax.SyntaxKind::from_raw(token.kind())
        let role = if error_context || kind == @syntax.ErrorToken {
          markdown_role_span_for_token(@syntax.LinkNode, token, true)
        } else {
          match phase {
            Label =>
              match kind {
                @syntax.LeftBracketToken | @syntax.RightBracketToken =>
                  markdown_role_span_for_token(@syntax.LinkNode, token, false)
                @syntax.BlankLineToken
                | @syntax.NewlineToken
                | @syntax.IndentationToken
                | @syntax.EofToken => None
                _ => markdown_link_span(LinkText, token)
              }
            AfterLabel =>
              match kind {
                @syntax.LeftParenToken => {
                  phase = MarkdownLinkPhase::Destination
                  depth = 1
                  markdown_role_span_for_token(@syntax.LinkNode, token, false)
                }
                _ => markdown_link_span(LinkDestination, token)
              }
            Destination =>
              match kind {
                @syntax.LeftParenToken => {
                  depth = depth + 1
                  markdown_link_span(LinkDestination, token)
                }
                @syntax.RightParenToken if depth > 1 => {
                  depth = depth - 1
                  markdown_link_span(LinkDestination, token)
                }
                @syntax.RightParenToken => {
                  phase = MarkdownLinkPhase::Complete
                  markdown_role_span_for_token(@syntax.LinkNode, token, false)
                }
                @syntax.BlankLineToken
                | @syntax.NewlineToken
                | @syntax.IndentationToken
                | @syntax.EofToken => None
                _ => markdown_link_span(LinkDestination, token)
              }
            Complete => markdown_link_span(Punctuation, token)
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
              spans[spans.length() - 1] = MarkdownRoleSpan(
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
        if phase == MarkdownLinkPhase::Label &&
          kind == @syntax.RightBracketToken {
          phase = MarkdownLinkPhase::AfterLabel
        }
      }
    }
  }
  spans.iter()
}

///|
fn markdown_role_spans_iter_with_error(
  node : @seam.SyntaxNode,
  error_context : Bool,
) -> Iter[MarkdownRoleSpan] {
  let parent_kind = @syntax.SyntaxKind::from_raw(node.kind())
  let current_error = error_context || parent_kind == @syntax.ErrorNode
  if parent_kind == @syntax.LinkNode {
    markdown_link_role_spans_iter(node, current_error)
  } else {
    node
    .elements()
    .flat_map(element => {
      match element {
        Node(child) => markdown_role_spans_iter_with_error(child, current_error)
        Token(token) =>
          markdown_role_span_for_token(parent_kind, token, current_error)
          .map(Iter::singleton)
          .unwrap_or(Iter::empty())
      }
    })
  }
}

///|
fn markdown_role_spans_iter(node : @seam.SyntaxNode) -> Iter[MarkdownRoleSpan] {
  markdown_role_spans_iter_with_error(node, false)
}

///|
fn coalesce_emphasis_delimiter_spans(
  spans : Array[MarkdownRoleSpan],
) -> Array[MarkdownRoleSpan] {
  let result : Array[MarkdownRoleSpan] = []
  for span in spans {
    match result.last() {
      Some(previous) if previous.role == EmphasisDelimiter &&
        span.role == EmphasisDelimiter &&
        previous.end == span.start =>
        result[result.length() - 1] = MarkdownRoleSpan(
          role=EmphasisDelimiter,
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
pub fn project_markdown_roles(
  syntax : @seam.SyntaxNode,
) -> Array[MarkdownRoleSpan] {
  coalesce_emphasis_delimiter_spans(markdown_role_spans_iter(syntax).to_array())
}

///|
pub extend MarkdownRole with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MarkdownRole with Eq::{equal, not_equal}

///|
pub extend MarkdownRoleSpan with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend MarkdownRoleSpan with Eq::{equal, not_equal}
