///|
/// Pure, cache-free ownership key for blockquote reuse (keeps mutable
/// `BlockQuoteLineContext::found_line` out of `ReuseMeta`).
#derive(Eq)
priv enum BlockQuoteOwnershipKey {
  RootOwner
  ListOwner(Int32)
  QuotedListOwner(BlockQuoteOwnershipKey, Int32, Int32)
}

///|
fn BlockQuotePrefixOwnership::reuse_key(
  self : BlockQuotePrefixOwnership,
) -> BlockQuoteOwnershipKey {
  match self {
    Root => RootOwner
    ListOwned(item) => ListOwner(item.content)
    QuotedListOwned(quote, item) =>
      QuotedListOwner(quote.ownership.reuse_key(), quote.depth, item.content)
  }
}

///|
/// Enclosing block container state tracked for exact `Eq` subtree reuse.
#derive(Eq)
priv enum BlockContainerState {
  Root
  BlockQuote(
    parent~ : BlockContainerState,
    ownership~ : BlockQuoteOwnershipKey,
    prefixed~ : Bool,
    level~ : Int32,
    start_column~ : Int32,
  )
  BlockQuoteContent(
    parent~ : BlockContainerState,
    marker_end~ : Int32,
    content~ : Int32,
    depth~ : Int32,
  )
  List(
    parent~ : BlockContainerState,
    ordered~ : Bool,
    min_indent~ : Int32,
    first_item_column~ : Int32,
  )
  QuotedList(
    parent~ : BlockContainerState,
    ordered~ : Bool,
    content~ : Int32,
    marker_end~ : Int32,
    depth~ : Int32,
  )
  ListItem(
    parent~ : BlockContainerState,
    ordered~ : Bool,
    marker_start_column~ : Int32,
    origin~ : Int32,
  )
  ListItemBody(
    parent~ : BlockContainerState,
    marker_end_column~ : Int32,
    content_indent~ : Int32,
  )
}

///|
/// Node-local reuse key for leaf blocks and pre-indexed inline spans.
#derive(Eq)
priv enum NodeReuseKey {
  NoNodeKey
  HtmlBlock(may_reuse~ : Bool)
  FencedCodeBlock(prefixed~ : Bool)
  IndentedCodeBlock(min_indent~ : Int32)
  QuotedFencedCodeBlock(physical_depth~ : Int32, min_indent~ : Int32)
  QuotedIndentedCodeBlock(min_indent~ : Int32, depth~ : Int32)
  ReferenceDefinition(end~ : Int32)
  InlineDecisions(len~ : Int32, hash~ : Int32)
}

///|
#derive(Eq)
priv struct MarkdownState {
  container : BlockContainerState
  node : NodeReuseKey
}

///|
fn MarkdownState::initial() -> MarkdownState {
  { container: Root, node: NoNodeKey, }
}

///|
type Ctx = @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind, MarkdownState]

///|
fn with_container(
  ctx : Ctx,
  make : (BlockContainerState) -> BlockContainerState,
  body : () -> Unit,
) -> Unit {
  let outer = ctx.state()
  ctx.with_state({ container: make(outer.container), node: NoNodeKey, }, body)
}

///|
fn node_with_key(
  ctx : Ctx,
  kind : @syntax.SyntaxKind,
  key : NodeReuseKey,
  body : () -> Unit,
) -> Unit {
  let outer = ctx.state()
  ctx.with_state({ ..outer, node: key, }, () => {
    ignore(ctx.node(kind, () => ctx.with_state(outer, body)))
  })
}

///|
/// Root entry point for the Markdown parser.
fn parse_root(ctx : Ctx) -> Unit {
  parse_markdown_document_blocks(ctx)
}

///|
/// Consume the complete run of quote markers this context owns on the current
/// line. Only the first marker is subject to the outer ownership band. The
/// result describes the innermost marker.
fn BlockQuoteLineContext::consume_prefix(
  self : BlockQuoteLineContext,
  ctx : Ctx,
) -> QuoteColumns? {
  for index = 0, owner = self.ownership, innermost = None {
    guard index < self.depth else { break innermost }
    guard consume_current_block_quote_marker(ctx, owner, after?=innermost)
      is Some(marker) else {
      break None
    }
    continue index + 1, Root, Some(marker)
  }
}

///|
/// Parse the document: a sequence of blocks until EOF.
fn parse_markdown_document_blocks(ctx : Ctx) -> Unit {
  while ctx.peek() != EOF {
    parse_block(ctx)
  }
}

///|
/// Source columns fixed by a consumed quote marker: where the quote's content
/// starts, and where the marker token (with any trailing padding) ends.
priv struct QuoteColumns {
  content : Int32
  marker_end : Int32
}

///|
/// Measure the marker token `text`, padding included, that starts at `column`.
fn QuoteColumns::QuoteColumns(
  text : StringView,
  column : Int32,
) -> QuoteColumns {
  match text {
    ">" => { content: column + 1, marker_end: column + 1, }
    "> " => { content: column + 2, marker_end: column + 2, }
    _ => {
      let marker_end = columns_after(text, column)
      // Only the first column of a tab is the marker's own.
      let content = if text.has_suffix("\t") {
        columns_after(text[:text.length() - 1], column) + 1
      } else {
        marker_end
      }
      { content, marker_end, }
    }
  }
}

///|
/// Consume the indentation that precedes a block's opening token when the
/// caller has established that the line is indented.
fn consume_line_prefix(ctx : Ctx, prefixed : Bool) -> Unit {
  if prefixed {
    ctx.bump(@syntax.IndentationToken)
  }
}

///|
/// Whether the current token breaks a line that has content. The lexer calls a
/// break after `>` or `---` blank, and only the parser knows when the marker
/// was text, or the break belongs to a block it has just read.
fn at_line_break(ctx : Ctx) -> Bool {
  match ctx.peek() {
    Newline => true
    BlankLine => !starts_source_line(ctx.current_text())
    _ => false
  }
}

///|
fn starts_source_line(text : StringView) -> Bool {
  let start = text.start_offset()
  start == 0 || text.data()[start - 1] is ('\n' | '\r')
}

///|
fn consume_newline(ctx : Ctx) -> Unit {
  if at_line_break(ctx) {
    ctx.bump(@syntax.NewlineToken)
  }
}

///|
fn at_line_end(ctx : Ctx) -> Bool {
  ctx.peek() is (Newline | BlankLine | EOF)
}

///|
/// Whether the line is a blank one that the lexer read as raw text. It can stay
/// in fence or HTML mode after an opener that turned out to be indented code.
fn at_blank_raw_line(ctx : Ctx) -> Bool {
  ctx.peek() is (CodeText(text) | HtmlText(text)) &&
  !@line_metrics.has_non_blank_inline_content(text)
}

///|
fn at_blank_line(ctx : Ctx) -> Bool {
  ctx.peek() is BlankLine || at_blank_raw_line(ctx)
}

///|
fn consume_blank_line(ctx : Ctx) -> Unit {
  if ctx.peek() is BlankLine {
    ctx.bump(@syntax.BlankLineToken)
  } else {
    ctx.bump(@syntax.IndentationToken)
    consume_newline(ctx)
  }
}

///|
/// Run `consume` as a transaction: when it declines, no token is consumed.
fn[T] try_consume(ctx : Ctx, consume : () -> T?) -> T? {
  ctx.try_parse(() => {
    guard consume() is Some(value) else { raise @loom.Backtrack }
    value
  })
}

///|
/// Parser-owned structural context for an HTML block.
priv enum HtmlBlockContainerContext {
  HtmlRoot
  HtmlBlockQuote(BlockQuoteLineContext)
  HtmlListItem(Int32)
  HtmlQuotedListItem(BlockQuoteLineContext, Int32)
}

///|
/// Content indents of the list items around a line, innermost first, relative
/// to the quote or document that holds them.
priv struct ItemIndents {
  content : Int32
  enclosing : ItemIndents?
}

///|
/// A line's indent within the innermost item that it still belongs to. A block
/// can open there only within three columns; deeper lines are text or code.
fn indent_within_items(items : ItemIndents?, columns : Int32) -> Int32 {
  match items {
    Some(item) if columns >= item.content => columns - item.content
    Some(item) => indent_within_items(item.enclosing, columns)
    None => columns
  }
}

///|
/// Physical quote-prefix ownership, separate from item-relative indentation.
/// Quoted items consume their enclosing quote before checking their own band.
priv enum BlockQuotePrefixOwnership {
  Root
  ListOwned(ItemIndents)
  QuotedListOwned(BlockQuoteLineContext, ItemIndents)
}

///|
fn BlockQuotePrefixOwnership::accepts_marker_indent(
  self : BlockQuotePrefixOwnership,
  columns : Int32,
) -> Bool {
  match self {
    Root => columns <= 3
    ListOwned(item) | QuotedListOwned(_, item) =>
      in_marker_band(Some(columns), item.content)
  }
}

///|
/// Quote context an inner list item needs to consume its own continuation
/// lines: which indent band the enclosing quote accepts and how many markers
/// each continuation line carries.
priv struct BlockQuoteLineContext {
  ownership : BlockQuotePrefixOwnership
  depth : Int32
  /// Where the last search for an item's next line started, and the indent of
  /// the line it found, or -1. Every item that the line closes asks for it
  /// again, and it depends on the source alone.
  mut found_line : (Int32, Int32)
}

///|
fn BlockQuoteLineContext::BlockQuoteLineContext(
  ownership : BlockQuotePrefixOwnership,
  depth : Int32,
) -> BlockQuoteLineContext {
  { ownership, depth, found_line: (-1, -1), }
}

///|
/// Markers on a physical line, counting every quote around an owning list item.
fn BlockQuoteLineContext::physical_depth(self : BlockQuoteLineContext) -> Int32 {
  match self.ownership {
    QuotedListOwned(quote, _) => self.depth + quote.physical_depth()
    _ => self.depth
  }
}

///|
fn block_token_fact(token : @token.Token) -> BlockTokenFact {
  match token {
    ThematicBreak => FactThematicBreak
    HeadingMarker(_) => FactHeading
    ListMarker => FactUnorderedMarker
    OrderedListMarker(_) => FactOrderedMarker
    BlockQuoteMarker => FactBlockQuoteMarker
    CodeFenceOpen(_, _) => FactFence
    HtmlBlockOpen(_) => FactHtmlBlock
    BlankLine => FactBlank
    Indentation(_) => FactIndentation
    Newline => FactNewline
    EOF => FactEnd
    _ => FactInline
  }
}

///|
fn observe_root_block_start(ctx : Ctx) -> BlockStartFacts {
  let current = ctx.peek()
  let current_indent = match current {
    ListMarker | OrderedListMarker(_) =>
      current_list_marker_indent(ctx).map_or(-1, indent => indent)
    BlockQuoteMarker | HtmlBlockOpen(_) => current_token_leading_indent(ctx)
    Indentation(_) => current_token_leading_indent(ctx)
    _ => 0
  }
  let current_fact = if current_indent < 4 &&
    current_line_is_link_reference_definition(ctx, None, None) {
    FactReferenceDefinition
  } else if at_blank_raw_line(ctx) {
    FactBlank
  } else {
    block_token_fact(current)
  }
  let prefixed = current is Indentation(_) && current_indent < 4
  let after_prefix = if prefixed {
    block_token_fact(ctx.peek_ahead(1))
  } else {
    FactInline
  }
  { current: current_fact, after_prefix, current_indent, prefixed, }
}

///|
fn parse_over_indented_html_paragraph(ctx : Ctx) -> Unit {
  // Consume all remaining HtmlText lines so the lexer's HTML mode doesn't
  // leave unconsumed tokens in the stream.
  let _ = ctx.node(@syntax.ParagraphNode, () => {
    ctx.bump(@syntax.TextToken)
    while ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
      match ctx.peek() {
        HtmlText(_) => ctx.bump(@syntax.TextToken)
        _ => break
      }
    }
  })
}

///|
fn execute_root_block_start(ctx : Ctx, action : BlockStartAction) -> Unit {
  match action {
    StartThematicBreak(prefixed) => parse_thematic_break(ctx, prefixed~)
    StartHeading(prefixed) => parse_heading(ctx, prefixed~)
    StartUnorderedList | StartOrderedList => parse_list(ctx, 0)
    StartBlockQuote => parse_block_quote(ctx, Root)
    StartCodeFence(prefixed) => parse_code_block(ctx, prefixed~)
    StartHtmlBlock(prefixed) => parse_html_block(ctx, HtmlRoot, prefixed~)
    StartReferenceDefinition =>
      if parse_reference_definitions(ctx, None, None) {
        parse_text_block(ctx, None)
      }
    StartIndentedCode => parse_indented_code_block(ctx, min_indent=4)
    StartParagraph => parse_text_block(ctx, None)
    StartMarkerParagraph => {
      ctx.bump(@syntax.TextToken)
      parse_paragraph_node(ctx, None, prefixed=false)
    }
    StartOverIndentedHtmlParagraph => parse_over_indented_html_paragraph(ctx)
    ConsumeBlankLine => consume_blank_line(ctx)
    ConsumeNewline => ctx.bump(@syntax.NewlineToken)
    EndOfInput => ()
  }
}

///|
/// Parse a single block. Dispatches based on the current token.
fn parse_block(ctx : Ctx) -> Unit {
  if current_line_has_invalid_reference_definition_angle_destination(ctx) {
    parse_invalid_reference_definition_angle_destination_paragraph(ctx)
    return
  }
  execute_root_block_start(
    ctx,
    decide_root_block_start(observe_root_block_start(ctx)),
  )
}

///|
/// A paragraph that may turn out to be a Setext heading, in the containers that
/// own it. The candidate scan and the real parse read the same continuation and
/// underline rules from this value, so they cannot drift apart.
priv struct SetextCandidate {
  quote : BlockQuoteLineContext?
  item : ItemIndents?
  prefixed : Bool
}

///|
/// Consume the line break and the prefix in front of an underline that sits in
/// the container of its text, or nothing at all when no underline follows.
fn SetextCandidate::try_consume_underline_prefix(
  self : SetextCandidate,
  ctx : Ctx,
) -> Bool {
  try_consume(ctx, () => {
    guard at_line_break(ctx) else { return None }
    ctx.bump(@syntax.NewlineToken)
    let carried = consume_carried_prefix(ctx, self.quote)
    let indent = current_indent_after_marker(ctx, carried.marker)
    guard carried.complete &&
      in_marker_band(Some(indent), self.item.map_or(0, item => item.content)) else {
      return None
    }
    consume_line_prefix(ctx, ctx.peek() is Indentation(_))
    setext_underline_depth_at_current_line(ctx)
  })
  is Some(_)
}

///|
/// The heading text stops at its underline, which would otherwise be text.
fn SetextCandidate::decide_line(
  self : SetextCandidate,
  ctx : Ctx,
) -> LineContinuation? {
  if ctx.lookahead(() => self.try_consume_underline_prefix(ctx)) {
    None
  } else {
    decide_paragraph_continuation(ctx, self.quote, self.item)
  }
}

///|
/// Avoids a full indexed inline parse and rollback for ordinary paragraphs.
/// False positives are safe because the full parser validates candidates;
/// false negatives would change document structure.
fn SetextCandidate::is_plausible(self : SetextCandidate, ctx : Ctx) -> Bool {
  ctx.lookahead(() => {
    consume_paragraph_start(ctx, self.prefixed)
    while true {
      while !token_is_inline_end(ctx.peek()) {
        emit_current_token_with_actual_kind(ctx)
      }
      guard at_line_break(ctx) else { return false }
      if self.try_consume_underline_prefix(ctx) {
        return true
      }
      guard decide_paragraph_continuation(ctx, self.quote, self.item)
        is Some(line) else {
        return false
      }
      line.apply(ctx)
    } nobreak {
      false
    }
  })
}

///|
/// Parse the heading, or restore the context when no underline ends it. The
/// underline stays a distinct token so lowering can recover heading depth.
fn SetextCandidate::try_parse(self : SetextCandidate, ctx : Ctx) -> Bool {
  ctx.try_parse(fn() raise @loom.Backtrack {
    let _ = ctx.node(@syntax.HeadingNode, fn() raise @loom.Backtrack {
      consume_paragraph_start(ctx, self.prefixed)
      parse_indexed_inline_container(ctx, () => self.decide_line(ctx))
      guard self.try_consume_underline_prefix(ctx) else {
        raise @loom.Backtrack
      }
      emit_setext_underline_line(ctx)
    })
  })
  is Some(_)
}

///|
/// Parse the heading when its text runs into an underline, or nothing at all.
fn SetextCandidate::try_parse_heading(
  self : SetextCandidate,
  ctx : Ctx,
) -> Bool {
  self.is_plausible(ctx) && self.try_parse(ctx)
}

///|
fn emit_setext_underline_line(ctx : Ctx) -> Unit {
  while !at_line_end(ctx) {
    match ctx.peek() {
      Indentation(_) => ctx.bump(@syntax.IndentationToken)
      Text(_) | ThematicBreak | ListMarker =>
        ctx.bump(@syntax.SetextHeadingUnderlineToken)
      _ => ctx.bump_as_error()
    }
  }
}

///|
/// Parse a heading: HeadingMarker followed by inline content.
fn parse_heading(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  let _ = ctx.node(@syntax.HeadingNode, () => {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.AtxHeadingMarkerToken)
    parse_indexed_inline_container_without_continuation(ctx)
    consume_newline(ctx)
  })
}

///|
fn token_is_blank(token : @token.Token) -> Bool {
  match token {
    Indentation(_) => true
    Text(text) => !@line_metrics.has_non_blank_inline_content(text)
    _ => false
  }
}

///|
fn emit_html_opener_as_inline(ctx : Ctx) -> Unit {
  let _ = ctx.node(@syntax.InlineHtmlNode, () => ctx.bump(@syntax.TextToken))
}

///|
/// Block openers at the start of a line that continues a paragraph are part of
/// its text, however many the lexer found: in `a\n    + - b` the `- ` cannot
/// start a list in the middle of the paragraph. An HTML opener stays raw inline
/// HTML, not escaped text (CommonMark 148/187).
fn emit_block_openers_as_text(ctx : Ctx) -> Unit {
  let opens_block = (token : @token.Token) => {
    is_block_boundary(token) && !(token is (BlankLine | EOF))
  }
  while true {
    match ctx.peek() {
      HtmlBlockOpen(_) => emit_html_opener_as_inline(ctx)
      token if opens_block(token) ||
        // Padding is `Text` after a list marker, `Indentation` after a quote.
        (token_is_blank(token) && opens_block(ctx.peek_ahead(1))) =>
        ctx.bump(@syntax.TextToken)
      _ => break
    }
  }
}

///|
/// Text that is known to be a paragraph can still start with a block opener:
/// after a reference definition, `<b>` or `2.` cannot open a block.
fn consume_paragraph_start(ctx : Ctx, prefixed : Bool) -> Unit {
  consume_line_prefix(ctx, prefixed)
  emit_block_openers_as_text(ctx)
}

///|
/// Text at the start of a block: a Setext heading or a paragraph.
fn parse_text_block(ctx : Ctx, quote : BlockQuoteLineContext?) -> Unit {
  let prefixed = ctx.peek() is Indentation(_)
  let candidate = SetextCandidate::{ quote, item: None, prefixed, }
  if !candidate.try_parse_heading(ctx) {
    parse_paragraph_node(ctx, quote, prefixed~)
  }
}

///|
fn parse_paragraph_node(
  ctx : Ctx,
  quote : BlockQuoteLineContext?,
  prefixed~ : Bool,
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, () => {
    consume_paragraph_start(ctx, prefixed)
    parse_indexed_inline_container(ctx, () => {
      decide_paragraph_continuation(ctx, quote, None)
    })
    consume_newline(ctx)
  })
}

///|
/// Whether the current line, past the prefixes it carries, opens a block
/// rather than continuing an open paragraph. `indent` is measured within the
/// innermost container that the line belongs to. A lone or `2.` list marker is
/// text only to the container that owns the paragraph; to one around it no
/// paragraph is open.
fn line_interrupts_paragraph(
  ctx : Ctx,
  indent~ : Int32,
  owns_paragraph~ : Bool,
) -> Bool {
  ctx.lookahead(() => {
    consume_line_prefix(ctx, ctx.peek() is Indentation(_))
    if at_line_end(ctx) || at_blank_raw_line(ctx) {
      return true
    }
    indent <= 3 &&
    (match ctx.peek() {
      ListMarker | OrderedListMarker(_) if !owns_paragraph => true
      ListMarker | OrderedListMarker(_) as marker =>
        token_breaks_paragraph_after_newline(marker) &&
        !setext_list_marker_line_ends_after_marker(ctx)
      token => token_breaks_paragraph_after_newline(token)
    })
  })
}

///|
/// Consume quoted line breaks up to the next item of the `kind` list.
fn try_consume_quoted_list_item_separator(
  ctx : Ctx,
  kind : ListKind,
  min_indent : Int32,
  quote : BlockQuoteLineContext,
) -> QuoteColumns? {
  try_consume(ctx, () => {
    consume_newline(ctx)
    consume_quoted_line_prefix(ctx, quote, min_indent, columns => {
      at_quoted_list_item(ctx, kind, min_indent, columns)
    })
  })
}

///|
/// A list inside a blockquote: every item starts on a line that carries the
/// quote prefix, and each item's paragraph continuation follows the quote's line rule.
fn parse_quoted_list(
  ctx : Ctx,
  columns : QuoteColumns,
  quote : BlockQuoteLineContext,
  enclosing? : ItemIndents,
) -> Unit {
  let min_indent = enclosing.map_or(0, item => item.content)
  guard current_list_kind(ctx) is Some(kind) else { return }
  let ordered = kind is Ordered(_)
  with_container(
    ctx,
    parent => {
      QuotedList(
        parent~,
        ordered~,
        content=columns.content,
        marker_end=columns.marker_end,
        depth=quote.depth,
      )
    },
    () => {
      let _ = ctx.node(kind.node_kind(), () => {
        guard at_quoted_list_item(ctx, kind, min_indent, columns) else {
          return
        }
        for columns = columns {
          parse_list_item(ctx, kind, None, quote=(quote, columns), enclosing?)
          guard try_consume_quoted_list_item_separator(
              ctx, kind, min_indent, quote,
            )
            is Some(columns) else {
            break
          }
          continue columns
        }
      })
    },
  )
}

///|
/// Indent of the current line's list marker relative to the quote's content.
fn current_quoted_list_marker_indent(
  ctx : Ctx,
  columns : QuoteColumns,
) -> Int32? {
  let marker_offset = if ctx.peek() is Indentation(_) { 1 } else { 0 }
  if ctx.peek_ahead(marker_offset) is (ListMarker | OrderedListMarker(_)) {
    Some(current_quoted_content_indent(ctx, columns))
  } else {
    None
  }
}

///|
fn at_quoted_list_item(
  ctx : Ctx,
  kind : ListKind,
  min_indent : Int32,
  columns : QuoteColumns,
) -> Bool {
  current_list_kind(ctx) is Some(next) &&
  kind.continues_with(next) &&
  in_marker_band(current_quoted_list_marker_indent(ctx, columns), min_indent)
}

///|
fn current_token_start_column(ctx : Ctx) -> Int32 {
  source_column_of(ctx.current_text())
}

///|
/// The visual column at which a view into the source starts.
fn source_column_of(text : StringView) -> Int32 {
  if starts_source_line(text) {
    return 0
  }
  let source = text.data()
  let start = text.start_offset()
  @line_metrics.count_indent_columns(
    source,
    @line_metrics.line_start_offset_before(source, start),
    start,
  )
}

///|
/// Columns between a line's innermost container and its first visible token.
/// A marker token may hold a whole tab, of which one column is its own.
fn current_indent_after_marker(ctx : Ctx, marker : QuoteColumns?) -> Int32 {
  let start = match marker {
    Some(marker) => marker.marker_end
    None if ctx.peek() is Indentation(_) => current_token_start_column(ctx)
    None => return 0
  }
  let end = if ctx.peek() is Indentation(text) {
    columns_after(text, start)
  } else {
    start
  }
  end - marker.map_or(start, marker => marker.content)
}

///|
fn current_quoted_content_indent(ctx : Ctx, columns : QuoteColumns) -> Int32 {
  columns.marker_end +
  @line_metrics.leading_indent_columns_from(
    ctx.current_text(),
    columns.marker_end,
  ) -
  columns.content
}

///|
fn parse_block_quote_block(
  ctx : Ctx,
  columns : QuoteColumns,
  quote : BlockQuoteLineContext,
) -> Unit {
  match ctx.peek() {
    _ if at_blank_raw_line(ctx) => consume_blank_line(ctx)
    _ if current_quoted_content_indent(ctx, columns) < 4 &&
      current_line_is_link_reference_definition(ctx, Some(quote), None) =>
      if parse_reference_definitions(ctx, Some(quote), None) {
        parse_text_block(ctx, Some(quote))
      }
    _ if current_quoted_list_marker_indent(ctx, columns) is Some(indent) &&
      indent <= 3 => parse_quoted_list(ctx, columns, quote)
    ThematicBreak => parse_thematic_break(ctx)
    HeadingMarker(_) => parse_heading(ctx)
    ListMarker | OrderedListMarker(_) =>
      parse_quoted_indented_code_block(ctx, 4, quote)
    CodeFenceOpen(_, _) => parse_quoted_code_block(ctx, 0, quote)
    Indentation(_) if current_quoted_content_indent(ctx, columns) >= 4 =>
      parse_quoted_indented_code_block(ctx, 4, quote)
    Indentation(_) =>
      match ctx.peek_ahead(1) {
        ThematicBreak => parse_thematic_break(ctx, prefixed=true)
        HeadingMarker(_) => parse_heading(ctx, prefixed=true)
        CodeFenceOpen(_, _) =>
          parse_quoted_code_block(ctx, 0, quote, prefixed=true)
        HtmlBlockOpen(_) =>
          parse_html_block(ctx, HtmlBlockQuote(quote), prefixed=true)
        _ => parse_text_block(ctx, Some(quote))
      }
    HtmlBlockOpen(_) => parse_html_block(ctx, HtmlBlockQuote(quote))
    Newline => ctx.bump(@syntax.NewlineToken)
    BlankLine => ctx.bump(@syntax.BlankLineToken)
    EOF => ()
    _ => parse_text_block(ctx, Some(quote))
  }
}

///|
/// Parse a list: one or more items whose markers match the opening one.
///
/// Same-line nested markers have no Indentation token. `first_item_column`
/// carries the parent content column into the first nested item so later
/// continuation checks use the nested marker's actual source column.
fn parse_list(
  ctx : Ctx,
  min_indent : Int32,
  first_item_column? : Int32,
  enclosing? : ItemIndents,
) -> Unit {
  guard current_list_kind(ctx) is Some(kind) else { return }
  let ordered = kind is Ordered(_)
  let continuation_min_indent = first_item_column.unwrap_or(min_indent)
  with_container(
    ctx,
    parent => {
      List(
        parent~,
        ordered~,
        min_indent~,
        first_item_column=first_item_column.unwrap_or(-1),
      )
    },
    () => {
      let _ = ctx.node(kind.node_kind(), () => {
        for column = first_item_column, min_indent = min_indent
            at_list_item(ctx, kind, min_indent)
            column = None, min_indent = continuation_min_indent {
          parse_list_item(ctx, kind, column, enclosing?)
          consume_list_item_separator(ctx, kind, continuation_min_indent)
        }
      })
    },
  )
}

///|
fn token_has_non_blank_inline_content(token : @token.Token) -> Bool {
  match token {
    Text(text) => @line_metrics.has_non_blank_inline_content(text)
    _ => true
  }
}

///|
fn list_item_line_starts_paragraph(ctx : Ctx) -> Bool {
  for i = 0 {
    let token = ctx.peek_ahead(i)
    if is_inline_end(token) {
      break false
    }
    if token_has_non_blank_inline_content(token) {
      break true
    }
    continue i + 1
  }
}

///|
fn gfm_task_marker_value(text : String) -> Bool {
  text == " " || text == "\t" || text == "x" || text == "X"
}

///|
fn gfm_task_has_following_content(ctx : Ctx, follow_index : Int32) -> Bool {
  let first_is_whitespace = match ctx.peek_ahead(follow_index) {
    Text(text) => text.has_prefix(" ") || text.has_prefix("\t")
    Newline => true
    _ => false
  }
  guard first_is_whitespace else { return false }
  for index = follow_index {
    let token = ctx.peek_ahead(index)
    match token {
      Text(text) if !@line_metrics.has_non_blank_inline_content(text) =>
        continue index + 1
      Indentation(_) | Newline => continue index + 1
      CodeFenceClose | HtmlText(_) | CodeText(_) => break false
      _ if is_block_boundary(token) => break false
      _ => break true
    }
  }
}

///|
fn try_parse_gfm_task_list_marker(ctx : Ctx) -> Bool {
  let marker_index = match ctx.peek() {
    LeftBracket => Some(0)
    Text(prefix) if prefix.trim(chars=" "[:]).length() == 0 &&
      ctx.peek_ahead(1) is LeftBracket => Some(1)
    _ => None
  }
  guard marker_index is Some(marker_index) &&
    ctx.peek_ahead(marker_index + 1) is Text(marker) &&
    gfm_task_marker_value(marker) &&
    ctx.peek_ahead(marker_index + 2) is RightBracket &&
    gfm_task_has_following_content(ctx, marker_index + 3) else {
    return false
  }
  let _ = ctx.node(@syntax.TaskListMarkerNode, () => {
    if marker_index == 1 {
      ctx.bump(@syntax.TextToken)
    }
    ctx.bump(@syntax.LeftBracketToken)
    ctx.bump(@syntax.TextToken)
    ctx.bump(@syntax.RightBracketToken)
  })
  true
}

///|
/// Parse list-item paragraph content, including lazy continuation lines.
fn parse_list_item_inline_content(
  ctx : Ctx,
  item : ListItemFlowContext,
  has_paragraph_content~ : Bool,
) -> Unit {
  ignore(try_parse_gfm_task_list_marker(ctx))
  parse_indexed_inline_container(ctx, () => {
    if has_paragraph_content {
      decide_paragraph_continuation(
        ctx,
        item.quote_context,
        Some(item.indents()),
      )
    } else {
      None
    }
  })
}

///|
fn parse_inline_thematic_break(ctx : Ctx) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, () => {
    while !(ctx.peek() is Newline) && ctx.peek() != EOF {
      match ctx.peek() {
        Text(_) => ctx.bump(@syntax.TextToken)
        Star => ctx.bump(@syntax.StarToken)
        _ => ctx.bump_as_error()
      }
    }
  })
}

///|
fn current_token_leading_indent(ctx : Ctx) -> Int32 {
  @line_metrics.count_leading_indent(ctx.current_text())
}

///|
fn current_list_marker_body_end_offset(ctx : Ctx) -> Int32? {
  let marker_text = ctx.current_text().to_owned()
  match ctx.peek() {
    ListMarker =>
      @line_metrics.list_marker_body_end_offset(marker_text, ordered=false)
    OrderedListMarker(_) =>
      @line_metrics.list_marker_body_end_offset(marker_text, ordered=true)
    _ => None
  }
}

///|
/// Whether the text at `offset` holds or precedes content on its line. The
/// lexer splits padding from content that opens with a delimiter or a block.
fn list_item_padding_precedes_content(ctx : Ctx, offset : Int32) -> Bool {
  ctx.peek_ahead(offset) is Text(text) &&
  (
    @line_metrics.has_non_blank_inline_content(text) ||
    !(ctx.peek_ahead(offset + 1) is (Newline | BlankLine | EOF))
  )
}

///|
fn list_padding_before_nested_block(ctx : Ctx, offset : Int32) -> Bool {
  ctx.peek_ahead(offset) is Text(text) &&
  !@line_metrics.has_non_blank_inline_content(text) &&
  ctx.peek_ahead(offset + 1)
  is (ListMarker
  | OrderedListMarker(_)
  | BlockQuoteMarker
  | HeadingMarker(_)
  | CodeFenceOpen(_, _)
  | HtmlBlockOpen(_))
}

///|
fn columns_after(text : StringView, start_column : Int32) -> Int32 {
  text.fold(init=start_column, (column, ch) => {
    match ch {
      '\t' => @line_metrics.next_tab_stop(column)
      _ => column + 1
    }
  })
}

///|
fn current_list_item_content_indent(
  ctx : Ctx,
  marker_start_column : Int32,
) -> Int32 {
  let marker_text = ctx.current_text().to_owned()
  let marker_end_column = columns_after(marker_text, marker_start_column)
  guard current_list_marker_body_end_offset(ctx) is Some(body_end) else {
    return marker_end_column + 1
  }
  let body_end_column = columns_after(
    marker_text[0:body_end].to_owned(),
    marker_start_column,
  )
  if setext_list_marker_line_ends_after_marker(ctx) {
    return body_end_column + 1
  }
  let marker_padding = marker_end_column - body_end_column
  let following_padding = match ctx.peek_ahead(1) {
    Text(text) if list_item_padding_precedes_content(ctx, 1) =>
      @line_metrics.leading_indent_columns_from(text, marker_end_column)
    _ => 0
  }
  let padding = marker_padding + following_padding
  if padding == 0 {
    body_end_column + 1
  } else if padding <= 4 {
    body_end_column + padding
  } else {
    body_end_column + 1
  }
}

///|
fn emit_current_token_with_actual_kind(ctx : Ctx) -> Unit {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
    ctx.peek().to_raw(),
  )
  ctx.bump(kind)
}

///|
fn emit_indented_code_line(ctx : Ctx) -> Unit {
  if ctx.peek() is (Indentation(_) | Text(_)) {
    ctx.bump(@syntax.IndentationToken)
  }
  while !at_line_end(ctx) {
    // The token of a closing fence holds its own line break.
    let ends_line = ctx.peek() is CodeFenceClose
    emit_current_token_with_actual_kind(ctx)
    if ends_line {
      break
    }
  }
}

///|
fn token_is_indented_code_leftover(token : @token.Token) -> Bool {
  match token {
    HtmlBlockOpen(_)
    | HtmlText(_)
    | CodeFenceOpen(_, _)
    | CodeText(_)
    | CodeFenceClose => true
    _ => false
  }
}

///|
/// HTML and fence openers may already have switched the lexer mode after a
/// four-space indent. Keep leftover same-line tokens inside the opener, but
/// only continue onto later lines that still meet the indent requirement.
fn indented_code_body_continues(ctx : Ctx, min_indent : Int32) -> Bool {
  match ctx.peek() {
    Indentation(_) => current_token_leading_indent(ctx) >= min_indent
    Newline | BlankLine => true
    _ if at_blank_raw_line(ctx) => true
    token if token_is_indented_code_leftover(token) =>
      current_token_leading_indent(ctx) >= min_indent
    _ => false
  }
}

///|
fn consume_indented_code_body(ctx : Ctx, min_indent : Int32) -> Unit {
  while indented_code_body_continues(ctx, min_indent) {
    match ctx.peek() {
      // Keep the kind: a blank break holds the line's trailing spaces.
      _ if at_line_break(ctx) => emit_current_token_with_actual_kind(ctx)
      // Blank lines belong to the code only if an indented line follows them.
      _ if at_blank_line(ctx) => {
        let continues = try_consume(ctx, () => {
          while at_blank_line(ctx) {
            consume_blank_line(ctx)
          }
          if indented_code_body_continues(ctx, min_indent) {
            Some(())
          } else {
            None
          }
        })
        guard continues is Some(_) else { break }
      }
      _ => emit_indented_code_line(ctx)
    }
  }
}

///|
fn parse_indented_code_block(ctx : Ctx, min_indent~ : Int32) -> Unit {
  node_with_key(ctx, @syntax.CodeBlockNode, IndentedCodeBlock(min_indent~), () => {
    emit_indented_code_line(ctx)
    consume_indented_code_body(ctx, min_indent)
  })
}

///|
fn parse_list_item_body(ctx : Ctx, item : ListItemFlowContext) -> Unit {
  let { content_indent, marker_end_column, .. } = item
  // Padding of five or more columns leaves one for the item; the rest makes
  // the line indented code, whatever it would open otherwise.
  if ctx.peek() is Text(text) &&
    list_item_padding_precedes_content(ctx, 0) &&
    marker_end_column +
    @line_metrics.leading_indent_columns_from(
      text,
      item.origin + marker_end_column,
    ) >=
    content_indent + 4 {
    match item.quote_context {
      Some(quote) =>
        parse_quoted_indented_code_block(ctx, content_indent + 4, quote)
      None => parse_indented_code_block(ctx, min_indent=content_indent + 4)
    }
    parse_list_item_flow(ctx, item)
    return
  }
  let mut start_column = item.origin + marker_end_column
  if list_padding_before_nested_block(ctx, 0) {
    // Padding belongs to the outer item, not to its first child.
    start_column = columns_after(ctx.current_text(), start_column)
    ctx.bump(@syntax.IndentationToken)
  }
  // The columns matter only for a list, whose later items sit on lines that
  // carry the quote's markers.
  if try_parse_list_item_block(
      ctx,
      item,
      { content: item.origin, marker_end: start_column, },
      first_item_column=item.content_indent,
    ) {
    parse_list_item_flow(ctx, item)
    return
  }
  let starts_reference_definition = current_line_is_link_reference_definition(
    ctx,
    item.quote_context,
    Some(item.indents()),
  )
  let has_paragraph_content = !starts_reference_definition &&
    list_item_line_starts_paragraph(ctx)
  let is_empty = at_line_end(ctx) ||
    (token_is_blank(ctx.peek()) && ctx.peek_ahead(1) is (Newline | EOF))
  if starts_reference_definition {
    parse_list_item_reference_definitions(ctx, item)
  } else if line_at_offset_is_thematic_break(ctx, 0) {
    parse_inline_thematic_break(ctx)
  } else if !(has_paragraph_content &&
    try_parse_list_item_setext_heading(ctx, item, prefixed=false)) {
    parse_list_item_inline_content(ctx, item, has_paragraph_content~)
  }
  // An item can begin with at most one blank line.
  if !(is_empty && next_list_item_line_is_blank(ctx, item)) {
    parse_list_item_flow(ctx, item)
  }
}

///|
fn try_parse_list_item_setext_heading(
  ctx : Ctx,
  item : ListItemFlowContext,
  prefixed~ : Bool,
) -> Bool {
  let candidate = SetextCandidate::{
    quote: item.quote_context,
    item: Some(item.indents()),
    prefixed,
  }
  candidate.try_parse_heading(ctx)
}

///|
/// A later paragraph of the item, or the heading that its text turns out to be.
fn parse_list_item_continuation_text(
  ctx : Ctx,
  item : ListItemFlowContext,
) -> Unit {
  let prefixed = ctx.peek() is Indentation(_)
  if !try_parse_list_item_setext_heading(ctx, item, prefixed~) {
    let _ = ctx.node(@syntax.ParagraphNode, () => {
      consume_paragraph_start(ctx, prefixed)
      parse_list_item_inline_content(ctx, item, has_paragraph_content=true)
      consume_newline(ctx)
    })
  }
}

///|
/// Parse a single list item: its marker followed by the item's content.
fn parse_list_item(
  ctx : Ctx,
  kind : ListKind,
  marker_start_column : Int32?,
  quote? : (BlockQuoteLineContext, QuoteColumns),
  enclosing? : ItemIndents,
) -> Unit {
  let ordered = kind is Ordered(_)
  let origin = quote.map_or(0, quote => quote.1.content)
  let marker_start_column = match (marker_start_column, quote) {
    (Some(column), _) => column
    (None, Some((_, columns))) => current_quoted_content_indent(ctx, columns)
    (None, None) => current_token_leading_indent(ctx)
  }
  // The origin decides how far tabs reach, and an edit in front of the quote
  // can move it without moving the item's relative column.
  with_container(
    ctx,
    parent => ListItem(parent~, ordered~, marker_start_column~, origin~),
    () => {
      let _ = ctx.node(@syntax.ListItemNode, () => {
        consume_line_prefix(ctx, ctx.peek() is Indentation(_))
        let marker_start = origin + marker_start_column
        let item = ListItemFlowContext::{
          content_indent: current_list_item_content_indent(ctx, marker_start) -
          origin,
          marker_end_column: columns_after(ctx.current_text(), marker_start) -
          origin,
          enclosing,
          quote_context: quote.map(quote => quote.0),
          origin,
        }
        ctx.bump(kind.marker_token())
        // Marker width affects every child block even if the item start is
        // unchanged.
        with_container(
          ctx,
          parent => {
            ListItemBody(
              parent~,
              marker_end_column=item.marker_end_column,
              content_indent=item.content_indent,
            )
          },
          () => parse_list_item_body(ctx, item),
        )
      })
    },
  )
}

///|
fn parse_thematic_break(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, () => {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.ThematicBreakToken)
    if ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
  })
}

///|
fn html_newline_run_continues(ctx : Ctx) -> Bool {
  for i = 1 {
    match ctx.peek_ahead(i) {
      HtmlText(_) => break true
      Newline => continue i + 1
      _ => break false
    }
  }
}

///|
fn consume_html_block_html_text_body(ctx : Ctx) -> Unit {
  while ctx.peek() is HtmlText(_) ||
        (ctx.peek() is Newline && html_newline_run_continues(ctx)) {
    match ctx.peek() {
      HtmlText(_) => ctx.bump(@syntax.HtmlTextToken)
      Newline => ctx.bump(@syntax.NewlineToken)
      _ => ()
    }
    if ctx.peek() is Newline && !(ctx.peek_ahead(1) is Newline) {
      ctx.bump(@syntax.NewlineToken)
    }
  }
}

///|
/// Consume one deferred HTML continuation line after its container prefix.
fn consume_deferred_html_line(ctx : Ctx) -> Unit {
  while !at_line_end(ctx) {
    ctx.bump(@syntax.TextToken)
  }
  consume_newline(ctx)
}

///|
fn consume_deferred_html_body(
  ctx : Ctx,
  container : HtmlBlockContainerContext,
) -> Unit {
  match container {
    HtmlRoot => consume_html_block_html_text_body(ctx)
    HtmlBlockQuote(quote) =>
      // A quoted blank line ends the HTML but not the quote around it.
      while try_consume(ctx, () => {
              guard quote.consume_prefix(ctx) is Some(_) &&
                !(ctx.peek() is BlankLine) else {
                return None
              }
              Some(())
            })
            is Some(_) {
        consume_deferred_html_line(ctx)
      }
    HtmlListItem(content_indent) =>
      while ctx.peek() is Indentation(_) &&
            current_token_leading_indent(ctx) >= content_indent {
        ctx.bump(@syntax.IndentationToken)
        consume_deferred_html_line(ctx)
      }
    HtmlQuotedListItem(quote, content_indent) =>
      // Unlike a paragraph, an HTML body cannot lazily leave its owning item.
      while try_consume(ctx, () => {
              guard quote.consume_prefix(ctx) is Some(columns) &&
                !(ctx.peek() is BlankLine) &&
                current_quoted_content_indent(ctx, columns) >= content_indent else {
                return None
              }
              Some(consume_line_prefix(ctx, ctx.peek() is Indentation(_)))
            })
            is Some(_) {
        consume_deferred_html_line(ctx)
      }
  }
}

///|
/// Root reuse is unsafe when an edit can reinterpret a raw body line as a
/// blockquote continuation and move the HTML block under that container.
fn root_html_block_reuse_is_context_free(ctx : Ctx, prefixed : Bool) -> Bool {
  ctx.lookahead(() => {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.HtmlBlockOpenToken)
    consume_newline(ctx)
    match ctx.peek() {
      HtmlText(line) =>
        !@line_metrics.line_starts_with_block_quote_marker(line, 0)
      _ => true
    }
  })
}

///|
fn parse_html_block(
  ctx : Ctx,
  container : HtmlBlockContainerContext,
  prefixed~ : Bool = false,
) -> Unit {
  guard ctx.peek_ahead(if prefixed { 1 } else { 0 }) is HtmlBlockOpen(line) else {
    abort("parse_html_block expected HtmlBlockOpen")
  }
  guard @lexer.classify_html_block_opening(line[:]) is Some(open_kind) else {
    abort("parse_html_block expected a classified HtmlBlockOpen")
  }
  let parse_body = fn() {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.HtmlBlockOpenToken)
    consume_newline(ctx)
    match open_kind {
      // Type 7 leaves LineStart after open, so body lines are ordinary tokens
      // until blank / EOF (deferred body under ModeLexer).
      Type7 if container is HtmlRoot => {
        while !(ctx.peek() is (BlankLine | EOF)) {
          match ctx.peek() {
            Newline => ctx.bump(@syntax.NewlineToken)
            HtmlText(_) => ctx.bump(@syntax.HtmlTextToken)
            _ => ctx.bump(@syntax.TextToken)
          }
        }
        return
      }
      Type6 | Type7 => consume_deferred_html_body(ctx, container)
      // Types 1–5: HtmlText body until closing delimiter (or EOF).
      Type1(_) | Until(_) => consume_html_block_html_text_body(ctx)
    }
    // When a delimiter-terminated block runs to end-of-document without finding
    // its closing tag, trailing blank lines are part of the block content, not
    // structural separators.
    while ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  }
  let may_reuse = container is HtmlRoot &&
    root_html_block_reuse_is_context_free(ctx, prefixed)
  node_with_key(ctx, @syntax.HtmlBlockNode, HtmlBlock(may_reuse~), parse_body)
}

///|
/// Parse a fenced code block: CodeFenceOpen, content lines, CodeFenceClose.
fn parse_code_block(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  node_with_key(ctx, @syntax.CodeBlockNode, FencedCodeBlock(prefixed~), () => {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.CodeFenceOpenToken)
    while !(ctx.peek() is (CodeFenceClose | EOF)) {
      match ctx.peek() {
        CodeText(_) => ctx.bump(@syntax.CodeTextToken)
        Newline => ctx.bump(@syntax.NewlineToken)
        BlankLine => ctx.bump(@syntax.BlankLineToken)
        _ => ctx.bump_as_error()
      }
    }
    if ctx.peek() is CodeFenceClose {
      ctx.bump(@syntax.CodeFenceCloseToken)
    }
    consume_newline(ctx)
  })
}

///|
/// Unlike an unquoted fence, the body ends where a line loses its quote prefix
/// or is indented less than the list item that owns the fence.
fn parse_quoted_code_block(
  ctx : Ctx,
  min_indent : Int32,
  quote : BlockQuoteLineContext,
  prefixed~ : Bool = false,
) -> Unit {
  let consume_body_line_prefix = () => {
    // The lexer keeps the markers in the text when the fence opened right
    // behind a list marker.
    if ctx.peek() is (CodeText(_) | CodeFenceClose | Newline) {
      return Some(())
    }
    guard quote.consume_prefix(ctx) is Some(columns) else { return None }
    match ctx.peek() {
      CodeText(text) if @line_metrics.has_non_blank_inline_content(text) &&
        current_quoted_content_indent(ctx, columns) < min_indent => None
      CodeText(_) | CodeFenceClose | Newline | EOF => Some(())
      _ => None
    }
  }
  node_with_key(
    ctx,
    @syntax.CodeBlockNode,
    QuotedFencedCodeBlock(physical_depth=quote.physical_depth(), min_indent~),
    () => {
      consume_line_prefix(ctx, prefixed)
      ctx.bump(@syntax.CodeFenceOpenToken)
      while true {
        if ctx.peek() is CodeText(_) {
          ctx.bump(@syntax.CodeTextToken)
        }
        if ctx.peek() is CodeFenceClose {
          ctx.bump(@syntax.CodeFenceCloseToken)
          consume_newline(ctx)
          break
        }
        guard ctx.peek() is Newline else { break }
        ctx.bump(@syntax.NewlineToken)
        guard try_consume(ctx, consume_body_line_prefix) is Some(_) else {
          break
        }
      }
    },
  )
}

///|
/// Blockquote-owned indented code. The caller has established the first line's
/// indentation. Further lines must retain the complete quote prefix and the
/// code's relative indent; unmarked breaks stop it (CommonMark examples 236,
/// 252). Quoted blanks belong to the code only if an indented line follows them.
fn parse_quoted_indented_code_block(
  ctx : Ctx,
  min_indent : Int32,
  quote : BlockQuoteLineContext,
) -> Unit {
  let consume_prefix = () => {
    consume_quoted_line_prefix(ctx, quote, min_indent, _ => {
      ctx.peek() is Indentation(_) ||
      token_is_indented_code_leftover(ctx.peek())
    })
  }
  // An edit just after this node can change the quote-owned continuation.
  node_with_key(
    ctx,
    @syntax.CodeBlockNode,
    QuotedIndentedCodeBlock(min_indent~, depth=quote.depth),
    () => {
      while true {
        emit_indented_code_line(ctx)
        if at_line_break(ctx) {
          // Keep the kind: a blank break holds the line's trailing spaces.
          emit_current_token_with_actual_kind(ctx)
        }
        guard try_consume(ctx, consume_prefix) is Some(_) else { break }
      }
    },
  )
}
