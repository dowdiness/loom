///|
/// Transient per-quoted-list cache of the last non-blank line search.
/// Every nested list item that the same line closes asks from the same offset,
/// and the answer depends on the source alone. Kept out of `MarkdownState` so
/// `ReuseMeta` stays strictly immutable.
priv struct QuotedLineCache {
  mut found_line : (Int32, Int32)
}

///|
/// Consume the quote prefix of the next non-blank line, along with any quoted
/// blank lines before it, when its content is indented by `min_indent` columns
/// or more and `accepts` admits it. Tokens may already be consumed when it
/// declines, so run it under `try_consume`.
fn consume_quoted_line_prefix(
  ctx : Ctx,
  min_indent : Int32,
  cache? : QuotedLineCache,
  accepts : (QuoteColumns) -> Bool,
) -> QuoteColumns? {
  let quote = require_quote(ctx)
  let start = ctx.current_range().start.value
  if cache is Some(cache) &&
    cache.found_line is (found_from, indent) &&
    found_from == start &&
    indent < min_indent {
    return None
  }
  let mut found = None
  while quote.consume_prefix(ctx) is Some(columns) {
    if at_blank_line(ctx) {
      consume_blank_line(ctx)
      continue
    }
    if !(ctx.peek() is EOF) {
      found = Some(columns)
    }
    break
  }
  let indent = found.map_or(-1, columns => {
    current_quoted_content_indent(ctx, columns)
  })
  if cache is Some(cache) {
    cache.found_line = (start, indent)
  }
  found.filter(columns => indent >= min_indent && accepts(columns))
}

///|
fn next_list_item_line_is_blank(ctx : Ctx) -> Bool {
  ctx.lookahead(() => {
    consume_newline(ctx)
    current_quote(ctx).map_or(true, quote => {
      quote.consume_prefix(ctx) is Some(_)
    }) &&
    ctx.peek() is BlankLine
  })
}

///|
/// Move to the next non-blank line when it belongs to the item, and return the
/// columns that the line's container starts at.
fn try_consume_list_item_line_prefix(
  ctx : Ctx,
  cache? : QuotedLineCache,
) -> QuoteColumns? {
  let content_indent = require_item(ctx).content
  try_consume(ctx, () => {
    consume_newline(ctx)
    if current_quote(ctx) is Some(_) {
      return consume_quoted_line_prefix(ctx, content_indent, cache?, _ => true)
    }
    while at_blank_line(ctx) {
      consume_blank_line(ctx)
    }
    let columns = QuoteColumns::{ content: 0, marker_end: 0, }
    if starts_source_line(ctx.current_text()) &&
      current_quoted_content_indent(ctx, columns) >= content_indent {
      Some(columns)
    } else {
      None
    }
  })
}

///|
fn parse_list_item_reference_definitions(ctx : Ctx) -> Unit {
  if parse_reference_definitions(ctx) {
    parse_list_item_continuation_text(ctx)
  }
}

///|
/// Parse the item's lines after its opening block: every following line that
/// is indented as far as the item's content starts another block of the item.
fn parse_list_item_flow(ctx : Ctx, cache? : QuotedLineCache) -> Unit {
  let code_indent = require_item(ctx).content + 4
  while try_consume_list_item_line_prefix(ctx, cache?) is Some(columns) {
    if current_quoted_content_indent(ctx, columns) >= code_indent {
      if current_quote(ctx) is Some(_) {
        parse_quoted_indented_code_block(ctx, cache?)
      } else {
        parse_indented_code_block(ctx)
      }
    } else if current_line_is_link_reference_definition(ctx) {
      parse_list_item_reference_definitions(ctx)
    } else if !try_parse_list_item_block(ctx, columns, cache?) {
      parse_list_item_continuation_text(ctx)
    }
  }
}

///|
/// Parse the block that a marker opens on the current line, or nothing at all
/// when the line is text. `columns` locate the line within the item's quote.
/// `first_item_column` is given on the item's own line, where a nested marker
/// has no indentation to measure.
fn try_parse_list_item_block(
  ctx : Ctx,
  columns : QuoteColumns,
  first_item_column? : Int32,
  cache? : QuotedLineCache,
) -> Bool {
  let content_indent = require_item(ctx).content
  // A tab after the quote marker can hold all of the indentation.
  let prefixed = ctx.peek() is Indentation(_)
  let is_quoted = current_quote(ctx) is Some(_)
  match (ctx.peek_ahead(if prefixed { 1 } else { 0 }), is_quoted) {
    (ListMarker | OrderedListMarker(_), true) =>
      parse_quoted_list(ctx, columns, cache?)
    (ListMarker | OrderedListMarker(_), false) =>
      parse_list(
        ctx,
        if first_item_column is Some(_) {
          0
        } else {
          content_indent
        },
        first_item_column?,
      )
    (BlockQuoteMarker, _) => parse_block_quote(ctx, prefixed~)
    (CodeFenceOpen(_, _), true) => parse_quoted_code_block(ctx, prefixed~)
    (CodeFenceOpen(_, _), false) => parse_code_block(ctx, prefixed~)
    (HtmlBlockOpen(_), _) => parse_html_block(ctx, prefixed~)
    (HeadingMarker(_), _) => parse_heading(ctx, prefixed~)
    (ThematicBreak, _) => parse_thematic_break(ctx, prefixed~)
    _ => return false
  }
  true
}
