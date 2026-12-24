// Iterative parser for physical lines containing repeated blockquote markers.
// It keeps CST stack depth proportional to syntactic quote depth while reusing
// the ordinary blockquote paragraph and Setext parsing seams.

///|
/// Consume one owned quote marker, or nothing at all when the line has none.
fn consume_current_block_quote_marker(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> QuoteColumns? {
  if ownership is QuotedListOwned(quote, indent) {
    return try_consume(ctx, () => {
      guard quote.consume_prefix(ctx) is Some(_) else { return None }
      consume_current_block_quote_marker(ctx, ListOwned(indent))
    })
  }
  if ctx.peek() is BlockQuoteMarker && !ownership.accepts_marker_indent(0) {
    return None
  }
  consume_line_prefix(ctx, prefixed_block_quote_marker(ctx, ownership))
  guard ctx.peek() is BlockQuoteMarker else { return None }
  let columns = current_block_quote_marker_columns(ctx)
  ctx.bump(@syntax.BlockQuoteMarkerToken)
  Some(columns)
}

///|
/// Consume as many markers as the line carries, up to `limit`, and count them.
fn consume_available_block_quote_markers(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  limit? : Int32,
) -> Int32 {
  for count = 0, owner = ownership
      limit.map_or(true, limit => count < limit) &&
     consume_current_block_quote_marker(ctx, owner) is Some(_)
      count = count + 1, owner = Root {

  } nobreak {
    count
  }
}

///|
fn repeated_nested_block_quote_paragraph_starts(
  ctx : Ctx,
  columns : QuoteColumns,
) -> Bool {
  // At a block start, every ordered marker can open a list; the paragraph
  // interruption rule (start=1) does not apply. Indented code is also a block.
  if ctx.peek() is OrderedListMarker(_) ||
    (
      ctx.peek() is Indentation(_) &&
      (
        current_quoted_content_indent(ctx, columns) >= 4 ||
        is_block_boundary(ctx.peek_ahead(1))
      )
    ) {
    return false
  }
  !current_line_is_link_reference_definition(ctx) &&
  !token_is_inline_end(ctx.peek(), Paragraph)
}

///|
fn next_repeated_nested_block_quote_depth(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> Int32 {
  ctx.lookahead(() => {
    consume_line_break(ctx)
    consume_available_block_quote_markers(ctx, ownership)
  })
}

///|
fn consume_line_break(ctx : Ctx) -> Unit {
  match ctx.peek() {
    Newline => ctx.bump(@syntax.NewlineToken)
    BlankLine => ctx.bump(@syntax.BlankLineToken)
    _ => ()
  }
}

///|
priv enum RepeatedNestedBlockQuoteContinuation {
  ContinueNestedMarkers(BlockQuoteLineContext)
  ContinueExistingQuote(BlockContinuationAction)
}

///|
fn repeated_nested_block_quote_paragraph_continuation(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> ContinuationDecision[RepeatedNestedBlockQuoteContinuation] {
  // An enclosing quote can be explicit while the item's inner quote is lazy.
  // Its marker belongs to the outer container, not to a new root quote.
  if quote.ownership is QuotedListOwned(outer, _) &&
    ctx.lookahead(() => {
      guard ctx.peek() is Newline else { return false }
      ctx.bump(@syntax.NewlineToken)
      guard outer.consume_prefix(ctx) is Some(_) else { return false }
      consume_line_prefix(ctx, ctx.peek() is Indentation(_))
      token_continues_paragraph_after_softbreak(ctx.peek())
    }) {
    return Continue(ContinueNestedMarkers(outer))
  }
  let nested_marker_count = ctx.lookahead(() => {
    guard ctx.peek() is Newline else { return None }
    ctx.bump(@syntax.NewlineToken)
    let marked = ctx.peek() is BlockQuoteMarker ||
      (ctx.peek() is Indentation(_) && ctx.peek_ahead(1) is BlockQuoteMarker)
    let count = consume_available_block_quote_markers(
      ctx,
      quote.ownership,
      limit=quote.depth,
    )
    if count == 0 && marked {
      Some(0)
    } else if count > 0 && token_continues_paragraph_after_softbreak(ctx.peek()) {
      Some(count)
    } else {
      None
    }
  })
  match nested_marker_count {
    Some(0) => Stop
    Some(count) => Continue(ContinueNestedMarkers({ ..quote, depth: count, }))
    None =>
      match decide_block_quote_paragraph_continuation(ctx) {
        Continue(action) => Continue(ContinueExistingQuote(action))
        Stop => Stop
      }
  }
}

///|
impl InlineContinuationAction for RepeatedNestedBlockQuoteContinuation with fn apply(
  self,
  ctx,
) {
  match self {
    ContinueNestedMarkers(quote) => {
      consume_newline(ctx)
      guard quote.consume_prefix(ctx) is Some(_) else {
        abort(
          "nested blockquote continuation marker run changed after lookahead",
        )
      }
    }
    ContinueExistingQuote(action) =>
      InlineContinuationAction::apply(action, ctx)
  }
}

///|
fn parse_repeated_nested_block_quote_paragraph(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> Unit {
  parse_paragraph_node(ctx, () => {
    repeated_nested_block_quote_paragraph_continuation(ctx, quote)
  })
}

///|
/// Consume the line break and quote prefix in front of a Setext underline.
fn try_consume_nested_setext_underline_prefix(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> Bool {
  try_consume(ctx, () => {
    guard ctx.peek() is Newline else { return None }
    ctx.bump(@syntax.NewlineToken)
    guard quote.consume_prefix(ctx) is Some(_) else { return None }
    setext_underline_depth_at_current_line(
      ctx,
      allow_list_marker=true,
      min_indent=0,
    )
  })
  is Some(_)
}

///|
fn repeated_nested_block_quote_starts_setext_heading(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> Bool {
  ctx.lookahead(() => {
    parse_indexed_inline_container_without_continuation(ctx, Paragraph)
    try_consume_nested_setext_underline_prefix(ctx, quote)
  })
}

///|
fn try_parse_repeated_nested_block_quote_setext_heading(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
) -> Bool {
  try_parse_setext_heading_node(
    ctx,
    Paragraph,
    () => repeated_nested_block_quote_paragraph_continuation(ctx, quote),
    () => try_consume_nested_setext_underline_prefix(ctx, quote),
  )
}

///|
fn parse_repeated_nested_block_quote_block(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
  columns : QuoteColumns,
) -> Unit {
  ctx.with_reuse_scope(block_quote_content_reuse_scope(columns, quote.depth), fn() {
    if !repeated_nested_block_quote_paragraph_starts(ctx, columns) {
      parse_block_quote_after_marker(ctx, columns, quote)
    } else if !repeated_nested_block_quote_starts_setext_heading(ctx, quote) ||
      !try_parse_repeated_nested_block_quote_setext_heading(ctx, quote) {
      parse_repeated_nested_block_quote_paragraph(ctx, quote)
    }
  })
}

///|
/// Parse the quote at `level`, whose current line carries `target_depth`
/// markers, and return the depth of the line that follows it.
fn parse_nested_block_quote_level(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  level : Int32,
  target_depth : Int32,
  prefixed : Bool,
) -> Int32 {
  let quote = BlockQuoteLineContext::{ ownership, depth: level, }
  let _ = ctx.node(@syntax.BlockQuoteNode, fn() {
    consume_line_prefix(ctx, prefixed)
    let mut marker = consume_current_block_quote_marker(ctx, Root)
    let mut depth = target_depth
    while true {
      guard marker is Some(columns) else {
        abort("nested blockquote marker depth changed after lookahead")
      }
      depth = if depth > level {
        parse_nested_block_quote_level(ctx, ownership, level + 1, depth, false)
      } else {
        parse_repeated_nested_block_quote_block(ctx, quote, columns)
        next_repeated_nested_block_quote_depth(ctx, ownership)
      }
      guard depth >= level else { break }
      consume_line_break(ctx)
      marker = quote.consume_prefix(ctx)
    }
  })
  next_repeated_nested_block_quote_depth(ctx, ownership)
}

///|
fn try_parse_repeated_nested_block_quote(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  prefixed~ : Bool,
) -> Bool {
  let depth = ctx.lookahead(() => {
    consume_line_prefix(ctx, prefixed)
    consume_available_block_quote_markers(ctx, Root)
  })
  guard depth > 1 else { return false }
  ignore(parse_nested_block_quote_level(ctx, ownership, 1, depth, prefixed))
  true
}
