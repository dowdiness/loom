///|
/// The container a list item's blocks live in, measured once at its marker.
priv struct ListItemFlowContext {
  content_indent : Int32
  enclosing : ItemIndents?
  marker_end_column : Int32
  quote_context : BlockQuoteLineContext?
  /// Source column that the item's indents are relative to: where the content
  /// of the enclosing quote starts, or 0. Tab stops need the source column.
  origin : Int32
}

///|
fn ListItemFlowContext::indents(self : ListItemFlowContext) -> ItemIndents {
  { content: self.content_indent, enclosing: self.enclosing, }
}

///|
/// Consume the quote prefix of the next non-blank line, along with any quoted
/// blank lines before it, when its content is indented by `min_indent` columns
/// or more and `accepts` admits it. Tokens may already be consumed when it
/// declines, so run it under `try_consume`.
fn consume_quoted_line_prefix(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
  min_indent : Int32,
  accepts : (QuoteColumns) -> Bool,
) -> QuoteColumns? {
  let start = ctx.current_range().start.value
  if quote.found_line is (found_from, indent) &&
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
  quote.found_line = (start, indent)
  found.filter(columns => indent >= min_indent && accepts(columns))
}

///|
fn next_list_item_line_is_blank(ctx : Ctx, item : ListItemFlowContext) -> Bool {
  ctx.lookahead(() => {
    consume_newline(ctx)
    item.quote_context.map_or(true, quote => {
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
  item : ListItemFlowContext,
) -> QuoteColumns? {
  try_consume(ctx, () => {
    consume_newline(ctx)
    if item.quote_context is Some(quote) {
      return consume_quoted_line_prefix(ctx, quote, item.content_indent, _ => {
        true
      })
    }
    while at_blank_line(ctx) {
      consume_blank_line(ctx)
    }
    let columns = QuoteColumns::{ content: 0, marker_end: 0, }
    if starts_source_line(ctx.current_text()) &&
      current_quoted_content_indent(ctx, columns) >= item.content_indent {
      Some(columns)
    } else {
      None
    }
  })
}

///|
fn parse_list_item_reference_definitions(
  ctx : Ctx,
  item : ListItemFlowContext,
) -> Unit {
  if parse_reference_definitions(ctx, item.quote_context, Some(item.indents())) {
    parse_list_item_continuation_text(ctx, item)
  }
}

///|
/// Parse the item's lines after its opening block: every following line that
/// is indented as far as the item's content starts another block of the item.
fn parse_list_item_flow(ctx : Ctx, item : ListItemFlowContext) -> Unit {
  let code_indent = item.content_indent + 4
  while try_consume_list_item_line_prefix(ctx, item) is Some(columns) {
    if current_quoted_content_indent(ctx, columns) >= code_indent {
      match item.quote_context {
        Some(quote) => parse_quoted_indented_code_block(ctx, code_indent, quote)
        None => parse_indented_code_block(ctx, min_indent=code_indent)
      }
    } else if current_line_is_link_reference_definition(
        ctx,
        item.quote_context,
        Some(item.indents()),
      ) {
      parse_list_item_reference_definitions(ctx, item)
    } else if !try_parse_list_item_block(ctx, item, columns) {
      parse_list_item_continuation_text(ctx, item)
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
  item : ListItemFlowContext,
  columns : QuoteColumns,
  first_item_column? : Int32,
) -> Bool {
  let indents = item.indents()
  // A tab after the quote marker can hold all of the indentation.
  let prefixed = ctx.peek() is Indentation(_)
  match (ctx.peek_ahead(if prefixed { 1 } else { 0 }), item.quote_context) {
    (ListMarker | OrderedListMarker(_), Some(quote)) =>
      parse_quoted_list(ctx, columns, quote, enclosing=indents)
    (ListMarker | OrderedListMarker(_), None) =>
      parse_list(
        ctx,
        if first_item_column is Some(_) {
          0
        } else {
          item.content_indent
        },
        first_item_column?,
        enclosing=indents,
      )
    (BlockQuoteMarker, quote) => {
      let ownership = match quote {
        Some(quote) => QuotedListOwned(quote, indents)
        None => ListOwned(indents)
      }
      parse_block_quote(ctx, ownership, prefixed~)
    }
    (CodeFenceOpen(_, _), Some(quote)) =>
      parse_quoted_code_block(ctx, item.content_indent, quote, prefixed~)
    (CodeFenceOpen(_, _), None) => parse_code_block(ctx, prefixed~)
    (HtmlBlockOpen(_), quote) => {
      let container = match quote {
        Some(quote) => HtmlQuotedListItem(quote, item.content_indent)
        None => HtmlListItem(item.content_indent)
      }
      parse_html_block(ctx, container, prefixed~)
    }
    (HeadingMarker(_), _) => parse_heading(ctx, prefixed~)
    (ThematicBreak, _) => parse_thematic_break(ctx, prefixed~)
    _ => return false
  }
  true
}
