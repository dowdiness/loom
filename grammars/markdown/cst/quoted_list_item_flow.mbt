///|
/// Inspect content only after the enclosing quote's complete physical prefix.
/// Indentation belongs to the list item, not to its paragraph continuation.
fn quoted_list_item_next_line_starts_block(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> Bool {
  ctx.lookahead(() => {
    guard ctx.peek() is Newline else { return false }
    ctx.bump(@syntax.NewlineToken)
    guard quote.consume_prefix(ctx) is Some(_) else { return false }
    consume_line_prefix(ctx, ctx.peek() is Indentation(_))
    is_block_boundary(ctx.peek()) ||
    current_line_is_link_reference_definition(ctx)
  })
}

///|
/// Consume the quote prefix of the next non-blank line, along with any quoted
/// blank lines before it, when `accepts` admits that line's content. Tokens
/// may already be consumed when it declines, so run it under `try_consume`.
fn consume_quoted_line_prefix(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
  accepts : (QuoteColumns) -> Bool,
) -> QuoteColumns? {
  while quote.consume_prefix(ctx) is Some(columns) {
    if ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
      continue
    }
    guard accepts(columns) else { break }
    return Some(columns)
  }
  None
}

///|
fn parse_quoted_list_item_flow(
  ctx : Ctx,
  item : ListItemFlowContext,
  quote : BlockQuoteLineContext,
) -> Unit {
  let content_indent = item.content_indent
  while try_consume(ctx, () => {
          consume_newline(ctx)
          consume_quoted_line_prefix(ctx, quote, columns => {
            ctx.peek() is Indentation(_) &&
            current_quoted_content_indent(ctx, columns) >= content_indent
          })
        })
        is Some(columns) {
    if current_quoted_content_indent(ctx, columns) >= content_indent + 4 {
      parse_quoted_indented_code_block(ctx, content_indent + 4, quote)
      continue
    }
    match ctx.peek_ahead(1) {
      ListMarker | OrderedListMarker(_) =>
        parse_quoted_list(ctx, content_indent, columns, quote)
      HeadingMarker(_) => parse_heading(ctx, prefixed=true)
      ThematicBreak => parse_thematic_break(ctx, prefixed=true)
      CodeFenceOpen(_, _) => parse_quoted_code_block(ctx, quote, prefixed=true)
      BlockQuoteMarker =>
        parse_block_quote(
          ctx,
          QuotedListOwned(quote, content_indent),
          prefixed=true,
        )
      HtmlBlockOpen(_) =>
        parse_html_block(
          ctx,
          HtmlQuotedListItem(quote, content_indent),
          prefixed=true,
        )
      _ if current_line_is_link_reference_definition(ctx) =>
        parse_link_reference_definition(ctx)
      _ => {
        let _ = ctx.node(@syntax.ParagraphNode, fn() {
          ctx.bump(@syntax.IndentationToken)
          parse_list_item_inline_content(ctx, item)
        })
      }
    }
  }
}
