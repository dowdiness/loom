///|
/// Shared unordered-list boundary model for the current narrow CommonMark slice.
///
/// The boundary-bearing value is explicit marker metadata, not raw token text:
/// a list can continue only when the next list marker has the same metadata as
/// the opening marker. The full parser may also continue across blank-line runs
/// when the following marker still matches; block reparse intentionally applies
/// the same marker rule inside a stricter single-node replacement window and may
/// decline blank-line/container-widening edits so the normal incremental path can
/// reparse the affected region.
fn current_unordered_list_marker(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
) -> UnorderedListMarker? {
  match ctx.peek() {
    ListMarker => unordered_list_marker_from_text(ctx.current_text().to_owned())
    Indentation(_) =>
      ctx.lookahead(() => {
        ctx.bump(IndentationToken)
        current_unordered_list_marker(ctx)
      })
    _ => None
  }
}

///|
/// Returns true when the current token is a list marker with the same explicit
/// marker metadata as the list's opening marker.
fn list_marker_matches(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : UnorderedListMarker,
) -> Bool {
  current_unordered_list_marker(ctx) == Some(opening_marker)
}

///|
fn current_list_marker_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
) -> Int32? {
  match ctx.peek() {
    Indentation(_) => Some(current_token_leading_indent(ctx))
    ListMarker | OrderedListMarker(_) =>
      @line_metrics.marker_indent_columns_after_optional_indent(
        ctx.current_text().to_owned(),
        0,
      )
    _ => None
  }
}

///|
fn list_marker_matches_at_min_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : UnorderedListMarker,
  min_indent : Int32,
) -> Bool {
  list_marker_matches(ctx, opening_marker) &&
  current_list_marker_indent(ctx).map_or(false, indent => indent >= min_indent)
}

///|
fn first_token_text_cst(node : @seam.CstNode) -> String? {
  for child in node.elements() {
    match child {
      @seam.CstElement::Token(tok) => return Some(tok.text().to_owned())
      @seam.CstElement::Node(sub) =>
        match first_token_text_cst(sub) {
          Some(text) => return Some(text)
          None => ()
        }
    }
  }
  None
}

///|
fn first_token_text(node : @seam.SyntaxNode) -> String? {
  first_token_text_cst(node.cst_node())
}

///|
#warnings("-unused_value")
fn first_unordered_list_marker(node : @seam.SyntaxNode) -> UnorderedListMarker? {
  first_token_text(node).bind(unordered_list_marker_from_text)
}

///|
fn current_ordered_list_marker(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
) -> OrderedListMarker? {
  match ctx.peek() {
    OrderedListMarker(marker) => Some(marker)
    Indentation(_) =>
      ctx.lookahead(() => {
        ctx.bump(IndentationToken)
        current_ordered_list_marker(ctx)
      })
    _ => None
  }
}

///|
/// Returns true when the current token is an ordered-list marker with the same
/// delimiter as the list's opening marker. The item number itself does not
/// split a CommonMark ordered list; only the opening marker supplies `start`.
fn ordered_list_marker_matches(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : OrderedListMarker,
) -> Bool {
  current_ordered_list_marker(ctx).map_or(false, marker => {
    marker.delimiter == opening_marker.delimiter
  })
}

///|
fn ordered_list_marker_matches_at_min_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : OrderedListMarker,
  min_indent : Int32,
) -> Bool {
  ordered_list_marker_matches(ctx, opening_marker) &&
  current_list_marker_indent(ctx).map_or(false, indent => indent >= min_indent)
}

///|
fn blank_line_run_is_followed_by_marker_matching(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  matches_marker : (@loom.SyntaxContext[Token, SyntaxKind]) -> Bool,
) -> Bool {
  guard ctx.peek() is BlankLine else { return false }
  ctx.lookahead(() => {
    while ctx.peek() is BlankLine {
      ctx.bump(BlankLineToken)
    }
    matches_marker(ctx)
  })
}

///|
/// Returns true when a run of blank lines is followed by another list item with
/// the same marker metadata as the list's opening marker.
fn blank_line_run_is_followed_by_matching_list_marker_at_min_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : UnorderedListMarker,
  min_indent : Int32,
) -> Bool {
  blank_line_run_is_followed_by_marker_matching(ctx, ctx => {
    list_marker_matches_at_min_indent(ctx, opening_marker, min_indent) &&
    current_list_marker_indent(ctx).map_or(false, indent => {
      indent <= min_indent + 3
    })
  })
}

///|
fn blank_line_run_is_followed_by_matching_ordered_list_marker_at_min_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : OrderedListMarker,
  min_indent : Int32,
) -> Bool {
  blank_line_run_is_followed_by_marker_matching(ctx, ctx => {
    ordered_list_marker_matches_at_min_indent(ctx, opening_marker, min_indent) &&
    current_list_marker_indent(ctx).map_or(false, indent => {
      indent <= min_indent + 3
    })
  })
}

///|
fn consume_ordered_list_item_separator_at_min_indent(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  opening_marker : OrderedListMarker,
  min_indent : Int32,
) -> Unit {
  if ctx.peek() is Newline {
    ctx.bump(NewlineToken)
  }
  if blank_line_run_is_followed_by_matching_ordered_list_marker_at_min_indent(
      ctx, opening_marker, min_indent,
    ) {
    while ctx.peek() is BlankLine {
      ctx.bump(BlankLineToken)
    }
  }
}
