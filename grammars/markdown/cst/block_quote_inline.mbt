// Shared inline-node shell for ordinary and repeated nested blockquotes.
// Callers provide continuation and Setext-prefix policies; this file owns the
// paragraph/heading node lifecycle and checkpoint semantics.

///|
fn[T : InlineContinuationAction] parse_block_quote_paragraph_with_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  decide : () -> ContinuationDecision[T],
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    parse_indexed_inline_container(ctx, InlineParsePolicy::paragraph(), decide)
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  })
}

///|
fn[T : InlineContinuationAction] try_parse_block_quote_setext_heading_with_continuation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  decide : () -> ContinuationDecision[T],
  underline_depth : () -> Int32?,
  consume_underline : () -> Unit,
) -> Bool {
  ctx.try_parse(fn() raise @loom.Backtrack {
    let _ = ctx.node(@syntax.HeadingNode, fn() raise @loom.Backtrack {
      parse_indexed_inline_container(
        ctx,
        InlineParsePolicy::paragraph(),
        decide,
      )
      if underline_depth() is Some(_) {
        consume_underline()
      } else {
        raise @loom.Backtrack
      }
    })
  })
  is Some(_)
}
