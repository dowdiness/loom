///|
let markdown_root_reuse_scope : @loom.ReuseScope = @loom.ReuseScope((0, 0))

///|
/// Root entry point for the Markdown parser.
fn parse_root(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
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
/// Parse the document: a sequence of blocks until EOF.
fn parse_markdown_document_blocks(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while ctx.peek() != EOF {
    parse_block(ctx)
  }
}

///|
priv enum LinePrefix {
  PresentLinePrefix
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
  content_column : Int32,
  marker_end_column : Int32,
  depth : Int32,
) -> @loom.ReuseScope {
  @loom.ReuseScope((60, marker_end_column, content_column, depth))
}

///|
fn physical_quote_depth(
  ownership : BlockQuotePrefixOwnership,
  depth : Int32,
) -> Int32 {
  match ownership {
    QuotedListOwned(quote, _) =>
      depth + physical_quote_depth(quote.ownership, quote.depth)
    _ => depth
  }
}

///|
fn prefixed_root_block_starts(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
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
fn next_prefix_requires_root_block_dispatch(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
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
fn observe_root_block_start(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> BlockLineFacts {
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
fn current_line_prefix(prefixed : Bool) -> LinePrefix? {
  if prefixed {
    Some(PresentLinePrefix)
  } else {
    None
  }
}

///|
fn parse_over_indented_html_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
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
fn execute_root_block_start(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  action : BlockStartAction,
) -> Unit {
  match action {
    StartThematicBreak(prefixed) =>
      parse_thematic_break_with_prefix(ctx, current_line_prefix(prefixed))
    StartHeading(prefixed) =>
      parse_heading_with_prefix(ctx, current_line_prefix(prefixed))
    StartUnorderedList => parse_list(ctx)
    StartOrderedList => parse_ordered_list(ctx)
    StartBlockQuote => parse_block_quote(ctx)
    StartCodeFence(prefixed) =>
      parse_code_block_with_prefix(ctx, current_line_prefix(prefixed))
    StartHtmlBlock(prefixed) =>
      parse_html_block(ctx, current_line_prefix(prefixed), HtmlRoot)
    StartReferenceDefinition => parse_link_reference_definition(ctx)
    StartIndentedCode => parse_indented_code_block(ctx)
    StartIndentedMarkerCode =>
      parse_indented_code_block_from_current_line(ctx, min_indent=4)
    StartParagraph(prefixed) => {
      let prefix = current_line_prefix(prefixed)
      if !root_paragraph_has_setext_candidate(ctx, prefix) ||
        !try_parse_setext_heading(ctx, prefix) {
        parse_paragraph_with_prefix(ctx, prefix)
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
fn parse_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let setext_underline = at_newline &&
    setext_underline_depth_after_newline(
      ctx,
      allow_list_marker=true,
      min_indent=0,
    )
    is Some(_)
  let next = ctx.peek_ahead(1)
  let facts = RootContinuation(RootContinuationFacts::{
    next: block_token_fact(next),
    at_newline,
    setext_underline,
    prefixed_block_start: false,
    lone_list_marker: false,
    next_breaks_paragraph: token_breaks_paragraph_after_newline(next),
    over_indented_atx: false,
    prefix: NoPrefix,
  })
  continuation_decision_from_transition(
    decide_block_container(root_block_container_state(SetextMode, true), facts),
  )
}

///|
/// Avoids a full indexed inline parse and rollback for ordinary paragraphs.
/// It follows the real parser's policy and continuation rules under lookahead.
/// False positives are safe because the full parser validates candidates;
/// false negatives would change document structure.
fn[T : InlineContinuationAction] inline_container_has_setext_candidate(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  policy : InlineParsePolicy,
  decide : () -> ContinuationDecision[T],
  initial_indentation_prefix : Bool,
  allow_list_marker : Bool,
  min_indent : Int32,
) -> Bool {
  ctx.lookahead(() => {
    if initial_indentation_prefix {
      ctx.bump(@syntax.IndentationToken)
    }
    while true {
      while !token_is_inline_end(ctx.peek(), policy) {
        emit_current_token_with_actual_kind(ctx)
      }
      guard ctx.peek() is Newline else { return false }
      if setext_underline_depth_after_newline(
          ctx,
          allow_list_marker~,
          min_indent~,
        )
        is Some(_) {
        return true
      }
      match decide() {
        Continue(action) => T::apply(action, ctx)
        Stop => return false
      }
    } nobreak {
      false
    }
  })
}

///|
/// Keep this policy and decision in sync with `try_parse_setext_heading`.
fn root_paragraph_has_setext_candidate(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Bool {
  inline_container_has_setext_candidate(
    ctx,
    InlineParsePolicy::setext_heading(),
    () => decide_setext_continuation(ctx),
    prefix is Some(_),
    true,
    0,
  )
}

///|
fn try_parse_setext_heading(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Bool {
  ctx.try_parse(fn() raise @loom.Backtrack {
    let _ = ctx.node(@syntax.HeadingNode, fn() raise @loom.Backtrack {
      match prefix {
        Some(_) => ctx.bump(@syntax.IndentationToken)
        None => ()
      }
      parse_indexed_inline_container(ctx, InlineParsePolicy::setext_heading(), () => {
        decide_setext_continuation(ctx)
      })
      if !consume_setext_underline_after_newline(
          ctx,
          allow_list_marker=true,
          min_indent=0,
        ) {
        raise @loom.Backtrack
      }
    })
  })
  is Some(_)
}

///|
/// Keep the underline distinct so lowering can recover heading depth.
fn consume_setext_underline_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_list_marker~ : Bool,
  min_indent~ : Int32,
) -> Bool {
  if setext_underline_depth_after_newline(ctx, allow_list_marker~, min_indent~)
    is Some(_) {
    ctx.bump(@syntax.NewlineToken)
    emit_setext_underline_line(ctx)
    true
  } else {
    false
  }
}

///|
fn emit_setext_underline_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while !(ctx.peek() is Newline) &&
        !(ctx.peek() is BlankLine) &&
        ctx.peek() != EOF {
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
fn parse_heading_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Unit {
  let _ = ctx.node(@syntax.HeadingNode, fn() {
    match prefix {
      Some(_) => ctx.bump(@syntax.IndentationToken)
      None => ()
    }
    ctx.bump(@syntax.AtxHeadingMarkerToken)
    parse_indexed_inline_container_without_continuation(
      ctx,
      InlineParsePolicy::line_bound(),
    )
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  })
}

///|
fn parse_heading(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_heading_with_prefix(ctx, None)
}

///|
fn observe_continuation_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
fn emit_same_line_prefix_tail_as_text(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while true {
    match ctx.peek() {
      ListMarker | OrderedListMarker(_) | BlockQuoteMarker | HeadingMarker(_) =>
        ctx.bump(@syntax.TextToken)
      Text(text) if !direct_list_item_text_has_non_blank_content(text) &&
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
fn next_token_after_newline_is_lone_list_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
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
fn next_line_is_over_indented_atx(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  next : @token.Token,
) -> Bool {
  match next {
    Indentation(text) if @line_metrics.count_leading_indent(text) >= 4 =>
      ctx.peek_ahead(2) is HeadingMarker(_)
    _ => false
  }
}

///|
fn decide_root_paragraph_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let next = ctx.peek_ahead(1)
  let facts = RootContinuation(RootContinuationFacts::{
    next: block_token_fact(next),
    at_newline,
    setext_underline: false,
    prefixed_block_start: at_newline &&
    next_prefix_requires_root_block_dispatch(ctx),
    lone_list_marker: at_newline &&
    next_token_after_newline_is_lone_list_marker(ctx),
    next_breaks_paragraph: token_breaks_paragraph_after_newline(next),
    over_indented_atx: at_newline && next_line_is_over_indented_atx(ctx, next),
    prefix: if at_newline {
      observe_continuation_prefix(ctx, 1)
    } else {
      NoPrefix
    },
  })
  continuation_decision_from_transition(
    decide_block_container(
      root_block_container_state(ParagraphMode, true),
      facts,
    ),
  )
}

///|
/// Parse a paragraph: inline content possibly spanning multiple lines.
/// Continues across Newline tokens if the next token is not a block marker.
fn parse_paragraph_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    match prefix {
      Some(_) => ctx.bump(@syntax.IndentationToken)
      None => ()
    }
    parse_indexed_inline_container(ctx, InlineParsePolicy::paragraph(), () => {
      decide_root_paragraph_continuation(ctx)
    })
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  })
}

///|
fn parse_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_paragraph_with_prefix(ctx, None)
}

///|
fn block_quote_marker_offset_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
fn block_quote_prefixed_block_start(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  match ctx.peek_ahead(1) {
    Indentation(_) =>
      match ctx.peek_ahead(2) {
        CodeFenceOpen(_, _) => true
        _ => false
      }
    _ => false
  }
}

///|
fn decide_block_quote_paragraph_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let next = ctx.peek_ahead(1)
  let marker_offset = if at_newline {
    block_quote_marker_offset_after_newline(ctx, next)
  } else {
    None
  }
  let marked_line_continues = match marker_offset {
    Some(offset) =>
      token_continues_paragraph_after_softbreak(ctx.peek_ahead(offset))
    None => false
  }
  let facts = BlockQuoteContinuation(BlockQuoteContinuationFacts::{
    at_newline,
    setext_underline: false,
    marked_line_continues,
    marked_prefix: match marker_offset {
      Some(offset) => observe_continuation_prefix(ctx, offset)
      None => NoPrefix
    },
    unquoted_line_continues: at_newline &&
    marker_offset is None &&
    !block_quote_prefixed_block_start(ctx) &&
    token_continues_paragraph_after_softbreak(next),
    unquoted_prefix: if at_newline {
      observe_continuation_prefix(ctx, 1)
    } else {
      NoPrefix
    },
    unquoted_thematic_break: at_newline &&
    marker_offset is None &&
    next_unquoted_line_is_thematic_break(ctx),
  })
  continuation_decision_from_transition(
    decide_block_container(block_quote_container_state(ParagraphMode), facts),
  )
}

///|
/// A list item inside a blockquote keeps the quote's line structure: a
/// following quoted line that continues a paragraph belongs to the item's
/// open paragraph, and an unquoted line is a lazy continuation. The item only
/// declines continuation while it has no paragraph content to continue.
fn decide_block_quote_list_item_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  quote_context : BlockQuoteLineContext,
  has_paragraph_content : Bool,
) -> ContinuationDecision[RepeatedNestedBlockQuoteContinuation] {
  if has_paragraph_content &&
    !quoted_list_item_next_line_starts_block(ctx, quote_context) {
    repeated_nested_block_quote_paragraph_continuation(
      ctx,
      quote_context.ownership,
      quote_context.depth,
    )
  } else {
    Stop
  }
}

///|
fn parse_block_quote_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_block_quote_paragraph_with_continuation(ctx, () => {
    decide_block_quote_paragraph_continuation(ctx)
  })
}

///|
fn consume_quoted_setext_underline_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  ctx.bump(@syntax.NewlineToken)
  ctx.bump(@syntax.BlockQuoteMarkerToken)
  emit_setext_underline_line(ctx)
}

///|
fn decide_block_quote_heading_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let next = ctx.peek_ahead(1)
  let marker_offset = if at_newline {
    block_quote_marker_offset_after_newline(ctx, next)
  } else {
    None
  }
  let marked_line_continues = match marker_offset {
    Some(offset) =>
      token_continues_paragraph_after_softbreak(ctx.peek_ahead(offset))
    None => false
  }
  let facts = BlockQuoteContinuation(BlockQuoteContinuationFacts::{
    at_newline,
    setext_underline: at_newline &&
    quoted_setext_underline_depth_after_newline(ctx) is Some(_),
    marked_line_continues,
    marked_prefix: match marker_offset {
      Some(offset) => observe_continuation_prefix(ctx, offset)
      None => NoPrefix
    },
    unquoted_line_continues: false,
    unquoted_prefix: NoPrefix,
    unquoted_thematic_break: false,
  })
  continuation_decision_from_transition(
    decide_block_container(block_quote_container_state(SetextMode), facts),
  )
}

///|
fn try_parse_block_quote_setext_heading(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  try_parse_block_quote_setext_heading_with_continuation(
    ctx,
    () => decide_block_quote_heading_continuation(ctx),
    () => quoted_setext_underline_depth_after_newline(ctx),
    () => consume_quoted_setext_underline_line(ctx),
  )
}

///|
fn consume_quoted_list_item_separator_if_matching(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  matches_marker : (
    @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
    Int32,
    Int32,
  ) -> Bool,
  quote : BlockQuoteLineContext,
) -> (Int32, Int32)? {
  if ctx.peek() is Newline {
    ctx.bump(@syntax.NewlineToken)
  }
  guard consume_block_quote_marker_count(ctx, quote.ownership, quote.depth)
    is Some((content_column, marker_end_column)) else {
    return None
  }
  let mut content_column = content_column
  let mut marker_end_column = marker_end_column
  while ctx.peek() is BlankLine {
    ctx.bump(@syntax.BlankLineToken)
    guard consume_block_quote_marker_count(ctx, quote.ownership, quote.depth)
      is Some((next_content_column, next_marker_end_column)) else {
      return None
    }
    content_column = next_content_column
    marker_end_column = next_marker_end_column
  }
  if matches_marker(ctx, content_column, marker_end_column) {
    Some((content_column, marker_end_column))
  } else {
    None
  }
}

///|
fn block_quote_list_continuation_columns(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  matches_marker : (
    @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
    Int32,
    Int32,
  ) -> Bool,
  quote : BlockQuoteLineContext,
) -> (Int32, Int32)? {
  ctx.lookahead(() => {
    consume_quoted_list_item_separator_if_matching(ctx, matches_marker, quote)
  })
}

///|
fn parse_block_quote_marker_scoped_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  list_kind : @syntax.SyntaxKind,
  content_column : Int32,
  marker_end_column : Int32,
  marker_matches : (
    @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
    Int32,
    Int32,
  ) -> Bool,
  parse_item : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Unit,
  quote : BlockQuoteLineContext,
) -> Unit {
  let scope = @loom.ReuseScope(
    (
      if list_kind is @syntax.UnorderedListNode {
        10
      } else {
        11
      },
      content_column,
      marker_end_column,
      quote.depth,
    ),
  )
  ctx.with_reuse_scope(scope, fn() {
    let _ = ctx.node(list_kind, fn() {
      for content_column = content_column, marker_end_column = marker_end_column {
        guard marker_matches(ctx, content_column, marker_end_column) else {
          break
        }
        parse_item(ctx)
        match
          block_quote_list_continuation_columns(ctx, marker_matches, quote) {
          Some((next_content_column, next_marker_end_column)) => {
            ignore(
              consume_quoted_list_item_separator_if_matching(
                ctx, marker_matches, quote,
              ),
            )
            continue next_content_column, next_marker_end_column
          }
          None => break
        }
      }
    })
  })
}

///|
fn current_block_quote_list_marker_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_column : Int32,
  marker_end_column : Int32,
) -> Int32? {
  match ctx.peek() {
    ListMarker | OrderedListMarker(_) => {
      let marker_column = marker_end_column +
        @line_metrics.leading_indent_columns_from(
          ctx.current_text(),
          marker_end_column,
        )
      Some(marker_column - content_column)
    }
    Indentation(text) =>
      ctx.lookahead(() => {
        let marker_column = marker_end_column +
          @line_metrics.leading_indent_columns_from(text, marker_end_column)
        ctx.bump(@syntax.IndentationToken)
        match ctx.peek() {
          ListMarker | OrderedListMarker(_) =>
            Some(marker_column - content_column)
          _ => None
        }
      })
    _ => None
  }
}

///|
fn block_quote_unordered_marker_matches_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  opening_marker : @token.UnorderedListMarker,
  min_indent : Int32,
  content_column : Int32,
  marker_end_column : Int32,
) -> Bool {
  list_marker_matches(ctx, opening_marker) &&
  current_block_quote_list_marker_indent(ctx, content_column, marker_end_column).map_or(
    false,
    indent => indent >= min_indent && indent <= min_indent + 3,
  )
}

///|
fn block_quote_ordered_marker_matches_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  opening_marker : @token.OrderedListMarker,
  min_indent : Int32,
  content_column : Int32,
  marker_end_column : Int32,
) -> Bool {
  ordered_list_marker_matches(ctx, opening_marker) &&
  current_block_quote_list_marker_indent(ctx, content_column, marker_end_column).map_or(
    false,
    indent => indent >= min_indent && indent <= min_indent + 3,
  )
}

///|
fn parse_block_quote_list_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  content_column : Int32,
  marker_end_column : Int32,
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  match current_unordered_list_marker(ctx) {
    Some(opening_marker) =>
      parse_block_quote_marker_scoped_list(
        ctx,
        @syntax.UnorderedListNode,
        content_column,
        marker_end_column,
        (ctx, content_column, marker_end_column) => {
          block_quote_unordered_marker_matches_at_min_indent(
            ctx, opening_marker, min_indent, content_column, marker_end_column,
          )
        },
        ctx => parse_block_quote_list_item(ctx, ownership, quote_depth),
        { ownership, depth: quote_depth, },
      )
    None => ()
  }
}

///|
fn parse_block_quote_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_column : Int32,
  marker_end_column : Int32,
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  parse_block_quote_list_at_min_indent(
    ctx, 0, content_column, marker_end_column, ownership, quote_depth,
  )
}

///|
fn parse_block_quote_ordered_list_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  content_column : Int32,
  marker_end_column : Int32,
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  match current_ordered_list_marker(ctx) {
    Some(opening_marker) =>
      parse_block_quote_marker_scoped_list(
        ctx,
        @syntax.OrderedListNode,
        content_column,
        marker_end_column,
        (ctx, content_column, marker_end_column) => {
          block_quote_ordered_marker_matches_at_min_indent(
            ctx, opening_marker, min_indent, content_column, marker_end_column,
          )
        },
        ctx => parse_block_quote_ordered_list_item(ctx, ownership, quote_depth),
        { ownership, depth: quote_depth, },
      )
    None => ()
  }
}

///|
fn parse_block_quote_ordered_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_column : Int32,
  marker_end_column : Int32,
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  parse_block_quote_ordered_list_at_min_indent(
    ctx, 0, content_column, marker_end_column, ownership, quote_depth,
  )
}

///|
/// A list item inside a blockquote: its own line is parsed like any other
/// item, but its paragraph continuation follows the quote's line rule.
fn parse_block_quote_list_item(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  parse_list_item_with_marker_start_column(
    ctx,
    None,
    quote_context=Some({ ownership, depth: quote_depth, }),
  )
}

///|
fn parse_block_quote_ordered_list_item(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  parse_ordered_list_item_with_marker_start_column(
    ctx,
    None,
    quote_context=Some({ ownership, depth: quote_depth, }),
  )
}

///|
fn current_block_quote_marker_columns(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> (Int32, Int32) {
  let marker_text = ctx.current_text()
  let marker_start = marker_text.start_offset()
  let source = marker_text.data()
  let source_line_start = @line_metrics.line_start_offset_before(
    source, marker_start,
  )
  let start_column = @line_metrics.count_indent_columns(
    source, source_line_start, marker_start,
  )
  let marker_end_column = columns_after(marker_text, start_column)
  let content_column = match marker_text.find(">") {
    Some(offset) =>
      columns_after(marker_text[:offset + 1], start_column) +
      (if offset + 1 < marker_text.length() { 1 } else { 0 })
    None => marker_end_column
  }
  (content_column, marker_end_column)
}

///|
fn current_quoted_content_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  columns : (Int32, Int32),
) -> Int32 {
  let (content_column, marker_end_column) = columns
  marker_end_column +
  @line_metrics.leading_indent_columns_from(
    ctx.current_text(),
    marker_end_column,
  ) -
  content_column
}

///|
fn parse_block_quote_after_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_column : Int32,
  marker_end_column : Int32,
  ownership : BlockQuotePrefixOwnership,
  quote_depth : Int32,
) -> Unit {
  match ctx.peek() {
    _ if current_line_is_link_reference_definition(ctx) =>
      parse_link_reference_definition(ctx)
    ThematicBreak => parse_thematic_break(ctx)
    HeadingMarker(_) => parse_heading(ctx)
    ListMarker if current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent <= 3) =>
      parse_block_quote_list(
        ctx, content_column, marker_end_column, ownership, quote_depth,
      )
    ListMarker if current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent >= 4) =>
      parse_quoted_indented_code_block_at_min_indent(ctx, 4, {
        ownership,
        depth: quote_depth,
      })
    ListMarker => {
      ctx.bump(@syntax.TextToken)
      parse_block_quote_paragraph(ctx)
    }
    OrderedListMarker(_) if current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent <= 3) =>
      parse_block_quote_ordered_list(
        ctx, content_column, marker_end_column, ownership, quote_depth,
      )
    OrderedListMarker(_) if current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent >= 4) =>
      parse_quoted_indented_code_block_at_min_indent(ctx, 4, {
        ownership,
        depth: quote_depth,
      })
    OrderedListMarker(_) => {
      ctx.bump(@syntax.TextToken)
      parse_block_quote_paragraph(ctx)
    }
    BlockQuoteMarker => parse_block_quote_with_prefix(ctx, None, ownership)
    CodeFenceOpen(_, _) =>
      parse_quoted_code_block_with_prefix(
        ctx,
        None,
        quote_depth=physical_quote_depth(ownership, quote_depth),
      )
    Indentation(_) if ctx.peek_ahead(1) is ListMarker &&
      current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent <= 3) =>
      parse_block_quote_list(
        ctx, content_column, marker_end_column, ownership, quote_depth,
      )
    Indentation(_) if ctx.peek_ahead(1) is OrderedListMarker(_) &&
      current_block_quote_list_marker_indent(
        ctx, content_column, marker_end_column,
      ).map_or(false, indent => indent <= 3) =>
      parse_block_quote_ordered_list(
        ctx, content_column, marker_end_column, ownership, quote_depth,
      )
    Indentation(_) if current_indented_text_reaches_column(
        ctx,
        marker_end_column,
        content_column + 4,
      ) =>
      parse_quoted_indented_code_block_at_min_indent(ctx, 4, {
        ownership,
        depth: quote_depth,
      })
    Indentation(_) => {
      let prefix = PresentLinePrefix
      match ctx.peek_ahead(1) {
        ThematicBreak => parse_thematic_break_with_prefix(ctx, Some(prefix))
        HeadingMarker(_) => parse_heading_with_prefix(ctx, Some(prefix))
        BlockQuoteMarker => parse_block_quote_with_prefix(ctx, None, ownership)
        CodeFenceOpen(_, _) =>
          parse_quoted_code_block_with_prefix(
            ctx,
            Some(prefix),
            quote_depth=physical_quote_depth(ownership, quote_depth),
          )
        HtmlBlockOpen(_) => parse_html_block(ctx, Some(prefix), HtmlBlockQuote)
        _ =>
          parse_repeated_nested_block_quote_paragraph(
            ctx, ownership, quote_depth,
          )
      }
    }
    HtmlBlockOpen(_) => parse_html_block(ctx, None, HtmlBlockQuote)
    Newline => ctx.bump(@syntax.NewlineToken)
    BlankLine => ctx.bump(@syntax.BlankLineToken)
    EOF => ()
    _ =>
      if !try_parse_block_quote_setext_heading(ctx) {
        parse_repeated_nested_block_quote_paragraph(ctx, ownership, quote_depth)
      }
  }
}

///|
/// The indentation's width depends on its physical start column once it
/// holds a tab, as after `> ` in `> \t> a`, so measure it from there.
fn prefixed_block_quote_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  ownership : BlockQuotePrefixOwnership,
) -> Bool {
  guard ctx.peek() is Indentation(_) && ctx.peek_ahead(1) is BlockQuoteMarker else {
    return false
  }
  let text = ctx.current_text()
  let token_start = text.start_offset()
  let source = text.data()
  let source_line_start = @line_metrics.line_start_offset_before(
    source, token_start,
  )
  let start_column = @line_metrics.count_indent_columns(
    source, source_line_start, token_start,
  )
  ownership.accepts_marker_indent(
    columns_after(text, start_column) - start_column,
  )
}

///|
fn consume_block_quote_child_separator(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
fn parse_block_quote_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
  ownership : BlockQuotePrefixOwnership,
) -> Unit {
  let scope = @loom.ReuseScope(
    (20, if prefix is Some(_) { 1 } else { 0 }),
    parent=ownership.reuse_scope(),
  )
  ctx.with_reuse_scope(scope, fn() {
    // A list item owns its content indentation, so carry it as the min indent
    // of the owned prefix accepted on subsequent physical lines of the quote.
    if try_parse_repeated_nested_block_quote(ctx, prefix, ownership) {
      ()
    } else {
      let _ = ctx.node(@syntax.BlockQuoteNode, fn() {
        // A list item owns its content indentation, which can exceed the root
        // blockquote limit of three columns. Consume that structural prefix inside
        // the quote before entering the marker loop; otherwise this parser returns
        // successfully without advancing and its caller repeats forever.
        match prefix {
          Some(_) => ctx.bump(@syntax.IndentationToken)
          None => ()
        }
        let mut opening = true
        while opening ||
              ctx.lookahead(() => {
                consume_current_block_quote_marker(ctx, ownership) is Some(_)
              }) {
          let marker_owner = if opening { Root } else { ownership }
          opening = false
          guard consume_current_block_quote_marker(ctx, marker_owner)
            is Some((content_column, marker_end_column)) else {
            abort("blockquote parser requires its owned marker")
          }
          ctx.with_reuse_scope(
            block_quote_content_reuse_scope(
              content_column, marker_end_column, 1,
            ),
            () => {
              parse_block_quote_after_marker(
                ctx, content_column, marker_end_column, ownership, 1,
              )
            },
          )
          consume_block_quote_child_separator(ctx, ownership)
        }
      })
    }
  })
}

///|
fn parse_block_quote(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_block_quote_with_prefix(ctx, None, Root)
}

///|
/// Consume the separator after a list item, including blank-line separators
/// that keep the following matching marker in the same loose list.
fn consume_list_item_separator_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  opening_marker : @token.UnorderedListMarker,
  min_indent : Int32,
) -> Unit {
  if ctx.peek() is Newline {
    ctx.bump(@syntax.NewlineToken)
  }
  if blank_line_run_is_followed_by_matching_list_marker_at_min_indent(
      ctx, opening_marker, min_indent,
    ) {
    while ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
  }
}

///|
/// Parse an unordered list: one or more ListItems using the same marker metadata.
fn parse_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_list_at_min_indent(ctx, 0)
}

///|
/// Same-line nested markers have no Indentation token. Carry the parent
/// content column into the first nested item so later continuation checks use
/// the nested marker's actual source column.
priv enum ListKind {
  Unordered(@token.UnorderedListMarker)
  Ordered(@token.OrderedListMarker)
}

///|
fn list_kind_matches_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  kind : ListKind,
  min_indent : Int32,
) -> Bool {
  match kind {
    Unordered(opening_marker) =>
      list_marker_matches_at_min_indent(ctx, opening_marker, min_indent)
    Ordered(opening_marker) =>
      ordered_list_marker_matches_at_min_indent(ctx, opening_marker, min_indent)
  }
}

///|
fn consume_list_item_separator_for_kind(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  kind : ListKind,
  min_indent : Int32,
) -> Unit {
  match kind {
    Unordered(opening_marker) =>
      consume_list_item_separator_at_min_indent(ctx, opening_marker, min_indent)
    Ordered(opening_marker) =>
      consume_ordered_list_item_separator_at_min_indent(
        ctx, opening_marker, min_indent,
      )
  }
}

///|
fn parse_list_item_for_kind(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  kind : ListKind,
  first_item_marker_start_column : Int32?,
) -> Unit {
  match kind {
    Unordered(_) =>
      parse_list_item_with_marker_start_column(
        ctx, first_item_marker_start_column,
      )
    Ordered(_) =>
      parse_ordered_list_item_with_marker_start_column(
        ctx, first_item_marker_start_column,
      )
  }
}

///|
fn parse_list_items_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  kind : ListKind,
  min_indent : Int32,
  first_item_marker_start_column : Int32?,
) -> Unit {
  let continuation_min_indent = match first_item_marker_start_column {
    Some(column) => column
    None => min_indent
  }
  if list_kind_matches_at_min_indent(ctx, kind, min_indent) &&
    current_list_marker_indent(ctx).map_or(false, indent => {
      indent <= min_indent + 3
    }) {
    parse_list_item_for_kind(ctx, kind, first_item_marker_start_column)
    consume_list_item_separator_for_kind(ctx, kind, continuation_min_indent)
    while list_kind_matches_at_min_indent(ctx, kind, continuation_min_indent) &&
          current_list_marker_indent(ctx).map_or(false, indent => {
            indent <= continuation_min_indent + 3
          }) {
      parse_list_item_for_kind(ctx, kind, None)
      consume_list_item_separator_for_kind(ctx, kind, continuation_min_indent)
    }
  }
}

///|
fn parse_list_at_min_indent_with_first_item_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  first_item_marker_start_column : Int32?,
) -> Unit {
  let scope = @loom.ReuseScope(
    (40, min_indent, first_item_marker_start_column.unwrap_or(-1)),
  )
  ctx.with_reuse_scope(scope, fn() {
    let _ = ctx.node(@syntax.UnorderedListNode, fn() {
      match current_unordered_list_marker(ctx) {
        Some(opening_marker) =>
          parse_list_items_at_min_indent(
            ctx,
            Unordered(opening_marker),
            min_indent,
            first_item_marker_start_column,
          )
        None => ()
      }
    })
  })
}

///|
fn parse_list_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Unit {
  parse_list_at_min_indent_with_first_item_column(ctx, min_indent, None)
}

///|
fn parse_nested_list_at_current_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Bool {
  guard current_list_marker_indent(ctx).map_or(false, indent => {
    indent >= content_indent && indent <= content_indent + 3
  }) else {
    return false
  }
  match ctx.peek() {
    ListMarker => {
      parse_list_at_min_indent(ctx, content_indent)
      true
    }
    OrderedListMarker(_) => {
      parse_ordered_list_at_min_indent(ctx, content_indent)
      true
    }
    Indentation(_) =>
      match ctx.peek_ahead(1) {
        ListMarker => {
          parse_list_at_min_indent(ctx, content_indent)
          true
        }
        OrderedListMarker(_) => {
          parse_ordered_list_at_min_indent(ctx, content_indent)
          true
        }
        _ => false
      }
    _ => false
  }
}

///|
fn next_list_marker_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      ListMarker | OrderedListMarker(_) | Indentation(_) =>
        match ctx.peek() {
          Indentation(_) =>
            match ctx.peek_ahead(1) {
              ListMarker | OrderedListMarker(_) =>
                current_list_marker_indent(ctx)
              _ => None
            }
          _ => current_list_marker_indent(ctx)
        }
      _ => None
    }
  })
}

///|
fn parse_nested_list_item_flow(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Bool {
  let mut consumed = false
  while true {
    match ctx.peek() {
      Newline =>
        if next_list_marker_indent(ctx).map_or(false, indent => {
            indent >= content_indent && indent <= content_indent + 3
          }) {
          ctx.bump(@syntax.NewlineToken)
          if parse_nested_list_at_current_marker(ctx, content_indent) {
            consumed = true
          }
        } else {
          break
        }
      ListMarker | OrderedListMarker(_) | Indentation(_) =>
        if parse_nested_list_at_current_marker(ctx, content_indent) {
          consumed = true
        } else {
          break
        }
      _ => break
    }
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
    Text(text) => direct_list_item_text_has_non_blank_content(text)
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
) -> Bool {
  guard ctx.peek() is Newline else { return false }
  let starts_continuation = token_can_start_list_item_continuation_paragraph(
      ctx.peek_ahead(1),
      context.content_indent,
    ) ||
    next_indented_text_indent_after_newline(ctx).map_or(false, indent => {
      indent >= context.content_indent
    })
  let is_prefixed_thematic_break = match ctx.peek_ahead(1) {
    Indentation(text) =>
      @line_metrics.count_indent_columns(text, 0, text.length()) <
      context.content_indent + 4 &&
      ctx.peek_ahead(2) is ThematicBreak
    _ => false
  }
  guard starts_continuation && !is_prefixed_thematic_break else { return false }
  ctx.bump(@syntax.NewlineToken)
  if current_line_is_link_reference_definition(ctx) {
    parse_link_reference_definition(ctx)
  } else if !try_parse_list_item_indented_flow_at(
      ctx,
      context,
      context.content_indent + 4,
    ) {
    parse_list_item_prefixed_paragraph(
      ctx,
      context.content_indent,
      allow_ordered_marker=context.allow_ordered_marker,
    )
  }
  true
}

///|
fn try_continue_list_item_after_blank_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
  allow_paragraph_continuation~ : Bool,
) -> Bool {
  guard ctx.peek() is BlankLine ||
    (ctx.peek() is Newline && ctx.peek_ahead(1) is BlankLine) else {
    return false
  }
  ctx.try_parse(fn() raise @loom.Backtrack {
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
    while ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
    match ctx.peek() {
      BlockQuoteMarker if current_token_text_has_min_leading_spaces(
          ctx,
          context.content_indent,
        ) =>
        parse_block_quote_with_prefix(
          ctx,
          None,
          ListOwned(context.content_indent),
        )
      Indentation(_) if prefixed_list_item_block_starts(
          ctx,
          context.content_indent,
        ) => parse_list_item_prefixed_block(ctx, context.content_indent)
      Indentation(_) => {
        let indent = current_token_leading_indent(ctx)
        if indent >= context.marker_end_column + 4 {
          parse_indented_code_block_at_min_indent(
            ctx,
            context.marker_end_column + 4,
          )
        } else if indent >= context.content_indent &&
          prefixed_list_item_block_starts(ctx, context.content_indent) {
          parse_list_item_prefixed_block(ctx, context.content_indent)
        } else if indent >= context.content_indent &&
          (
            ctx.peek_ahead(1) is ListMarker ||
            ctx.peek_ahead(1) is OrderedListMarker(_)
          ) {
          if !parse_nested_list_at_current_marker(ctx, context.content_indent) {
            raise @loom.Backtrack
          }
        } else if indent >= context.content_indent &&
          ctx.peek_ahead(1) is BlockQuoteMarker &&
          ctx.peek_ahead(2) is BlankLine {
          raise @loom.Backtrack
        } else if allow_paragraph_continuation &&
          indent >= context.content_indent {
          parse_list_item_prefixed_paragraph(
            ctx,
            context.content_indent,
            allow_ordered_marker=context.allow_ordered_marker,
          )
        } else if allow_paragraph_continuation &&
          token_can_start_list_item_continuation_paragraph(
            ctx.peek(),
            context.content_indent,
          ) {
          parse_list_item_prefixed_paragraph(
            ctx,
            context.content_indent,
            allow_ordered_marker=context.allow_ordered_marker,
          )
        } else {
          raise @loom.Backtrack
        }
      }
      _ if allow_paragraph_continuation &&
        token_can_start_list_item_continuation_paragraph(
          ctx.peek(),
          context.content_indent,
        ) =>
        parse_list_item_prefixed_paragraph(
          ctx,
          context.content_indent,
          allow_ordered_marker=context.allow_ordered_marker,
        )
      _ => raise @loom.Backtrack
    }
  })
  is Some(_)
}

///|
fn try_parse_list_item_quoted_blank_line_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
) -> Bool {
  guard ctx.peek() is Newline && ctx.peek_ahead(1) is BlockQuoteMarker else {
    return false
  }
  ctx.try_parse(fn() raise @loom.Backtrack {
    ctx.bump(@syntax.NewlineToken)
    let mut saw_blank_line = false
    let mut marker_count = 0
    while ctx.peek() is BlockQuoteMarker {
      ctx.bump(@syntax.BlockQuoteMarkerToken)
      marker_count = marker_count + 1
      if ctx.peek() is BlankLine {
        saw_blank_line = true
        while ctx.peek() is BlankLine {
          ctx.bump(@syntax.BlankLineToken)
        }
        break
      }
    }
    guard saw_blank_line && marker_count >= 2 && ctx.peek() is BlockQuoteMarker else {
      raise @loom.Backtrack
    }
    while ctx.peek() is BlockQuoteMarker {
      ctx.bump(@syntax.BlockQuoteMarkerToken)
    }
    let _ = ctx.node(@syntax.ParagraphNode, fn() {
      parse_list_item_inline_content(
        ctx,
        context.content_indent,
        allow_ordered_marker=context.allow_ordered_marker,
      )
      if ctx.peek() is Newline {
        ctx.bump(@syntax.NewlineToken)
      }
    })
  })
  is Some(_)
}

///|
fn try_parse_list_item_block_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
        parse_block_quote_with_prefix(ctx, None, ListOwned(content_indent))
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
    Text(text) => direct_list_item_text_has_non_blank_content(text)
    _ => true
  }
}

///|
fn list_item_line_starts_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Bool {
  match ctx.peek_ahead(1) {
    Indentation(text) => {
      let indent = @line_metrics.count_indent_columns(text, 0, text.length())
      if indent >= content_indent + 4 || (indent > 3 && indent < content_indent) {
        false
      } else {
        match ctx.peek_ahead(2) {
          ListMarker | OrderedListMarker(_) => true
          _ => false
        }
      }
    }
    _ => false
  }
}

///|
fn prefixed_list_item_block_starts(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Bool {
  match ctx.peek() {
    Indentation(_) => {
      let indent = current_token_leading_indent(ctx)
      if indent < content_indent || indent >= content_indent + 4 {
        false
      } else if current_line_is_link_reference_definition(ctx) {
        true
      } else {
        match ctx.peek_ahead(1) {
          ThematicBreak
          | HeadingMarker(_)
          | CodeFenceOpen(_, _)
          | HtmlBlockOpen(_) => true
          BlockQuoteMarker => !(ctx.peek_ahead(2) is BlankLine)
          _ => false
        }
      }
    }
    _ => false
  }
}

///|
fn next_prefix_requires_list_item_block_dispatch(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Bool {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      Indentation(_) if current_line_is_link_reference_definition(ctx) => false
      Indentation(_) => prefixed_list_item_block_starts(ctx, content_indent)
      _ => false
    }
  })
}

///|
fn decide_list_item_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
  has_paragraph_content~ : Bool,
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let observe_next_line = at_newline && has_paragraph_content
  let next = ctx.peek_ahead(1)
  let facts = ListItemContinuation(ListItemContinuationFacts::{
    next: block_token_fact(next),
    next_indent: if observe_next_line {
      next_list_marker_indent(ctx)
    } else {
      None
    },
    at_newline,
    setext_underline: false,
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
  continuation_decision_from_transition(
    decide_block_container(
      list_item_block_container_state(
        ParagraphMode,
        content_indent~,
        allow_ordered_marker~,
        paragraph_open=has_paragraph_content,
      ),
      facts,
    ),
  )
}

///|
fn gfm_task_marker_value(text : String) -> Bool {
  text == " " || text == "\t" || text == "x" || text == "X"
}

///|
fn gfm_task_has_following_content(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  follow_index : Int32,
) -> Bool {
  let first_is_whitespace = match ctx.peek_ahead(follow_index) {
    Text(text) => text.has_prefix(" ") || text.has_prefix("\t")
    Newline => true
    _ => false
  }
  guard first_is_whitespace else { return false }
  for index = follow_index {
    let token = ctx.peek_ahead(index)
    match token {
      Text(text) if !direct_list_item_text_has_non_blank_content(text) =>
        continue index + 1
      Indentation(_) | Newline => continue index + 1
      CodeFenceClose | HtmlText(_) | CodeText(_) => break false
      _ if is_block_boundary(token) => break false
      _ => break true
    }
  }
}

///|
fn try_parse_gfm_task_list_marker(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  let has_paragraph_content = list_item_line_starts_paragraph(ctx)
  ignore(try_parse_gfm_task_list_marker(ctx))
  match quote_context {
    Some(context) =>
      parse_indexed_inline_container(
        ctx,
        InlineParsePolicy::list_item(allow_ordered_marker~),
        () => {
          decide_block_quote_list_item_continuation(
            ctx, context, has_paragraph_content,
          )
        },
      )
    None =>
      parse_indexed_inline_container(
        ctx,
        InlineParsePolicy::list_item(allow_ordered_marker~),
        () => {
          decide_list_item_continuation(
            ctx,
            content_indent,
            allow_ordered_marker~,
            has_paragraph_content~,
          )
        },
      )
  }
}

///|
fn parse_inline_thematic_break(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, fn() {
    while !(ctx.peek() is Newline) && ctx.peek() != EOF {
      match ctx.peek() {
        Text(_) => ctx.bump(@syntax.TextToken)
        Star => ctx.bump(@syntax.StarToken)
        StarStar => ctx.bump(@syntax.StarStarToken)
        _ => ctx.bump_as_error()
      }
    }
  })
}

///|
fn decide_list_item_setext_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> ContinuationDecision[BlockContinuationAction] {
  let at_newline = ctx.peek() is Newline
  let setext_underline = at_newline &&
    setext_underline_depth_after_newline(
      ctx,
      allow_list_marker=false,
      min_indent=content_indent,
    )
    is Some(_)
  let next = ctx.peek_ahead(1)
  let facts = ListItemContinuation(ListItemContinuationFacts::{
    next: block_token_fact(next),
    next_indent: if at_newline {
      next_list_marker_indent(ctx)
    } else {
      None
    },
    at_newline,
    setext_underline,
    prefix_is_marker_boundary: at_newline &&
    next_prefix_is_list_marker_boundary(ctx, content_indent),
    prefixed_block_start: at_newline &&
    next_prefix_requires_list_item_block_dispatch(ctx, content_indent),
    next_can_continue: at_newline &&
    token_can_continue_list_item_paragraph_after_newline(
      next,
      allow_ordered_marker~,
    ),
  })
  continuation_decision_from_transition(
    decide_block_container(
      list_item_block_container_state(
        SetextMode,
        content_indent~,
        allow_ordered_marker~,
        paragraph_open=true,
      ),
      facts,
    ),
  )
}

///|
/// Keep this policy and decision in sync with
/// `try_parse_list_item_setext_heading`.
fn list_item_has_setext_candidate(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> Bool {
  inline_container_has_setext_candidate(
    ctx,
    InlineParsePolicy::list_item_setext_heading(allow_ordered_marker~),
    () => {
      decide_list_item_setext_continuation(
        ctx,
        content_indent,
        allow_ordered_marker~,
      )
    },
    false,
    false,
    content_indent,
  )
}

///|
fn try_parse_list_item_setext_heading(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> Bool {
  ctx.try_parse(fn() raise @loom.Backtrack {
    let _ = ctx.node(@syntax.HeadingNode, fn() raise @loom.Backtrack {
      parse_indexed_inline_container(
        ctx,
        InlineParsePolicy::list_item_setext_heading(allow_ordered_marker~),
        () => {
          decide_list_item_setext_continuation(
            ctx,
            content_indent,
            allow_ordered_marker~,
          )
        },
      )
      if !consume_setext_underline_after_newline(
          ctx,
          allow_list_marker=false,
          min_indent=content_indent,
        ) {
        raise @loom.Backtrack
      }
    })
  })
  is Some(_)
}

///|
fn current_token_leading_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32 {
  @line_metrics.count_leading_indent(ctx.current_text())
}

///|
fn current_list_marker_body_end_offset(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32? {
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
fn list_padding_before_nested_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  offset : Int32,
) -> Bool {
  ctx.peek_ahead(offset) is Text(text) &&
  !direct_list_item_text_has_non_blank_content(text) &&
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
fn consume_list_item_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32 {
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
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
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
    Text(text) if direct_list_item_text_has_non_blank_content(text) ||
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
fn current_text_reaches_indented_code_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  marker_end_column : Int32,
  content_indent : Int32,
) -> Bool {
  match ctx.peek() {
    Text(text) if direct_list_item_text_has_non_blank_content(text) => {
      let first_content_column = marker_end_column +
        @line_metrics.leading_indent_columns_from(text, marker_end_column)
      first_content_column >= content_indent + 4
    }
    _ => false
  }
}

///|
fn current_indented_text_reaches_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  start_column : Int32,
  target_column : Int32,
) -> Bool {
  match ctx.peek() {
    Indentation(text) => {
      let first_content_column = start_column +
        @line_metrics.leading_indent_columns_from(text, start_column)
      first_content_column >= target_column
    }
    _ => false
  }
}

///|
fn next_indented_text_indent_after_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.NewlineToken)
    match ctx.peek() {
      Indentation(_) => Some(current_token_leading_indent(ctx))
      _ => None
    }
  })
}

///|
fn parse_list_item_prefixed_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
) -> Unit {
  if current_line_is_link_reference_definition(ctx) {
    parse_link_reference_definition(ctx)
    return
  }
  let prefix = match ctx.peek() {
    Indentation(_) => PresentLinePrefix
    _ => abort("parse_list_item_prefixed_block requires indentation")
  }
  match ctx.peek_ahead(1) {
    ThematicBreak => parse_thematic_break_with_prefix(ctx, Some(prefix))
    HeadingMarker(_) => parse_heading_with_prefix(ctx, Some(prefix))
    BlockQuoteMarker =>
      parse_block_quote_with_prefix(
        ctx,
        Some(prefix),
        ListOwned(content_indent),
      )
    CodeFenceOpen(_, _) => parse_code_block_with_prefix(ctx, Some(prefix))
    HtmlBlockOpen(_) =>
      parse_html_block(ctx, Some(prefix), HtmlListItem(content_indent))
    _ => parse_paragraph_with_prefix(ctx, Some(prefix))
  }
}

///|
fn parse_list_item_prefixed_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  allow_ordered_marker~ : Bool,
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    ctx.bump(@syntax.IndentationToken)
    parse_list_item_inline_content(ctx, content_indent, allow_ordered_marker~)
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  })
}

///|
fn try_parse_list_item_indented_flow_at(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
  code_indent : Int32,
) -> Bool {
  let current = ctx.peek()
  let indent = match current {
    Indentation(_) => Some(current_token_leading_indent(ctx))
    _ => None
  }
  // Preserve the old shell's lazy lookahead: code and stop branches never
  // needed the next token, while prefixed flow does.
  let prefixed_block_start = match indent {
    Some(indent) if indent >= context.content_indent && indent < code_indent =>
      prefixed_list_item_block_starts(ctx, context.content_indent)
    _ => false
  }
  let next = match indent {
    Some(indent) if indent >= context.content_indent && indent < code_indent =>
      ctx.peek_ahead(1)
    _ => EOF
  }
  match
    decide_list_item_indented_flow(
      current, next, indent, context, code_indent, prefixed_block_start,
    ) {
    Stop => false
    IndentedCode => {
      parse_indented_code_block_at_min_indent(ctx, code_indent)
      true
    }
    NestedList =>
      parse_nested_list_at_current_marker(ctx, context.content_indent)
    PrefixedBlock => {
      parse_list_item_prefixed_block(ctx, context.content_indent)
      true
    }
    PrefixedParagraph => {
      parse_list_item_prefixed_paragraph(
        ctx,
        context.content_indent,
        allow_ordered_marker=context.allow_ordered_marker,
      )
      true
    }
  }
}

///|
fn try_parse_list_item_indented_flow(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
) -> Bool {
  try_parse_list_item_indented_flow_at(
    ctx,
    context,
    context.marker_end_column + 4,
  )
}

///|
fn emit_current_token_with_actual_kind(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(
    ctx.peek().to_raw(),
  )
  ctx.bump(kind)
}

///|
fn emit_indented_code_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  match ctx.peek() {
    Indentation(_) | Text(_) => ctx.bump(@syntax.IndentationToken)
    _ => ()
  }
  while !(ctx.peek() is Newline) &&
        !(ctx.peek() is BlankLine) &&
        ctx.peek() != EOF {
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
fn indented_code_body_continues(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Bool {
  match ctx.peek() {
    Indentation(_) => current_token_leading_indent(ctx) >= min_indent
    Newline | BlankLine => true
    token if token_is_indented_code_leftover(token) =>
      current_token_leading_indent(ctx) >= min_indent
    _ => false
  }
}

///|
fn consume_indented_code_body_while(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  continues : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Bool,
) -> Unit {
  while continues(ctx) {
    match ctx.peek() {
      Newline => ctx.bump(@syntax.NewlineToken)
      BlankLine => ctx.bump(@syntax.BlankLineToken)
      _ => emit_indented_code_line(ctx)
    }
  }
}

///|
fn consume_indented_code_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Unit {
  consume_indented_code_body_while(ctx, ctx => {
    indented_code_body_continues(ctx, min_indent)
  })
}

///|
/// Probe transactionally: every enclosing quote must still own the line.
/// Quoted blanks belong to the code only if an indented line follows them.
fn consume_quoted_indented_code_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  quote : BlockQuoteLineContext,
) -> Bool {
  while true {
    guard consume_block_quote_marker_count(ctx, quote.ownership, quote.depth)
      is Some(columns) else {
      return false
    }
    if ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
      continue
    }
    return (
        ctx.peek() is Indentation(_) ||
        token_is_indented_code_leftover(ctx.peek())
      ) &&
      current_quoted_content_indent(ctx, columns) >= min_indent
  }
  false
}

///|
/// The caller has established the first line's indentation. Further lines
/// must retain the complete quote prefix and the code's relative indent.
fn consume_quoted_indented_code_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  quote : BlockQuoteLineContext,
) -> Unit {
  while true {
    emit_indented_code_line(ctx)
    guard ctx.peek() is Newline else { break }
    ctx.bump(@syntax.NewlineToken)
    guard ctx.lookahead(() => {
      consume_quoted_indented_code_prefix(ctx, min_indent, quote)
    }) else {
      break
    }
    ignore(consume_quoted_indented_code_prefix(ctx, min_indent, quote))
  }
}

///|
fn parse_indented_code_block_from_current_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent~ : Int32,
) -> Unit {
  ctx.with_reuse_scope(@loom.ReuseScope((52, min_indent)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      emit_indented_code_line(ctx)
      if ctx.peek() is Newline {
        ctx.bump(@syntax.NewlineToken)
      }
      consume_indented_code_body(ctx, min_indent)
    })
  })
}

///|
/// Parse continuation blocks after the inline body. The order is the
/// container grammar: newline-prefixed blocks, indented flow, blank-line
/// continuation, another indented flow, then nested lists.
fn parse_list_item_flow_after_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
  has_paragraph_content : Bool,
) -> Unit {
  if context.quote_context is Some(quote) {
    parse_quoted_list_item_flow(ctx, context, quote)
    return
  }
  while try_parse_list_item_block_after_newline(
          ctx,
          context.content_indent,
          allow_prefixed_blocks=has_paragraph_content,
        ) {
    ()
  }
  while try_parse_list_item_indented_flow(ctx, context) {
    ()
  }
  while try_continue_list_item_after_blank_line(
          ctx,
          context,
          allow_paragraph_continuation=has_paragraph_content,
        ) {
    ()
  }
  while try_parse_list_item_indented_flow(ctx, context) {
    ()
  }
  let nested_flow_consumed = parse_nested_list_item_flow(
    ctx,
    context.content_indent,
  )
  if nested_flow_consumed {
    while try_continue_list_item_after_blank_line(
            ctx,
            context,
            allow_paragraph_continuation=true,
          ) {
      ()
    }
  }
}

///|
fn parse_list_item_code_fence_tail(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  context : ListItemFlowContext,
) -> Unit {
  while try_continue_list_item_after_blank_line(
          ctx,
          context,
          allow_paragraph_continuation=true,
        ) {
    ()
  }
  while try_parse_list_item_indented_flow(ctx, context) {
    ()
  }
}

///|
fn parse_list_item_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  content_indent : Int32,
  marker_end_column : Int32,
  allow_ordered_marker~ : Bool,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  // Marker width affects every child block even if the item start is unchanged.
  ctx.with_reuse_scope(
    @loom.ReuseScope((32, marker_end_column, content_indent)),
    fn() {
      let context = ListItemFlowContext::{
        content_indent,
        marker_end_column,
        allow_ordered_marker,
        quote_context,
      }
      if list_padding_before_nested_block(ctx, 0) {
        // Padding belongs to the outer item, not to its first child. With
        // five or more columns the child is indented code, not a block.
        if columns_after(ctx.current_text(), marker_end_column) >=
          content_indent + 4 {
          parse_indented_code_block_from_current_line(
            ctx,
            min_indent=content_indent + 4,
          )
          parse_list_item_flow_after_body(ctx, context, false)
          return
        }
        ctx.bump(@syntax.IndentationToken)
      }
      let starts_reference_definition = current_line_is_link_reference_definition(
        ctx,
      )
      let has_paragraph_content = !starts_reference_definition &&
        list_item_line_starts_paragraph(ctx)
      match ctx.peek() {
        ListMarker => {
          parse_list_at_min_indent_with_first_item_column(
            ctx,
            0,
            Some(context.content_indent),
          )
          parse_list_item_flow_after_body(ctx, context, true)
          return
        }
        OrderedListMarker(_) => {
          parse_ordered_list_at_min_indent_with_first_item_column(
            ctx,
            0,
            Some(context.content_indent),
          )
          parse_list_item_flow_after_body(ctx, context, true)
          return
        }
        BlockQuoteMarker => {
          let owner = match quote_context {
            Some(quote) => QuotedListOwned(quote, content_indent)
            None => ListOwned(content_indent)
          }
          parse_block_quote_with_prefix(ctx, None, owner)
          parse_list_item_flow_after_body(ctx, context, true)
          return
        }
        CodeFenceOpen(_, _) => {
          match quote_context {
            Some(quote) => {
              parse_quoted_code_block_with_prefix(
                ctx,
                None,
                quote_depth=physical_quote_depth(quote.ownership, quote.depth),
              )
              parse_list_item_flow_after_body(ctx, context, true)
            }
            None => {
              parse_code_block(ctx)
              parse_list_item_code_fence_tail(ctx, context)
            }
          }
          return
        }
        HtmlBlockOpen(_) => {
          let container = match quote_context {
            Some(quote) => HtmlQuotedListItem(quote, content_indent)
            None => HtmlListItem(content_indent)
          }
          parse_html_block(ctx, None, container)
          parse_list_item_flow_after_body(ctx, context, false)
          return
        }
        HeadingMarker(_) => {
          parse_heading(ctx)
          parse_list_item_flow_after_body(ctx, context, true)
          return
        }
        _ => ()
      }
      if starts_reference_definition {
        parse_link_reference_definition(ctx)
      } else if current_text_reaches_indented_code_column(
          ctx, marker_end_column, content_indent,
        ) {
        parse_indented_code_block_from_current_line(
          ctx,
          min_indent=marker_end_column + 4,
        )
      } else if line_at_offset_is_thematic_break(ctx, 0) {
        parse_inline_thematic_break(ctx)
      } else if !has_paragraph_content ||
        !list_item_has_setext_candidate(
          ctx,
          content_indent,
          allow_ordered_marker~,
        ) ||
        !try_parse_list_item_setext_heading(
          ctx,
          content_indent,
          allow_ordered_marker~,
        ) {
        parse_list_item_inline_content(
          ctx,
          content_indent,
          allow_ordered_marker~,
          quote_context~,
        )
      }
      if !has_paragraph_content {
        ignore(try_continue_empty_list_item_after_newline(ctx, context))
      }
      if quote_context is None &&
        ctx.peek() is Newline &&
        ctx.peek_ahead(1) is BlockQuoteMarker &&
        ctx.peek_ahead(2) is BlockQuoteMarker {
        ignore(try_parse_list_item_quoted_blank_line_continuation(ctx, context))
      }
      parse_list_item_flow_after_body(ctx, context, has_paragraph_content)
    },
  )
}

///|
/// Parse a single list item: ListMarker followed by inline content.
fn parse_list_item_with_marker_start_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  marker_start_column : Int32?,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  let start_column = match marker_start_column {
    Some(column) => column
    None => current_token_leading_indent(ctx)
  }
  ctx.with_reuse_scope(@loom.ReuseScope((30, start_column)), fn() {
    parse_list_item_with_marker_start_column_in_context(
      ctx,
      marker_start_column,
      quote_context~,
    )
  })
}

///|
fn parse_list_item_with_marker_start_column_in_context(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  marker_start_column : Int32?,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  let _ = ctx.node(@syntax.ListItemNode, fn() {
    let marker_start_column = match marker_start_column {
      Some(column) => column
      None => consume_list_item_prefix(ctx)
    }
    let content_indent = current_list_item_content_indent(
      ctx, marker_start_column,
    )
    let marker_end_column = columns_after(
      ctx.current_text().to_owned(),
      marker_start_column,
    )
    ctx.bump(@syntax.ListMarkerToken)
    parse_list_item_body(
      ctx,
      content_indent,
      marker_end_column,
      allow_ordered_marker=true,
      quote_context~,
    )
  })
}

///|
/// Parse an ordered list: one or more ListItems using the same delimiter.
fn parse_ordered_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_ordered_list_at_min_indent(ctx, 0)
}

///|
/// The ordered-list counterpart preserves the same inline marker-column rule
/// when an ordered list is nested directly in a list item.
fn parse_ordered_list_at_min_indent_with_first_item_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  first_item_marker_start_column : Int32?,
) -> Unit {
  ctx.with_reuse_scope(
    @loom.ReuseScope(
      (42, min_indent, first_item_marker_start_column.unwrap_or(-1)),
    ),
    fn() {
      let _ = ctx.node(@syntax.OrderedListNode, fn() {
        match current_ordered_list_marker(ctx) {
          Some(opening_marker) =>
            parse_list_items_at_min_indent(
              ctx,
              Ordered(opening_marker),
              min_indent,
              first_item_marker_start_column,
            )
          None => ()
        }
      })
    },
  )
}

///|
fn parse_ordered_list_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Unit {
  parse_ordered_list_at_min_indent_with_first_item_column(ctx, min_indent, None)
}

///|
/// Parse a single ordered list item: OrderedListMarker followed by inline content.
fn parse_ordered_list_item_with_marker_start_column(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  marker_start_column : Int32?,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  let start_column = match marker_start_column {
    Some(column) => column
    None => current_token_leading_indent(ctx)
  }
  ctx.with_reuse_scope(@loom.ReuseScope((31, start_column)), fn() {
    parse_ordered_list_item_with_marker_start_column_in_context(
      ctx,
      marker_start_column,
      quote_context~,
    )
  })
}

///|
fn parse_ordered_list_item_with_marker_start_column_in_context(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  marker_start_column : Int32?,
  quote_context~ : BlockQuoteLineContext? = None,
) -> Unit {
  let _ = ctx.node(@syntax.ListItemNode, fn() {
    let marker_start_column = match marker_start_column {
      Some(column) => column
      None => consume_list_item_prefix(ctx)
    }
    let content_indent = current_list_item_content_indent(
      ctx, marker_start_column,
    )
    let marker_end_column = columns_after(
      ctx.current_text().to_owned(),
      marker_start_column,
    )
    ctx.bump(@syntax.OrderedListMarkerToken)
    parse_list_item_body(
      ctx,
      content_indent,
      marker_end_column,
      allow_ordered_marker=false,
      quote_context~,
    )
  })
}

///|
fn parse_thematic_break_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, fn() {
    match prefix {
      Some(_) => ctx.bump(@syntax.IndentationToken)
      None => ()
    }
    ctx.bump(@syntax.ThematicBreakToken)
    if ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
  })
}

///|
fn parse_thematic_break(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.ThematicBreakNode, fn() {
    ctx.bump(@syntax.ThematicBreakToken)
    if ctx.peek() is BlankLine {
      ctx.bump(@syntax.BlankLineToken)
    }
  })
}

///|
fn html_newline_run_continues(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  for i = 1 {
    match ctx.peek_ahead(i) {
      HtmlText(_) => break true
      Newline => continue i + 1
      _ => break false
    }
  }
}

///|
fn consume_html_block_html_text_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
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
fn consume_deferred_html_line(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while !(ctx.peek() is Newline) &&
        !(ctx.peek() is BlankLine) &&
        ctx.peek() != EOF {
    ctx.bump(@syntax.TextToken)
  }
  if ctx.peek() is Newline {
    ctx.bump(@syntax.NewlineToken)
  }
}

///|
/// Unlike a paragraph, an HTML body cannot lazily leave its owning item.
fn consume_quoted_list_html_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  quote : BlockQuoteLineContext,
  content_indent : Int32,
) -> Bool {
  guard consume_block_quote_marker_count(ctx, quote.ownership, quote.depth)
    is Some(columns) else {
    return false
  }
  guard ctx.peek() is Indentation(_) &&
    current_quoted_content_indent(ctx, columns) >= content_indent else {
    return false
  }
  ctx.bump(@syntax.IndentationToken)
  true
}

///|
fn consume_container_html_block_body(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  container : HtmlBlockContainerContext,
) -> Unit {
  match container {
    HtmlBlockQuote =>
      while ctx.peek() is BlockQuoteMarker ||
            (
              ctx.peek() is Indentation(_) &&
              ctx.peek_ahead(1) is BlockQuoteMarker
            ) {
        if ctx.peek() is Indentation(_) {
          ctx.bump(@syntax.IndentationToken)
        }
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
      while ctx.lookahead(() => {
              consume_quoted_list_html_prefix(ctx, quote, content_indent)
            }) {
        ignore(consume_quoted_list_html_prefix(ctx, quote, content_indent))
        consume_deferred_html_line(ctx)
      }
    HtmlRoot => ()
  }
}

///|
/// Root reuse is unsafe when an edit can reinterpret a raw body line as a
/// blockquote continuation and move the HTML block under that container.
fn root_html_block_reuse_is_context_free(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Bool {
  ctx.lookahead(() => {
    match prefix {
      Some(_) => ctx.bump(@syntax.IndentationToken)
      None => ()
    }
    ctx.bump(@syntax.HtmlBlockOpenToken)
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
    match ctx.peek() {
      HtmlText(line) =>
        !@line_metrics.line_starts_with_block_quote_marker(line, 0)
      _ => true
    }
  })
}

///|
fn parse_html_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
  container : HtmlBlockContainerContext,
) -> Unit {
  let open_token = match prefix {
    Some(_) => ctx.peek_ahead(1)
    None => ctx.peek()
  }
  let open_kind = match open_token {
    HtmlBlockOpen(line) =>
      match @lexer.classify_html_block_opening(line[:]) {
        Some(kind) => kind
        None => abort("parse_html_block expected a classified HtmlBlockOpen")
      }
    _ => abort("parse_html_block expected HtmlBlockOpen")
  }
  let parse_body = fn() {
    match prefix {
      Some(_) => ctx.bump(@syntax.IndentationToken)
      None => ()
    }
    ctx.bump(@syntax.HtmlBlockOpenToken)
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
    match open_kind {
      Type6 => {
        match container {
          HtmlRoot => consume_html_block_html_text_body(ctx)
          HtmlBlockQuote | HtmlListItem(_) | HtmlQuotedListItem(_, _) =>
            consume_container_html_block_body(ctx, container)
        }
        while ctx.peek() is Newline {
          ctx.bump(@syntax.NewlineToken)
        }
      }
      Type7 =>
        // Type 7 leaves LineStart after open, so body lines are ordinary
        // tokens until blank / EOF (deferred body under ModeLexer).
        while !(ctx.peek() is BlankLine) && ctx.peek() != EOF {
          match ctx.peek() {
            Newline => ctx.bump(@syntax.NewlineToken)
            HtmlText(_) => ctx.bump(@syntax.HtmlTextToken)
            _ => ctx.bump(@syntax.TextToken)
          }
        }
      Type1(_) | Until(_) => {
        // Types 1–5: HtmlText body until closing delimiter (or EOF).
        consume_html_block_html_text_body(ctx)
        // Trailing newline run before EOF: when a delimiter-terminated block
        // runs to end-of-document without finding its closing tag, blank lines
        // at the end are part of the block content, not structural separators.
        while ctx.peek() is Newline {
          ctx.bump(@syntax.NewlineToken)
        }
      }
    }
  }
  let may_reuse = container is HtmlRoot &&
    root_html_block_reuse_is_context_free(ctx, prefix)
  let scope_tag = if may_reuse { 0 } else { 1 }
  ctx.with_reuse_scope(@loom.ReuseScope(("html_block", scope_tag)), fn() {
    let _ = ctx.node(@syntax.HtmlBlockNode, parse_body)
  })
}

///|
/// Parse a fenced code block: CodeFenceOpen, content lines, CodeFenceClose.
fn parse_code_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_code_block_with_prefix(ctx, None)
}

///|
fn parse_code_block_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
) -> Unit {
  ctx.with_reuse_scope(
    @loom.ReuseScope((50, if prefix is Some(_) { 1 } else { 0 })),
    fn() {
      let _ = ctx.node(@syntax.CodeBlockNode, fn() {
        match prefix {
          Some(_) => ctx.bump(@syntax.IndentationToken)
          None => ()
        }
        ctx.bump(@syntax.CodeFenceOpenToken)
        while !(ctx.peek() is CodeFenceClose) && ctx.peek() != EOF {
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
        if ctx.peek() is Newline {
          ctx.bump(@syntax.NewlineToken)
        }
      })
    },
  )
}

///|
fn parse_quoted_code_block_with_prefix(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  prefix : LinePrefix?,
  quote_depth~ : Int32,
) -> Unit {
  ctx.with_reuse_scope(@loom.ReuseScope((51, quote_depth)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      match prefix {
        Some(_) => ctx.bump(@syntax.IndentationToken)
        None => ()
      }
      ctx.bump(@syntax.CodeFenceOpenToken)
      while ctx.peek() != EOF {
        match ctx.peek() {
          CodeFenceClose => {
            ctx.bump(@syntax.CodeFenceCloseToken)
            if ctx.peek() is Newline {
              ctx.bump(@syntax.NewlineToken)
            }
            break
          }
          CodeText(_) => ctx.bump(@syntax.CodeTextToken)
          Indentation(_) if ctx.peek_ahead(1) is BlockQuoteMarker &&
            ctx.lookahead(() => {
              ctx.bump(@syntax.IndentationToken)
              @line_metrics.quote_marker_count(ctx.current_text()) ==
              quote_depth
            }) => ctx.bump(@syntax.IndentationToken)
          BlockQuoteMarker if @line_metrics.quote_marker_count(
              ctx.current_text(),
            ) ==
            quote_depth => ctx.bump(@syntax.BlockQuoteMarkerToken)
          Newline => ctx.bump(@syntax.NewlineToken)
          BlankLine | _ => break
        }
      }
    })
  })
}

///|
/// Parse an indented code block: 4+ spaces of indentation per line.
/// Consumes all subsequent Indentation lines and blank lines until
/// a non-indented, non-blank line terminates the block.
fn parse_indented_code_block_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
) -> Unit {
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
fn parse_indented_code_block(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_indented_code_block_at_min_indent(ctx, 4)
}

///|
/// Blockquote-owned indented code. Continues across marked lines; stops at
/// unmarked breaks (CommonMark examples 236, 252).
fn parse_quoted_indented_code_block_at_min_indent(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  min_indent : Int32,
  quote : BlockQuoteLineContext,
) -> Unit {
  // An edit just after this node can change the quote-owned continuation.
  ctx.with_reuse_scope(@loom.ReuseScope((54, min_indent, quote.depth)), fn() {
    let _ = ctx.node(@syntax.CodeBlockNode, fn() {
      consume_quoted_indented_code_body(ctx, min_indent, quote)
    })
  })
}
