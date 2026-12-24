///|
/// Opening-marker metadata of a list. It is the single source of every
/// difference between bullet and ordered lists: which markers continue the
/// list, which CST kinds it emits, and which markers interrupt its items.
///
/// The boundary-bearing value is explicit marker metadata, not raw token text:
/// a list can continue only when the next list marker matches the opening
/// marker. The full parser may also continue across blank-line runs when the
/// following marker still matches; block reparse intentionally applies the same
/// marker rule inside a stricter single-node replacement window and may decline
/// blank-line/container-widening edits so the normal incremental path can
/// reparse the affected region.
priv enum ListKind {
  Unordered(@token.UnorderedListMarker)
  Ordered(@token.OrderedListMarker)
}

///|
/// The item number does not split a CommonMark ordered list; only the opening
/// marker supplies `start`, so ordered markers match by delimiter alone.
fn ListKind::continues_with(self : ListKind, next : ListKind) -> Bool {
  match (self, next) {
    (Unordered(opening), Unordered(marker)) => opening == marker
    (Ordered(opening), Ordered(marker)) =>
      opening.delimiter() == marker.delimiter()
    _ => false
  }
}

///|
fn ListKind::node_kind(self : ListKind) -> @syntax.SyntaxKind {
  match self {
    Unordered(_) => @syntax.UnorderedListNode
    Ordered(_) => @syntax.OrderedListNode
  }
}

///|
fn ListKind::marker_token(self : ListKind) -> @syntax.SyntaxKind {
  match self {
    Unordered(_) => @syntax.ListMarkerToken
    Ordered(_) => @syntax.OrderedListMarkerToken
  }
}

///|
/// The kind of list the current line's marker, optionally indented, opens.
fn current_list_kind(ctx : Ctx) -> ListKind? {
  match ctx.peek() {
    ListMarker =>
      @token.UnorderedListMarker::from_text(ctx.current_text().to_owned()).map(marker => {
        Unordered(marker)
      })
    OrderedListMarker(marker) => Some(Ordered(marker))
    Indentation(_) =>
      ctx.lookahead(() => {
        ctx.bump(@syntax.IndentationToken)
        current_list_kind(ctx)
      })
    _ => None
  }
}

///|
/// A marker belongs to a container only within three columns of its content.
fn in_marker_band(indent : Int32?, min_indent : Int32) -> Bool {
  indent is Some(indent) && indent >= min_indent && indent <= min_indent + 3
}

///|
fn current_list_marker_indent(ctx : Ctx) -> Int32? {
  match ctx.peek() {
    Indentation(_) | ListMarker | OrderedListMarker(_) =>
      Some(current_token_leading_indent(ctx))
    _ => None
  }
}

///|
/// True when the current line's marker is another item of the `kind` list.
fn at_list_item(ctx : Ctx, kind : ListKind, min_indent : Int32) -> Bool {
  current_list_kind(ctx) is Some(next) &&
  kind.continues_with(next) &&
  in_marker_band(current_list_marker_indent(ctx), min_indent)
}

///|
/// Consume the separator after a list item, including blank-line separators
/// that keep the following matching marker in the same loose list.
fn consume_list_item_separator(
  ctx : Ctx,
  kind : ListKind,
  min_indent : Int32,
) -> Unit {
  if ctx.peek() is Newline {
    ctx.bump(@syntax.NewlineToken)
  }
  let consume_blank_lines = () => {
    while ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
  }
  if ctx.peek() is BlankLine &&
    ctx.lookahead(() => {
      consume_blank_lines()
      at_list_item(ctx, kind, min_indent)
    }) {
    consume_blank_lines()
  }
}
