// Parser for blockquotes of every depth. One physical line may carry several
// markers, so a quote and the quotes opened directly inside it are parsed
// together: CST depth follows marker depth, line by line.

///|
/// Consume one owned quote marker, or nothing at all when the line has none.
/// `after` is the marker in front of it on the same line.
fn consume_current_block_quote_marker(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  after? : QuoteColumns,
) -> QuoteColumns? {
  if ownership is QuotedListOwned(quote, item) {
    return try_consume(ctx, () => {
      guard quote.consume_prefix(ctx) is Some(marker) else { return None }
      consume_current_block_quote_marker(ctx, ListOwned(item), after=marker)
    })
  }
  let indentation = match ctx.peek() {
    BlockQuoteMarker => ""
    Indentation(text) if ctx.peek_ahead(1) is BlockQuoteMarker => text
    _ => return None
  }
  let (start, content) = match after {
    Some(marker) => (marker.marker_end, marker.content)
    None => {
      let start = current_token_start_column(ctx)
      (start, start)
    }
  }
  let column = columns_after(indentation, start)
  guard ownership.accepts_marker_indent(column - content) else { return None }
  consume_line_prefix(ctx, indentation != "")
  let marker = QuoteColumns(ctx.current_text(), column)
  ctx.bump(@syntax.BlockQuoteMarkerToken)
  Some(marker)
}

///|
/// Consume as many markers as the line carries, and count them.
fn consume_available_block_quote_markers(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> Int32 {
  for count = 0, owner = ownership, innermost = None {
    guard consume_current_block_quote_marker(ctx, owner, after?=innermost)
      is Some(marker) else {
      break count
    }
    continue count + 1, Root, Some(marker)
  }
}

///|
fn next_line_quote_depth(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> Int32 {
  ctx.lookahead(() => {
    consume_newline(ctx)
    consume_available_block_quote_markers(ctx, ownership)
  })
}

///|
/// The part of an open quote's markers that one physical line carries. `items`
/// are the list items between those markers and the missing ones.
priv struct CarriedPrefix {
  quote : BlockQuoteLineContext?
  marker : QuoteColumns?
  complete : Bool
  items : ItemIndents?
}

///|
/// Consume as much of the prefix as the line carries, from the outside in.
fn BlockQuoteLineContext::consume_carried_prefix(
  self : BlockQuoteLineContext,
  ctx : Ctx,
) -> CarriedPrefix {
  let (outer, owner) = match self.ownership {
    Root | ListOwned(_) =>
      (
        CarriedPrefix::{
          quote: None,
          marker: None,
          complete: true,
          items: None,
        },
        self.ownership,
      )
    QuotedListOwned(quote, item) =>
      (quote.consume_carried_prefix(ctx), ListOwned(item))
  }
  guard outer.complete else { return outer }
  let (depth, marker) = for depth = 0, owner = owner, innermost = outer.marker {
    guard depth < self.depth &&
      consume_current_block_quote_marker(ctx, owner, after?=innermost)
      is Some(marker) else {
      break (depth, innermost)
    }
    continue depth + 1, Root, Some(marker)
  }
  if depth > 0 {
    let quote = Some(BlockQuoteLineContext(self.ownership, depth))
    { quote, marker, complete: depth == self.depth, items: None, }
  } else {
    // Items inside a quote count only on a line that carries that quote.
    let items = match owner {
      ListOwned(item) => Some(item)
      _ => None
    }
    { ..outer, complete: false, items, }
  }
}

///|
/// Whether the rest of the line opens a block instead of continuing the open
/// paragraph, which `item` owns when it is given and the quote otherwise.
fn CarriedPrefix::line_interrupts_paragraph(
  self : CarriedPrefix,
  ctx : Ctx,
  item : ItemIndents?,
) -> Bool {
  let columns = current_indent_after_marker(ctx, self.marker)
  let items = if self.complete { item } else { self.items }
  line_interrupts_paragraph(
    ctx,
    indent=indent_within_items(items, columns),
    owns_paragraph=self.complete &&
      item.map_or(true, item => columns >= item.content),
  )
}

///|
/// Consume what the line carries of an open paragraph's quotes, if it has any.
fn consume_carried_prefix(
  ctx : Ctx,
  quote : BlockQuoteLineContext?,
) -> CarriedPrefix {
  match quote {
    Some(quote) => quote.consume_carried_prefix(ctx)
    None => { quote: None, marker: None, complete: true, items: None, }
  }
}

///|
/// How a line rejoins an open paragraph: the quote markers it carries. The rest
/// of the line is text, whatever block it would open elsewhere.
priv struct LineContinuation(BlockQuoteLineContext?)

///|
/// Whether the next line continues a paragraph, which `quote` and an `item`
/// inside it own when they are given. One rule for every container.
fn decide_paragraph_continuation(
  ctx : Ctx,
  quote : BlockQuoteLineContext?,
  item : ItemIndents?,
) -> LineContinuation? {
  guard at_line_break(ctx) else { return None }
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    let carried = consume_carried_prefix(ctx, quote)
    if carried.line_interrupts_paragraph(ctx, item) {
      None
    } else {
      Some(LineContinuation(carried.quote))
    }
  })
}

///|
/// Deciding and applying may both run speculatively and more than once, so they
/// change only state that the parser's checkpoint covers.
fn LineContinuation::apply(self : LineContinuation, ctx : Ctx) -> Unit {
  consume_newline(ctx)
  if self.0 is Some(quote) {
    guard quote.consume_prefix(ctx) is Some(_) else {
      abort("quote markers changed after lookahead")
    }
  }
  consume_paragraph_start(ctx, ctx.peek() is Indentation(_))
}

///|
/// Parse the quote at `level`, whose current line carries `target_depth`
/// markers, and return the depth of the line that follows it. `after` is the
/// marker of the quote around it on that line.
fn parse_block_quote_level(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  level : Int32,
  target_depth : Int32,
  prefixed : Bool,
  after : QuoteColumns?,
) -> Int32 {
  let quote = BlockQuoteLineContext(ownership, level)
  // Quotes at every level can start at the same offset once an edit adds or
  // removes a marker, so the level is part of what the subtree depends on. So
  // is the start column, which decides how far the content's tabs reach.
  let start_column = match after {
    Some(marker) => marker.marker_end
    None => current_token_start_column(ctx)
  }
  // Known unless the whole subtree is reused. Asking again at every level that
  // the same line closes would read its markers once per level.
  let mut next_depth : Int32? = None
  with_container(
    ctx,
    parent => {
      BlockQuote(
        parent~,
        ownership=ownership.reuse_key(),
        prefixed~,
        level~,
        start_column~,
      )
    },
    () => {
      ignore(
        ctx.node(@syntax.BlockQuoteNode, () => {
          consume_line_prefix(ctx, prefixed)
          let mut marker = consume_current_block_quote_marker(ctx, Root, after?)
          let mut depth = target_depth
          while true {
            guard marker is Some(current) else {
              abort("nested blockquote marker depth changed after lookahead")
            }
            depth = if depth > level {
              parse_block_quote_level(
                ctx,
                ownership,
                level + 1,
                depth,
                false,
                Some(current),
              )
            } else {
              with_container(
                ctx,
                parent => {
                  BlockQuoteContent(
                    parent~,
                    marker_end=current.marker_end,
                    content=current.content,
                    depth=level,
                  )
                },
                () => parse_block_quote_block(ctx, current, quote),
              )
              next_line_quote_depth(ctx, ownership)
            }
            next_depth = Some(depth)
            guard depth >= level else { break }
            consume_newline(ctx)
            marker = quote.consume_prefix(ctx)
          }
        }),
      )
    },
  )
  next_depth.unwrap_or_else(() => next_line_quote_depth(ctx, ownership))
}

///|
/// Parse a blockquote together with every quote opened directly inside it.
/// A list item owns its content indentation, so `ownership` carries it as the
/// indent band accepted on the quote's later physical lines.
fn parse_block_quote(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  prefixed~ : Bool = false,
) -> Unit {
  let depth = ctx.lookahead(() => {
    consume_line_prefix(ctx, prefixed)
    consume_available_block_quote_markers(ctx, Root)
  })
  guard depth > 0 else { abort("blockquote parser requires its owned marker") }
  ignore(parse_block_quote_level(ctx, ownership, 1, depth, prefixed, None))
  // The item goes on from the start of a line, whichever block ended the quote.
  if ownership is ListOwned(_) {
    consume_newline(ctx)
  }
}
