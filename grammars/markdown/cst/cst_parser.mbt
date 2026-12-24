///|
type Ctx = @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]

///|
let markdown_root_reuse_scope : @loom.ReuseScope = @loom.ReuseScope((0, 0))

///|
/// Root entry point for the Markdown parser.
fn parse_root(ctx : Ctx) -> Unit {
  ctx.with_reuse_scope(markdown_root_reuse_scope, fn() {
    parse_markdown_document_blocks(ctx)
  })
}

///|
/// Reuse keys mirror the recursive physical ownership state. Integer tags
/// distinguish grammar entry roles; values remain source-independent.
fn BlockQuotePrefixOwnership::reuse_scope(
  self : BlockQuotePrefixOwnership,
) -> @loom.ReuseScope {
  match self {
    Root => @loom.ReuseScope((1, 0))
    ListOwned(indent) => @loom.ReuseScope((2, indent))
    QuotedListOwned(quote, indent) =>
      @loom.ReuseScope((3, indent), parent=quote.reuse_scope())
  }
}

///|
fn BlockQuoteLineContext::reuse_scope(
  self : BlockQuoteLineContext,
) -> @loom.ReuseScope {
  @loom.ReuseScope((4, self.depth), parent=self.ownership.reuse_scope())
}

///|
/// Consume the complete run of quote markers this context owns on the current
/// line. Only the first marker is subject to the outer ownership band. The
/// result describes the innermost marker.
fn BlockQuoteLineContext::consume_prefix(
  self : BlockQuoteLineContext,
  ctx : Ctx,
) -> QuoteColumns? {
  let mut columns = { content: 0, marker_end: 0, }
  for index in 0..<self.depth {
    let owner = if index == 0 { self.ownership } else { Root }
    guard consume_current_block_quote_marker(ctx, owner) is Some(next) else {
      return None
    }
    columns = next
  }
  Some(columns)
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
/// Consume the indentation that precedes a block's opening token when the
/// caller has established that the line is indented.
fn consume_line_prefix(ctx : Ctx, prefixed : Bool) -> Unit {
  if prefixed {
    ctx.bump(@syntax.IndentationToken)
  }
}

///|
fn consume_newline(ctx : Ctx) -> Unit {
  if ctx.peek() is Newline {
    ctx.bump(@syntax.NewlineToken)
  }
}

///|
fn at_line_end(ctx : Ctx) -> Bool {
  ctx.peek() is (Newline | BlankLine | EOF)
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
  HtmlBlockQuote
  HtmlListItem(Int32)
  HtmlQuotedListItem(BlockQuoteLineContext, Int32)
}

///|
/// Physical quote-prefix ownership, separate from item-relative indentation.
/// Quoted items consume their enclosing quote before checking their own band.
priv enum BlockQuotePrefixOwnership {
  Root
  ListOwned(Int32)
  QuotedListOwned(BlockQuoteLineContext, Int32)
}

///|
fn BlockQuotePrefixOwnership::accepts_marker_indent(
  self : BlockQuotePrefixOwnership,
  columns : Int32,
) -> Bool {
  match self {
    Root => columns <= 3
    ListOwned(min_indent) => columns >= min_indent && columns < min_indent + 4
    QuotedListOwned(_, min_indent) =>
      columns >= min_indent && columns < min_indent + 4
  }
}

///|
/// Quote context an inner list item needs to consume its own continuation
/// lines: which indent band the enclosing quote accepts and how many markers
/// each continuation line carries.
priv struct BlockQuoteLineContext {
  ownership : BlockQuotePrefixOwnership
  depth : Int32
}

///|
/// Both quote parsers carry physical layout and effective depth into child nodes.
/// Prefix ownership is already part of the enclosing quote's context.
fn block_quote_content_reuse_scope(
  columns : QuoteColumns,
  depth : Int32,
) -> @loom.ReuseScope {
  @loom.ReuseScope((60, columns.marker_end, columns.content, depth))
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
fn prefixed_root_block_starts(ctx : Ctx) -> Bool {
  match ctx.peek() {
    Indentation(_) if current_token_leading_indent(ctx) <= 3 =>
      match ctx.peek_ahead(1) {
        ListMarker | OrderedListMarker(_) =>
          ctx.lookahead(() => {
            ctx.bump(@syntax.IndentationToken)
            token_breaks_paragraph_after_newline(ctx.peek()) &&
            !setext_list_marker_line_ends_after_marker(ctx)
          })
        ThematicBreak
        | HeadingMarker(_)
        | BlockQuoteMarker
        | CodeFenceOpen(_, _)
        | HtmlBlockOpen(_) => true
        _ => false
      }
    _ => false
  }
}

///|
fn next_prefix_requires_root_block_dispatch(ctx : Ctx) -> Bool {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    prefixed_root_block_starts(ctx)
  })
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
fn observe_root_block_start(ctx : Ctx) -> BlockLineFacts {
  let current = ctx.peek()
  let current_fact = if current_line_is_link_reference_definition(ctx) {
    FactReferenceDefinition
  } else {
    block_token_fact(current)
  }
  let current_indent = match current {
    ListMarker | OrderedListMarker(_) =>
      current_list_marker_indent(ctx).map_or(-1, indent => indent)
    BlockQuoteMarker | HtmlBlockOpen(_) => current_token_leading_indent(ctx)
    Indentation(_) => current_token_leading_indent(ctx)
    _ => 0
  }
  let prefixed = current is Indentation(_) && current_indent < 4
  let after_prefix = if prefixed {
    block_token_fact(ctx.peek_ahead(1))
  } else {
    FactInline
  }
  BlockStart(BlockStartFacts::{
    current: current_fact,
    after_prefix,
    current_indent,
    prefixed,
  })
}

///|
fn parse_over_indented_html_paragraph(ctx : Ctx) -> Unit {
  // Consume all remaining HtmlText lines so the lexer's HTML mode doesn't
  // leave unconsumed tokens in the stream.
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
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
    StartReferenceDefinition => parse_link_reference_definition(ctx)
    StartIndentedCode => parse_indented_code_block(ctx, 4)
    StartIndentedMarkerCode =>
      parse_indented_code_block_from_current_line(ctx, min_indent=4)
    StartParagraph(prefixed) => {
      let candidate = SetextCandidate::root(ctx, prefixed~)
      if !candidate.is_plausible(ctx) || !candidate.try_parse(ctx) {
        parse_paragraph(ctx, prefixed~)
      }
    }
    StartMarkerParagraph => {
      ctx.bump(@syntax.TextToken)
      parse_paragraph(ctx)
    }
    StartOverIndentedHtmlParagraph => parse_over_indented_html_paragraph(ctx)
    ConsumeBlankLine => ctx.bump(@syntax.BlankLineToken)
    ConsumeNewline => ctx.bump(@syntax.NewlineToken)
    EndOfInput => ()
    SetextUnderline => abort("setext underline is not a root block action")
  }
}

///|

///|
/// Parse a single block. Dispatches based on the current token.
fn parse_block(ctx : Ctx) -> Unit {
  if current_line_has_invalid_reference_definition_angle_destination(ctx) {
    parse_invalid_reference_definition_angle_destination_paragraph(ctx)
    return
  }
  let transition = decide_block_container(
    root_block_container_state(ParagraphMode, false),
    observe_root_block_start(ctx),
  )
  match transition.decision {
    StartBlock(action) => execute_root_block_start(ctx, action)
    Decline => abort("root block decision declined complete facts")
    _ => abort("root block decision returned a continuation")
  }
}

///|
fn decide_setext_continuation(
  ctx : Ctx,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_root_continuation_line(ctx, SetextMode)
}

///|
/// A paragraph that may turn out to be a Setext heading. The candidate scan and
/// the real parse read the same policy, continuation rule and underline
/// constraints from this value, so they cannot drift apart.
priv struct SetextCandidate {
  policy : InlineParsePolicy
  decide : () -> ContinuationDecision[BlockContinuationAction]
  prefixed : Bool
  allow_list_marker : Bool
  min_indent : Int32
}

///|
fn SetextCandidate::root(ctx : Ctx, prefixed~ : Bool) -> SetextCandidate {
  {
    policy: SetextHeading,
    decide: () => decide_setext_continuation(ctx),
    prefixed,
    allow_list_marker: true,
    min_indent: 0,
  }
}

///|
fn SetextCandidate::list_item(
  ctx : Ctx,
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> SetextCandidate {
  {
    policy: ListItemSetextHeading(allow_ordered_marker),
    decide: () => {
      decide_list_item_setext_continuation(
        ctx,
        content_indent,
        allow_ordered_marker~,
      )
    },
    prefixed: false,
    allow_list_marker: false,
    min_indent: content_indent,
  }
}

///|
fn SetextCandidate::underline_follows(
  self : SetextCandidate,
  ctx : Ctx,
) -> Bool {
  setext_underline_depth_after_newline(
    ctx,
    allow_list_marker=self.allow_list_marker,
    min_indent=self.min_indent,
  )
  is Some(_)
}

///|
/// Avoids a full indexed inline parse and rollback for ordinary paragraphs.
/// False positives are safe because the full parser validates candidates;
/// false negatives would change document structure.
fn SetextCandidate::is_plausible(self : SetextCandidate, ctx : Ctx) -> Bool {
  ctx.lookahead(() => {
    consume_line_prefix(ctx, self.prefixed)
    while true {
      while !token_is_inline_end(ctx.peek(), self.policy) {
        emit_current_token_with_actual_kind(ctx)
      }
      guard ctx.peek() is Newline else { return false }
      if self.underline_follows(ctx) {
        return true
      }
      match (self.decide)() {
        Continue(action) => InlineContinuationAction::apply(action, ctx)
        Stop => return false
      }
    } nobreak {
      false
    }
  })
}

///|
fn SetextCandidate::try_parse(self : SetextCandidate, ctx : Ctx) -> Bool {
  try_parse_setext_heading_node(
    ctx,
    self.policy,
    self.decide,
    prefixed=self.prefixed,
    () => {
      guard self.underline_follows(ctx) else { return false }
      ctx.bump(@syntax.NewlineToken)
      true
    },
  )
}

///|
/// Shared heading-node transaction. `consume_underline_prefix` consumes what
/// precedes the underline on its own line, or declines when none follows. The
/// underline stays a distinct token so lowering can recover heading depth.
fn[T : InlineContinuationAction] try_parse_setext_heading_node(
  ctx : Ctx,
  policy : InlineParsePolicy,
  decide : () -> ContinuationDecision[T],
  prefixed~ : Bool = false,
  consume_underline_prefix : () -> Bool,
) -> Bool {
  ctx.try_parse(fn() raise @loom.Backtrack {
    let _ = ctx.node(@syntax.HeadingNode, fn() raise @loom.Backtrack {
      consume_line_prefix(ctx, prefixed)
      parse_indexed_inline_container(ctx, policy, decide)
      guard consume_underline_prefix() else { raise @loom.Backtrack }
      emit_setext_underline_line(ctx)
    })
  })
  is Some(_)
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
  let _ = ctx.node(@syntax.HeadingNode, fn() {
    consume_line_prefix(ctx, prefixed)
    ctx.bump(@syntax.AtxHeadingMarkerToken)
    parse_indexed_inline_container_without_continuation(ctx, LineBound)
    consume_newline(ctx)
  })
}

///|
fn observe_continuation_prefix(
  ctx : Ctx,
  offset : Int32,
) -> ContinuationPrefixKind {
  let next = ctx.peek_ahead(offset)
  match next {
    Indentation(_) =>
      match ctx.peek_ahead(offset + 1) {
        // Four or more columns cannot interrupt a paragraph, so these
        // markers continue it as text, as in `ab\n    > q`.
        ThematicBreak
        | ListMarker
        | OrderedListMarker(_)
        | HeadingMarker(_)
        | BlockQuoteMarker
        | HtmlBlockOpen(_) => IndentedStructuralPrefix
        _ => NoPrefix
      }
    ListMarker | OrderedListMarker(_) => ListMarkerPrefix
    HtmlBlockOpen(line) if !html_block_open_interrupts_paragraph(line) =>
      InlineHtmlPrefix
    _ => NoPrefix
  }
}

///|
/// The lexer emits nested block markers after a same-line list marker. Once
/// a continuation line's leading marker is paragraph text, the markers after
/// it on that line are text too: in `a\n    + - b` the `- ` cannot start a
/// list in the middle of the paragraph.
fn emit_same_line_prefix_tail_as_text(ctx : Ctx) -> Unit {
  while true {
    match ctx.peek() {
      ListMarker | OrderedListMarker(_) | BlockQuoteMarker | HeadingMarker(_) =>
        ctx.bump(@syntax.TextToken)
      Text(text) if !@line_metrics.has_non_blank_inline_content(text) &&
        ctx.peek_ahead(1)
        is (ListMarker
        | OrderedListMarker(_)
        | BlockQuoteMarker
        | HeadingMarker(_)) => ctx.bump(@syntax.TextToken)
      _ => break
    }
  }
}

///|
fn emit_paragraph_continuation_prefix(
  ctx : Ctx,
  kind : ContinuationPrefixKind,
) -> Unit {
  match kind {
    IndentedStructuralPrefix => {
      ctx.bump(@syntax.TextToken)
      if ctx.peek() is HtmlBlockOpen(_) {
        let _ = ctx.node(@syntax.InlineHtmlNode, fn() {
          ctx.bump(@syntax.TextToken)
        })
      } else {
        ctx.bump(@syntax.TextToken)
        emit_same_line_prefix_tail_as_text(ctx)
      }
    }
    ListMarkerPrefix => {
      ctx.bump(@syntax.TextToken)
      emit_same_line_prefix_tail_as_text(ctx)
    }
    // Non-interrupting open lines are raw inline HTML inside the paragraph,
    // not escaped text (CommonMark 148/187).
    InlineHtmlPrefix =>
      ignore(
        ctx.node(@syntax.InlineHtmlNode, fn() { ctx.bump(@syntax.TextToken) }),
      )
    NoPrefix => ()
  }
}

///|
fn continuation_decision_from_transition(
  transition : BlockTransition,
) -> ContinuationDecision[BlockContinuationAction] {
  match transition.decision {
    ContinueParagraph(action) => {
      guard transition.next_state.paragraph_open else {
        abort("continuation decision closed its paragraph state")
      }
      Continue(action)
    }
    StopParagraph(next) => {
      guard !transition.next_state.paragraph_open else {
        abort("stop decision retained its paragraph state")
      }
      match next {
        Some(_) | None => Stop
      }
    }
    Decline => Stop
    StartBlock(_) => abort("continuation facts produced a block-start decision")
  }
}

///|
impl InlineContinuationAction for BlockContinuationAction with fn apply(
  self,
  ctx,
) {
  match self {
    ContinueNoPrefix => ctx.bump(@syntax.NewlineToken)
    ContinueIndentedStructuralPrefix => {
      ctx.bump(@syntax.NewlineToken)
      emit_paragraph_continuation_prefix(ctx, IndentedStructuralPrefix)
    }
    ContinueListMarkerPrefix => {
      ctx.bump(@syntax.NewlineToken)
      emit_paragraph_continuation_prefix(ctx, ListMarkerPrefix)
    }
    ContinueInlineHtmlPrefix => {
      ctx.bump(@syntax.NewlineToken)
      emit_paragraph_continuation_prefix(ctx, InlineHtmlPrefix)
    }
    ContinueIndentationPrefix => {
      ctx.bump(@syntax.NewlineToken)
      ctx.bump(@syntax.IndentationToken)
      match ctx.peek() {
        ListMarker | OrderedListMarker(_) | HeadingMarker(_) => {
          ctx.bump(@syntax.TextToken)
          emit_same_line_prefix_tail_as_text(ctx)
        }
        _ => ()
      }
    }
    ContinueOrderedMarkerAsText => {
      ctx.bump(@syntax.NewlineToken)
      ctx.bump(@syntax.TextToken)
      emit_same_line_prefix_tail_as_text(ctx)
    }
    ContinueQuoteMarker(prefix) => {
      ctx.bump(@syntax.NewlineToken)
      match ctx.peek() {
        Indentation(_) if ctx.peek_ahead(1) is BlockQuoteMarker =>
          ctx.bump(@syntax.IndentationToken)
        _ => ()
      }
      ctx.bump(@syntax.BlockQuoteMarkerToken)
      emit_paragraph_continuation_prefix(ctx, prefix)
    }
    ContinueQuoteLazy(prefix) => {
      ctx.bump(@syntax.NewlineToken)
      emit_paragraph_continuation_prefix(ctx, prefix)
    }
  }
}

///|
fn next_token_after_newline_is_lone_list_marker(ctx : Ctx) -> Bool {
  match ctx.peek_ahead(1) {
    ListMarker | OrderedListMarker(_) =>
      ctx.lookahead(() => {
        ctx.bump(@syntax.NewlineToken)
        setext_list_marker_line_ends_after_marker(ctx)
      })
    _ => false
  }
}

///|
fn next_line_is_over_indented_atx(ctx : Ctx, next : @token.Token) -> Bool {
  match next {
    Indentation(text) if @line_metrics.count_leading_indent(text) >= 4 =>
      ctx.peek_ahead(2) is HeadingMarker(_)
    _ => false
  }
}

///|
fn decide_root_paragraph_continuation(
  ctx : Ctx,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_root_continuation_line(ctx, ParagraphMode)
}

///|
/// Setext mode only looks for an underline or a hard stop; the finer facts
/// about how a line rejoins the text matter to paragraphs alone.
fn decide_root_continuation_line(
  ctx : Ctx,
  mode : BlockContinuationMode,
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let paragraph_line = at_newline && mode is ParagraphMode
  let next = ctx.peek_ahead(1)
  let facts = RootContinuation(RootContinuationFacts::{
    next: block_token_fact(next),
    at_newline,
    setext_underline: at_newline &&
    mode is SetextMode &&
    setext_underline_depth_after_newline(
      ctx,
      allow_list_marker=true,
      min_indent=0,
    )
    is Some(_),
    prefixed_block_start: paragraph_line &&
    next_prefix_requires_root_block_dispatch(ctx),
    lone_list_marker: paragraph_line &&
    next_token_after_newline_is_lone_list_marker(ctx),
    next_breaks_paragraph: token_breaks_paragraph_after_newline(next),
    over_indented_atx: paragraph_line &&
    next_line_is_over_indented_atx(ctx, next),
    prefix: if paragraph_line {
      observe_continuation_prefix(ctx, 1)
    } else {
      NoPrefix
    },
  })
  continuation_decision_from_transition(
    decide_block_container(root_block_container_state(mode, true), facts),
  )
}

///|
/// Parse a paragraph: inline content possibly spanning multiple lines.
/// Continues across Newline tokens if the next token is not a block marker.
fn parse_paragraph(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  parse_paragraph_node(
    ctx,
    () => decide_root_paragraph_continuation(ctx),
    prefixed~,
  )
}

///|
/// Paragraph node shell; the caller owns the container's continuation rule.
fn[T : InlineContinuationAction] parse_paragraph_node(
  ctx : Ctx,
  decide : () -> ContinuationDecision[T],
  prefixed~ : Bool = false,
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    consume_line_prefix(ctx, prefixed)
    parse_indexed_inline_container(ctx, Paragraph, decide)
    consume_newline(ctx)
  })
}

///|
fn block_quote_marker_offset_after_newline(
  ctx : Ctx,
  next : @token.Token,
) -> Int32? {
  match next {
    BlockQuoteMarker => Some(2)
    Indentation(text) if @line_metrics.count_indent_columns(
        text,
        0,
        text.length(),
      ) <=
      3 &&
      ctx.peek_ahead(2) is BlockQuoteMarker => Some(3)
    _ => None
  }
}

///|
fn block_quote_prefixed_block_start(ctx : Ctx) -> Bool {
  ctx.peek_ahead(1) is Indentation(_) &&
  ctx.peek_ahead(2) is CodeFenceOpen(_, _)
}

///|
fn decide_block_quote_paragraph_continuation(
  ctx : Ctx,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_block_quote_continuation_line(ctx, ParagraphMode)
}

///|
/// Only an open paragraph can continue lazily, so the unquoted-line facts are
/// observed in paragraph mode alone.
fn decide_block_quote_continuation_line(
  ctx : Ctx,
  mode : BlockContinuationMode,
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let next = ctx.peek_ahead(1)
  let marker_offset = if at_newline {
    block_quote_marker_offset_after_newline(ctx, next)
  } else {
    None
  }
  let lazy_line = at_newline && mode is ParagraphMode
  let facts = BlockQuoteContinuation(BlockQuoteContinuationFacts::{
    at_newline,
    setext_underline: at_newline &&
    mode is SetextMode &&
    quoted_setext_underline_depth_after_newline(ctx) is Some(_),
    marked_line_continues: marker_offset is Some(offset) &&
    token_continues_paragraph_after_softbreak(ctx.peek_ahead(offset)),
    marked_prefix: match marker_offset {
      Some(offset) => observe_continuation_prefix(ctx, offset)
      None => NoPrefix
    },
    unquoted_line_continues: lazy_line &&
    marker_offset is None &&
    !block_quote_prefixed_block_start(ctx) &&
    token_continues_paragraph_after_softbreak(next),
    unquoted_prefix: if lazy_line {
      observe_continuation_prefix(ctx, 1)
    } else {
      NoPrefix
    },
    unquoted_thematic_break: lazy_line &&
    marker_offset is None &&
    next_unquoted_line_is_thematic_break(ctx),
  })
  continuation_decision_from_transition(
    decide_block_container(block_quote_container_state(mode), facts),
  )
}

///|
/// A list item inside a blockquote keeps the quote's line structure: a
/// following quoted line that continues a paragraph belongs to the item's
/// open paragraph, and an unquoted line is a lazy continuation. The item only
/// declines continuation while it has no paragraph content to continue.
fn decide_block_quote_list_item_continuation(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
  has_paragraph_content : Bool,
) -> ContinuationDecision[RepeatedNestedBlockQuoteContinuation] {
  if has_paragraph_content &&
    !quoted_list_item_next_line_starts_block(ctx, quote) {
    repeated_nested_block_quote_paragraph_continuation(ctx, quote)
  } else {
    Stop
  }
}

///|
fn decide_block_quote_heading_continuation(
  ctx : Ctx,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_block_quote_continuation_line(ctx, SetextMode)
}

///|
fn try_parse_block_quote_setext_heading(ctx : Ctx) -> Bool {
  try_parse_setext_heading_node(
    ctx,
    Paragraph,
    () => decide_block_quote_heading_continuation(ctx),
    () => {
      guard quoted_setext_underline_depth_after_newline(ctx) is Some(_) else {
        return false
      }
      ctx.bump(@syntax.NewlineToken)
      ctx.bump(@syntax.BlockQuoteMarkerToken)
      true
    },
  )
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
    consume_quoted_line_prefix(ctx, quote, columns => {
      at_quoted_list_item(ctx, kind, min_indent, columns)
    })
  })
}

///|
/// A list inside a blockquote: every physical line carries the quote prefix,
/// and each item's paragraph continuation follows the quote's line rule.
fn parse_quoted_list(
  ctx : Ctx,
  min_indent : Int32,
  columns : QuoteColumns,
  quote : BlockQuoteLineContext,
) -> Unit {
  guard current_list_kind(ctx) is Some(kind) else { return }
  let scope_tag = match kind {
    Unordered(_) => 10
    Ordered(_) => 11
  }
  ctx.with_reuse_scope(
    @loom.ReuseScope(
      (scope_tag, columns.content, columns.marker_end, quote.depth),
    ),
    fn() {
      let _ = ctx.node(kind.node_kind(), fn() {
        guard at_quoted_list_item(ctx, kind, min_indent, columns) else {
          return
        }
        while true {
          parse_list_item(ctx, kind, None, quote=Some(quote))
          guard try_consume_quoted_list_item_separator(
              ctx, kind, min_indent, quote,
            )
            is Some(_) else {
            break
          }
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
fn current_block_quote_marker_columns(ctx : Ctx) -> QuoteColumns {
  let marker_text = ctx.current_text()
  let start_column = current_token_start_column(ctx)
  let marker_end = columns_after(marker_text, start_column)
  let content = match marker_text.find(">") {
    Some(offset) =>
      columns_after(marker_text[:offset + 1], start_column) +
      (if offset + 1 < marker_text.length() { 1 } else { 0 })
    None => marker_end
  }
  { content, marker_end, }
}

///|
fn current_token_start_column(ctx : Ctx) -> Int32 {
  let text = ctx.current_text()
  let token_start = text.start_offset()
  let source = text.data()
  @line_metrics.count_indent_columns(
    source,
    @line_metrics.line_start_offset_before(source, token_start),
    token_start,
  )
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
fn parse_block_quote_after_marker(
  ctx : Ctx,
  columns : QuoteColumns,
  quote : BlockQuoteLineContext,
) -> Unit {
  match ctx.peek() {
    _ if current_line_is_link_reference_definition(ctx) =>
      parse_link_reference_definition(ctx)
    _ if current_quoted_list_marker_indent(ctx, columns) is Some(indent) &&
      indent <= 3 => parse_quoted_list(ctx, 0, columns, quote)
    ThematicBreak => parse_thematic_break(ctx)
    HeadingMarker(_) => parse_heading(ctx)
    ListMarker | OrderedListMarker(_) =>
      parse_quoted_indented_code_block(ctx, 4, quote)
    BlockQuoteMarker => parse_block_quote(ctx, quote.ownership)
    CodeFenceOpen(_, _) => parse_quoted_code_block(ctx, quote)
    Indentation(_) if current_quoted_content_indent(ctx, columns) >= 4 =>
      parse_quoted_indented_code_block(ctx, 4, quote)
    Indentation(_) =>
      match ctx.peek_ahead(1) {
        ThematicBreak => parse_thematic_break(ctx, prefixed=true)
        HeadingMarker(_) => parse_heading(ctx, prefixed=true)
        BlockQuoteMarker => parse_block_quote(ctx, quote.ownership)
        CodeFenceOpen(_, _) =>
          parse_quoted_code_block(ctx, quote, prefixed=true)
        HtmlBlockOpen(_) => parse_html_block(ctx, HtmlBlockQuote, prefixed=true)
        _ => parse_repeated_nested_block_quote_paragraph(ctx, quote)
      }
    HtmlBlockOpen(_) => parse_html_block(ctx, HtmlBlockQuote)
    Newline => ctx.bump(@syntax.NewlineToken)
    BlankLine => ctx.bump(@syntax.BlankLineToken)
    EOF => ()
    _ =>
      if !try_parse_block_quote_setext_heading(ctx) {
        parse_repeated_nested_block_quote_paragraph(ctx, quote)
      }
  }
}

///|
/// The indentation's width depends on its physical start column once it
/// holds a tab, as after `> ` in `> \t> a`, so measure it from there.
fn prefixed_block_quote_marker(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> Bool {
  guard ctx.peek() is Indentation(_) && ctx.peek_ahead(1) is BlockQuoteMarker else {
    return false
  }
  let start_column = current_token_start_column(ctx)
  ownership.accepts_marker_indent(
    columns_after(ctx.current_text(), start_column) - start_column,
  )
}

///|
fn consume_block_quote_child_separator(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
) -> Unit {
  if ctx.peek() is Newline &&
    ctx.lookahead(() => {
      ctx.bump(@syntax.NewlineToken)
      consume_current_block_quote_marker(ctx, ownership) is Some(_)
    }) {
    ctx.bump(@syntax.NewlineToken)
  }
}

///|
fn parse_block_quote(
  ctx : Ctx,
  ownership : BlockQuotePrefixOwnership,
  prefixed~ : Bool = false,
) -> Unit {
  let scope = @loom.ReuseScope(
    (20, if prefixed { 1 } else { 0 }),
    parent=ownership.reuse_scope(),
  )
  ctx.with_reuse_scope(scope, fn() {
    // A list item owns its content indentation, so carry it as the min indent
    // of the owned prefix accepted on subsequent physical lines of the quote.
    if try_parse_repeated_nested_block_quote(ctx, ownership, prefixed~) {
      return
    }
    let quote = BlockQuoteLineContext::{ ownership, depth: 1, }
    let _ = ctx.node(@syntax.BlockQuoteNode, fn() {
      // A list item owns its content indentation, which can exceed the root
      // blockquote limit of three columns. Consume that structural prefix inside
      // the quote before entering the marker loop; otherwise this parser returns
      // successfully without advancing and its caller repeats forever.
      consume_line_prefix(ctx, prefixed)
      let mut marker = consume_current_block_quote_marker(ctx, Root)
      guard marker is Some(_) else {
        abort("blockquote parser requires its owned marker")
      }
      while marker is Some(columns) {
        ctx.with_reuse_scope(block_quote_content_reuse_scope(columns, 1), () => {
          parse_block_quote_after_marker(ctx, columns, quote)
        })
        consume_block_quote_child_separator(ctx, ownership)
        marker = consume_current_block_quote_marker(ctx, ownership)
      }
    })
  })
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
  first_item_column~ : Int32? = None,
) -> Unit {
  guard current_list_kind(ctx) is Some(kind) else { return }
  let scope_tag = match kind {
    Unordered(_) => 40
    Ordered(_) => 42
  }
  let continuation_min_indent = first_item_column.unwrap_or(min_indent)
  ctx.with_reuse_scope(
    @loom.ReuseScope((scope_tag, min_indent, first_item_column.unwrap_or(-1))),
    fn() {
      let _ = ctx.node(kind.node_kind(), fn() {
        for column = first_item_column, min_indent = min_indent
            at_list_item(ctx, kind, min_indent)
            column = None, min_indent = continuation_min_indent {
          parse_list_item(ctx, kind, column)
          consume_list_item_separator(ctx, kind, continuation_min_indent)
        }
      })
    },
  )
}

///|
fn parse_nested_list_at_current_marker(
  ctx : Ctx,
  content_indent : Int32,
) -> Bool {
  guard in_marker_band(current_list_marker_indent(ctx), content_indent) &&
    current_list_kind(ctx) is Some(_) else {
    return false
  }
  parse_list(ctx, content_indent)
  true
}

///|
fn next_list_marker_indent(ctx : Ctx) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    if ctx.peek() is Indentation(_) &&
      !(ctx.peek_ahead(1) is (ListMarker | OrderedListMarker(_))) {
      None
    } else {
      current_list_marker_indent(ctx)
    }
  })
}

///|
fn parse_nested_list_item_flow(ctx : Ctx, content_indent : Int32) -> Bool {
  let mut consumed = false
  while true {
    if ctx.peek() is Newline {
      guard in_marker_band(next_list_marker_indent(ctx), content_indent) else {
        break
      }
      ctx.bump(@syntax.NewlineToken)
    }
    guard parse_nested_list_at_current_marker(ctx, content_indent) else {
      break
    }
    consumed = true
  }
  consumed
}

///|
fn text_leading_space_char_count(text : String) -> Int32 {
  text.length() - text.trim_start(chars=" "[:]).length()
}

///|
fn token_can_start_list_item_continuation_paragraph(
  token : @token.Token,
  content_indent : Int32,
) -> Bool {
  match token {
    Text(text) => text_leading_space_char_count(text) >= content_indent
    _ => !is_block_boundary(token) && content_indent <= 0
  }
}

///|
fn token_can_continue_list_item_paragraph_after_newline(
  token : @token.Token,
  allow_ordered_marker~ : Bool,
) -> Bool {
  match token {
    Text(text) => @line_metrics.has_non_blank_inline_content(text)
    _ =>
      token_can_start_lazy_list_item_continuation(token, allow_ordered_marker~)
  }
}

///|
/// Immutable facts shared by list-item continuation decisions. ParserContext
/// effects remain in the functions below; this keeps their call sites small
/// without exposing a new public parser API.
priv struct ListItemFlowContext {
  content_indent : Int32
  marker_end_column : Int32
  allow_ordered_marker : Bool
  quote_context : BlockQuoteLineContext?
}

///|
fn try_continue_empty_list_item_after_newline(
  ctx : Ctx,
  context : ListItemFlowContext,
) -> Bool {
  guard ctx.peek() is Newline else { return false }
  let starts_continuation = token_can_start_list_item_continuation_paragraph(
      ctx.peek_ahead(1),
      context.content_indent,
    ) ||
    (
      next_indented_text_indent_after_newline(ctx) is Some(indent) &&
      indent >= context.content_indent
    )
  let is_prefixed_thematic_break = ctx.peek_ahead(1) is Indentation(text) &&
    @line_metrics.count_indent_columns(text, 0, text.length()) <
    context.content_indent + 4 &&
    ctx.peek_ahead(2) is ThematicBreak
  guard starts_continuation && !is_prefixed_thematic_break else { return false }
  ctx.bump(@syntax.NewlineToken)
  if current_line_is_link_reference_definition(ctx) {
    parse_link_reference_definition(ctx)
  } else if !try_parse_list_item_indented_flow(
      ctx,
      context,
      context.content_indent + 4,
    ) {
    parse_list_item_prefixed_paragraph(ctx, context)
  }
  true
}

///|
fn try_continue_list_item_after_blank_line(
  ctx : Ctx,
  context : ListItemFlowContext,
  allow_paragraph_continuation~ : Bool,
) -> Bool {
  guard ctx.peek() is BlankLine ||
    (ctx.peek() is Newline && ctx.peek_ahead(1) is BlankLine) else {
    return false
  }
  let content_indent = context.content_indent
  ctx.try_parse(fn() raise @loom.Backtrack {
    consume_newline(ctx)
    while ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
    match ctx.peek() {
      BlockQuoteMarker if current_token_text_has_min_leading_spaces(
          ctx, content_indent,
        ) => parse_block_quote(ctx, ListOwned(content_indent))
      Indentation(_) if prefixed_list_item_block_starts(ctx, content_indent) =>
        parse_list_item_prefixed_block(ctx, content_indent)
      Indentation(_) => {
        let indent = current_token_leading_indent(ctx)
        if indent >= context.marker_end_column + 4 {
          parse_indented_code_block(ctx, context.marker_end_column + 4)
          return
        }
        guard indent >= content_indent else { raise @loom.Backtrack }
        match ctx.peek_ahead(1) {
          ListMarker | OrderedListMarker(_) =>
            if !parse_nested_list_at_current_marker(ctx, content_indent) {
              raise @loom.Backtrack
            }
          BlockQuoteMarker if ctx.peek_ahead(2) is BlankLine =>
            raise @loom.Backtrack
          _ if allow_paragraph_continuation =>
            parse_list_item_prefixed_paragraph(ctx, context)
          _ => raise @loom.Backtrack
        }
      }
      token if allow_paragraph_continuation &&
        token_can_start_list_item_continuation_paragraph(token, content_indent) =>
        parse_list_item_prefixed_paragraph(ctx, context)
      _ => raise @loom.Backtrack
    }
  })
  is Some(_)
}

///|
fn try_parse_list_item_quoted_blank_line_continuation(
  ctx : Ctx,
  context : ListItemFlowContext,
) -> Bool {
  guard ctx.peek() is Newline && ctx.peek_ahead(1) is BlockQuoteMarker else {
    return false
  }
  ctx.try_parse(fn() raise @loom.Backtrack {
    ctx.bump(@syntax.NewlineToken)
    let mut saw_blank_line = false
    let mut marker_count = 0
    while ctx.peek() is BlockQuoteMarker && !saw_blank_line {
      ctx.bump(@syntax.BlockQuoteMarkerToken)
      marker_count += 1
      while ctx.peek() is BlankLine {
        saw_blank_line = true
        ctx.bump(@syntax.BlankLineToken)
      }
    }
    guard saw_blank_line && marker_count >= 2 && ctx.peek() is BlockQuoteMarker else {
      raise @loom.Backtrack
    }
    while ctx.peek() is BlockQuoteMarker {
      ctx.bump(@syntax.BlockQuoteMarkerToken)
    }
    let _ = ctx.node(@syntax.ParagraphNode, fn() {
      parse_list_item_inline_content(ctx, context)
      consume_newline(ctx)
    })
  })
  is Some(_)
}

///|
fn try_parse_list_item_block_after_newline(
  ctx : Ctx,
  content_indent : Int32,
  allow_prefixed_blocks~ : Bool,
) -> Bool {
  guard ctx.peek() is Newline else { return false }
  ctx.try_parse(fn() raise @loom.Backtrack {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      _ if !allow_prefixed_blocks &&
        current_line_is_link_reference_definition(ctx) &&
        current_token_text_has_min_leading_spaces(ctx, content_indent) =>
        parse_link_reference_definition(ctx)
      BlockQuoteMarker if !(ctx.peek_ahead(1) is BlankLine) &&
        current_token_text_has_min_leading_spaces(ctx, content_indent) =>
        parse_block_quote(ctx, ListOwned(content_indent))
      Indentation(_) if allow_prefixed_blocks &&
        !current_line_is_link_reference_definition(ctx) &&
        prefixed_list_item_block_starts(ctx, content_indent) =>
        parse_list_item_prefixed_block(ctx, content_indent)
      _ => raise @loom.Backtrack
    }
  })
  is Some(_)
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
fn next_prefix_is_list_marker_boundary(
  ctx : Ctx,
  content_indent : Int32,
) -> Bool {
  guard ctx.peek_ahead(1) is Indentation(text) else { return false }
  let indent = @line_metrics.count_indent_columns(text, 0, text.length())
  indent < content_indent + 4 &&
  (indent <= 3 || indent >= content_indent) &&
  ctx.peek_ahead(2) is (ListMarker | OrderedListMarker(_))
}

///|
fn prefixed_list_item_block_starts(ctx : Ctx, content_indent : Int32) -> Bool {
  guard ctx.peek() is Indentation(_) &&
    in_marker_band(Some(current_token_leading_indent(ctx)), content_indent) else {
    return false
  }
  current_line_is_link_reference_definition(ctx) ||
  (match ctx.peek_ahead(1) {
    ThematicBreak | HeadingMarker(_) | CodeFenceOpen(_, _) | HtmlBlockOpen(_) =>
      true
    BlockQuoteMarker => !(ctx.peek_ahead(2) is BlankLine)
    _ => false
  })
}

///|
fn next_prefix_requires_list_item_block_dispatch(
  ctx : Ctx,
  content_indent : Int32,
) -> Bool {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    ctx.peek() is Indentation(_) &&
    !current_line_is_link_reference_definition(ctx) &&
    prefixed_list_item_block_starts(ctx, content_indent)
  })
}

///|
fn decide_list_item_continuation(
  ctx : Ctx,
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
  has_paragraph_content~ : Bool,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_list_item_continuation_line(
    ctx,
    ParagraphMode,
    content_indent,
    allow_ordered_marker~,
    paragraph_open=has_paragraph_content,
  )
}

///|
fn decide_list_item_continuation_line(
  ctx : Ctx,
  mode : BlockContinuationMode,
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
  paragraph_open~ : Bool,
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let observe_next_line = at_newline && paragraph_open
  let next = ctx.peek_ahead(1)
  let facts = ListItemContinuation(ListItemContinuationFacts::{
    next: block_token_fact(next),
    next_indent: if observe_next_line {
      next_list_marker_indent(ctx)
    } else {
      None
    },
    at_newline,
    setext_underline: at_newline &&
    mode is SetextMode &&
    setext_underline_depth_after_newline(
      ctx,
      allow_list_marker=false,
      min_indent=content_indent,
    )
    is Some(_),
    prefix_is_marker_boundary: observe_next_line &&
    next_prefix_is_list_marker_boundary(ctx, content_indent),
    prefixed_block_start: observe_next_line &&
    next_prefix_requires_list_item_block_dispatch(ctx, content_indent),
    next_can_continue: observe_next_line &&
    token_can_continue_list_item_paragraph_after_newline(
      next,
      allow_ordered_marker~,
    ),
  })
  let state = list_item_block_container_state(
    mode,
    content_indent~,
    allow_ordered_marker~,
    paragraph_open~,
  )
  continuation_decision_from_transition(decide_block_container(state, facts))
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
  let _ = ctx.node(@syntax.TaskListMarkerNode, fn() {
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
) -> Unit {
  let allow_ordered_marker = item.allow_ordered_marker
  let policy = ListItem(allow_ordered_marker)
  let has_paragraph_content = list_item_line_starts_paragraph(ctx)
  ignore(try_parse_gfm_task_list_marker(ctx))
  match item.quote_context {
    Some(quote) =>
      parse_indexed_inline_container(ctx, policy, () => {
        decide_block_quote_list_item_continuation(
          ctx, quote, has_paragraph_content,
        )
      })
    None =>
      parse_indexed_inline_container(ctx, policy, () => {
        decide_list_item_continuation(
          ctx,
          item.content_indent,
          allow_ordered_marker~,
          has_paragraph_content~,
        )
      })
  }
}

///|
fn parse_inline_thematic_break(ctx : Ctx) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, fn() {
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
fn decide_list_item_setext_continuation(
  ctx : Ctx,
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> ContinuationDecision[BlockContinuationAction] {
  decide_list_item_continuation_line(
    ctx,
    SetextMode,
    content_indent,
    allow_ordered_marker~,
    paragraph_open=true,
  )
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
      ' ' => column + 1
      '\t' => @line_metrics.next_tab_stop(column)
      _ => column + 1
    }
  })
}

///|
fn consume_list_item_prefix(ctx : Ctx) -> Int32 {
  match ctx.peek() {
    Indentation(_) => {
      let columns = current_token_leading_indent(ctx)
      ctx.bump(@syntax.IndentationToken)
      columns
    }
    _ => 0
  }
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
  let marker_padding = marker_end_column - body_end_column
  let following_padding = match ctx.peek_ahead(1) {
    Text(text) if @line_metrics.has_non_blank_inline_content(text) ||
      list_padding_before_nested_block(ctx, 1) =>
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
fn next_indented_text_indent_after_newline(ctx : Ctx) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    if ctx.peek() is Indentation(_) {
      Some(current_token_leading_indent(ctx))
    } else {
      None
    }
  })
}

///|
fn parse_list_item_prefixed_block(ctx : Ctx, content_indent : Int32) -> Unit {
  if current_line_is_link_reference_definition(ctx) {
    parse_link_reference_definition(ctx)
    return
  }
  guard ctx.peek() is Indentation(_) else {
    abort("parse_list_item_prefixed_block requires indentation")
  }
  match ctx.peek_ahead(1) {
    ThematicBreak => parse_thematic_break(ctx, prefixed=true)
    HeadingMarker(_) => parse_heading(ctx, prefixed=true)
    BlockQuoteMarker =>
      parse_block_quote(ctx, ListOwned(content_indent), prefixed=true)
    CodeFenceOpen(_, _) => parse_code_block(ctx, prefixed=true)
    HtmlBlockOpen(_) =>
      parse_html_block(ctx, HtmlListItem(content_indent), prefixed=true)
    _ => parse_paragraph(ctx, prefixed=true)
  }
}

///|
/// A continuation paragraph reached without a quote prefix, so later lines
/// follow the plain list-item rule even when the item itself is quoted.
fn parse_list_item_prefixed_paragraph(
  ctx : Ctx,
  item : ListItemFlowContext,
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    ctx.bump(@syntax.IndentationToken)
    parse_list_item_inline_content(ctx, { ..item, quote_context: None, })
    consume_newline(ctx)
  })
}

///|
fn try_parse_list_item_indented_flow(
  ctx : Ctx,
  context : ListItemFlowContext,
  code_indent : Int32,
) -> Bool {
  let content_indent = context.content_indent
  let current = ctx.peek()
  let indent = if current is Indentation(_) {
    Some(current_token_leading_indent(ctx))
  } else {
    None
  }
  // Code and stop branches never need the next token, so only the prefixed
  // flow extends the lookahead.
  let (next, prefixed_block_start) = if indent is Some(indent) &&
    indent >= content_indent &&
    indent < code_indent {
    (ctx.peek_ahead(1), prefixed_list_item_block_starts(ctx, content_indent))
  } else {
    (EOF, false)
  }
  match
    decide_list_item_indented_flow(
      current, next, indent, context, code_indent, prefixed_block_start,
    ) {
    Stop => return false
    IndentedCode => parse_indented_code_block(ctx, code_indent)
    NestedList =>
      return parse_nested_list_at_current_marker(ctx, content_indent)
    PrefixedBlock => parse_list_item_prefixed_block(ctx, content_indent)
    PrefixedParagraph => parse_list_item_prefixed_paragraph(ctx, context)
  }
  true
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
    emit_current_token_with_actual_kind(ctx)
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
    token if token_is_indented_code_leftover(token) =>
      current_token_leading_indent(ctx) >= min_indent
    _ => false
  }
}

///|
fn consume_indented_code_body(ctx : Ctx, min_indent : Int32) -> Unit {
  while indented_code_body_continues(ctx, min_indent) {
    match ctx.peek() {
      Newline => ctx.bump(@syntax.NewlineToken)
      BlankLine => ctx.bump(@syntax.BlankLineToken)
      _ => emit_indented_code_line(ctx)
    }
  }
}

///|
fn parse_indented_code_block_from_current_line(
  ctx : Ctx,
  min_indent~ : Int32,
) -> Unit {
  ctx.with_reuse_scope(@loom.ReuseScope((52, min_indent)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      emit_indented_code_line(ctx)
      consume_newline(ctx)
      consume_indented_code_body(ctx, min_indent)
    })
  })
}

///|
/// Parse continuation blocks after the inline body. The order is the
/// container grammar: newline-prefixed blocks, indented flow, blank-line
/// continuation, another indented flow, then nested lists.
fn parse_list_item_flow_after_body(
  ctx : Ctx,
  context : ListItemFlowContext,
  has_paragraph_content : Bool,
) -> Unit {
  if context.quote_context is Some(quote) {
    parse_quoted_list_item_flow(ctx, context, quote)
    return
  }
  let code_indent = context.marker_end_column + 4
  while try_parse_list_item_block_after_newline(
          ctx,
          context.content_indent,
          allow_prefixed_blocks=has_paragraph_content,
        ) {

  }
  while try_parse_list_item_indented_flow(ctx, context, code_indent) {

  }
  while try_continue_list_item_after_blank_line(
          ctx,
          context,
          allow_paragraph_continuation=has_paragraph_content,
        ) {

  }
  while try_parse_list_item_indented_flow(ctx, context, code_indent) {

  }
  if parse_nested_list_item_flow(ctx, context.content_indent) {
    while try_continue_list_item_after_blank_line(
            ctx,
            context,
            allow_paragraph_continuation=true,
          ) {

    }
  }
}

///|
fn parse_list_item_code_fence_tail(
  ctx : Ctx,
  context : ListItemFlowContext,
) -> Unit {
  while try_continue_list_item_after_blank_line(
          ctx,
          context,
          allow_paragraph_continuation=true,
        ) {

  }
  while try_parse_list_item_indented_flow(
          ctx,
          context,
          context.marker_end_column + 4,
        ) {

  }
}

///|
fn parse_list_item_body(ctx : Ctx, item : ListItemFlowContext) -> Unit {
  let {
    content_indent,
    marker_end_column,
    allow_ordered_marker,
    quote_context,
  } = item
  if list_padding_before_nested_block(ctx, 0) {
    // Padding belongs to the outer item, not to its first child. With
    // five or more columns the child is indented code, not a block.
    if columns_after(ctx.current_text(), marker_end_column) >=
      content_indent + 4 {
      parse_indented_code_block_from_current_line(
        ctx,
        min_indent=content_indent + 4,
      )
      parse_list_item_flow_after_body(ctx, item, false)
      return
    }
    ctx.bump(@syntax.IndentationToken)
  }
  if parse_list_item_opening_block(ctx, item) {
    return
  }
  let starts_reference_definition = current_line_is_link_reference_definition(
    ctx,
  )
  let has_paragraph_content = !starts_reference_definition &&
    list_item_line_starts_paragraph(ctx)
  if starts_reference_definition {
    parse_link_reference_definition(ctx)
  } else if ctx.peek() is Text(text) &&
    @line_metrics.has_non_blank_inline_content(text) &&
    marker_end_column +
    @line_metrics.leading_indent_columns_from(text, marker_end_column) >=
    content_indent + 4 {
    parse_indented_code_block_from_current_line(
      ctx,
      min_indent=marker_end_column + 4,
    )
  } else if line_at_offset_is_thematic_break(ctx, 0) {
    parse_inline_thematic_break(ctx)
  } else {
    let candidate = SetextCandidate::list_item(
      ctx,
      content_indent,
      allow_ordered_marker~,
    )
    if !has_paragraph_content ||
      !candidate.is_plausible(ctx) ||
      !candidate.try_parse(ctx) {
      parse_list_item_inline_content(ctx, item)
    }
  }
  if !has_paragraph_content {
    ignore(try_continue_empty_list_item_after_newline(ctx, item))
  }
  if quote_context is None &&
    ctx.peek() is Newline &&
    ctx.peek_ahead(1) is BlockQuoteMarker &&
    ctx.peek_ahead(2) is BlockQuoteMarker {
    ignore(try_parse_list_item_quoted_blank_line_continuation(ctx, item))
  }
  parse_list_item_flow_after_body(ctx, item, has_paragraph_content)
}

///|
/// Parse an item whose content opens with a block marker on the item's own
/// line, together with its continuation flow. Returns false for inline content.
fn parse_list_item_opening_block(ctx : Ctx, item : ListItemFlowContext) -> Bool {
  let content_indent = item.content_indent
  let quote = item.quote_context
  match ctx.peek() {
    ListMarker | OrderedListMarker(_) =>
      parse_list(ctx, 0, first_item_column=Some(content_indent))
    BlockQuoteMarker =>
      parse_block_quote(
        ctx,
        match quote {
          Some(quote) => QuotedListOwned(quote, content_indent)
          None => ListOwned(content_indent)
        },
      )
    CodeFenceOpen(_, _) =>
      match quote {
        Some(quote) => parse_quoted_code_block(ctx, quote)
        None => {
          parse_code_block(ctx)
          parse_list_item_code_fence_tail(ctx, item)
          return true
        }
      }
    HtmlBlockOpen(_) => {
      parse_html_block(
        ctx,
        match quote {
          Some(quote) => HtmlQuotedListItem(quote, content_indent)
          None => HtmlListItem(content_indent)
        },
      )
      parse_list_item_flow_after_body(ctx, item, false)
      return true
    }
    HeadingMarker(_) => parse_heading(ctx)
    _ => return false
  }
  parse_list_item_flow_after_body(ctx, item, true)
  true
}

///|
/// Parse a single list item: its marker followed by the item's content.
fn parse_list_item(
  ctx : Ctx,
  kind : ListKind,
  marker_start_column : Int32?,
  quote~ : BlockQuoteLineContext? = None,
) -> Unit {
  let scope_tag = match kind {
    Unordered(_) => 30
    Ordered(_) => 31
  }
  let scope_column = match marker_start_column {
    Some(column) => column
    None => current_token_leading_indent(ctx)
  }
  ctx.with_reuse_scope(@loom.ReuseScope((scope_tag, scope_column)), fn() {
    let _ = ctx.node(@syntax.ListItemNode, fn() {
      let marker_start_column = match marker_start_column {
        Some(column) => column
        None => consume_list_item_prefix(ctx)
      }
      let item = ListItemFlowContext::{
        content_indent: current_list_item_content_indent(
          ctx, marker_start_column,
        ),
        marker_end_column: columns_after(
          ctx.current_text(),
          marker_start_column,
        ),
        // An item of a bullet list may be interrupted by an ordered marker.
        allow_ordered_marker: kind is Unordered(_),
        quote_context: quote,
      }
      ctx.bump(kind.marker_token())
      // Marker width affects every child block even if the item start is
      // unchanged.
      ctx.with_reuse_scope(
        @loom.ReuseScope((32, item.marker_end_column, item.content_indent)),
        () => parse_list_item_body(ctx, item),
      )
    })
  })
}

///|
fn parse_thematic_break(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, fn() {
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
/// Consume one Type 6 HTML continuation line after its container prefix.
fn consume_deferred_html_line(ctx : Ctx) -> Unit {
  while !at_line_end(ctx) {
    ctx.bump(@syntax.TextToken)
  }
  consume_newline(ctx)
}

///|
fn consume_type6_html_body(
  ctx : Ctx,
  container : HtmlBlockContainerContext,
) -> Unit {
  match container {
    HtmlRoot => consume_html_block_html_text_body(ctx)
    HtmlBlockQuote =>
      while ctx.peek() is BlockQuoteMarker ||
            (
              ctx.peek() is Indentation(_) &&
              ctx.peek_ahead(1) is BlockQuoteMarker
            ) {
        consume_line_prefix(ctx, ctx.peek() is Indentation(_))
        ctx.bump(@syntax.BlockQuoteMarkerToken)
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
                ctx.peek() is Indentation(_) &&
                current_quoted_content_indent(ctx, columns) >= content_indent else {
                return None
              }
              Some(ctx.bump(@syntax.IndentationToken))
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
      Type6 => consume_type6_html_body(ctx, container)
      Type7 => {
        // Type 7 leaves LineStart after open, so body lines are ordinary
        // tokens until blank / EOF (deferred body under ModeLexer).
        while !(ctx.peek() is (BlankLine | EOF)) {
          match ctx.peek() {
            Newline => ctx.bump(@syntax.NewlineToken)
            HtmlText(_) => ctx.bump(@syntax.HtmlTextToken)
            _ => ctx.bump(@syntax.TextToken)
          }
        }
        return
      }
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
  let scope_tag = if may_reuse { 0 } else { 1 }
  ctx.with_reuse_scope(@loom.ReuseScope(("html_block", scope_tag)), fn() {
    let _ = ctx.node(@syntax.HtmlBlockNode, parse_body)
  })
}

///|
/// Parse a fenced code block: CodeFenceOpen, content lines, CodeFenceClose.
fn parse_code_block(ctx : Ctx, prefixed~ : Bool = false) -> Unit {
  ctx.with_reuse_scope(@loom.ReuseScope((50, if prefixed { 1 } else { 0 })), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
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
  })
}

///|
/// Unlike an unquoted fence, the body ends where a line loses its quote prefix.
fn parse_quoted_code_block(
  ctx : Ctx,
  quote : BlockQuoteLineContext,
  prefixed~ : Bool = false,
) -> Unit {
  let quote_depth = quote.physical_depth()
  let at_quote_prefix = () => {
    ctx.peek() is BlockQuoteMarker &&
    @line_metrics.quote_marker_count(ctx.current_text()) == quote_depth
  }
  ctx.with_reuse_scope(@loom.ReuseScope((51, quote_depth)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      consume_line_prefix(ctx, prefixed)
      ctx.bump(@syntax.CodeFenceOpenToken)
      while true {
        match ctx.peek() {
          CodeFenceClose => {
            ctx.bump(@syntax.CodeFenceCloseToken)
            consume_newline(ctx)
            break
          }
          CodeText(_) => ctx.bump(@syntax.CodeTextToken)
          Indentation(_) if ctx.lookahead(() => {
              ctx.bump(@syntax.IndentationToken)
              at_quote_prefix()
            }) => ctx.bump(@syntax.IndentationToken)
          _ if at_quote_prefix() => ctx.bump(@syntax.BlockQuoteMarkerToken)
          Newline => ctx.bump(@syntax.NewlineToken)
          _ => break
        }
      }
    })
  })
}

///|
/// Parse an indented code block: 4+ spaces of indentation per line.
/// Consumes all subsequent Indentation lines and blank lines until
/// a non-indented, non-blank line terminates the block.
fn parse_indented_code_block(ctx : Ctx, min_indent : Int32) -> Unit {
  ctx.with_reuse_scope(@loom.ReuseScope((53, min_indent)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      consume_indented_code_body(ctx, min_indent)
      if ctx.peek() is Newline {
        ctx.bump(@syntax.NewlineToken)
      } else if ctx.peek() is BlankLine {
        ctx.bump(@syntax.BlankLineToken)
      }
    })
  })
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
    consume_quoted_line_prefix(ctx, quote, columns => {
      (
        ctx.peek() is Indentation(_) ||
        token_is_indented_code_leftover(ctx.peek())
      ) &&
      current_quoted_content_indent(ctx, columns) >= min_indent
    })
  }
  // An edit just after this node can change the quote-owned continuation.
  ctx.with_reuse_scope(@loom.ReuseScope((54, min_indent, quote.depth)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      while true {
        emit_indented_code_line(ctx)
        guard ctx.peek() is Newline else { break }
        ctx.bump(@syntax.NewlineToken)
        guard try_consume(ctx, consume_prefix) is Some(_) else { break }
      }
    })
  })
}
