///|
fn run_with_continuation_context(
  source_id : @diagnostic.SourceId,
  source : String,
  f : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Unit,
) -> Unit {
  let lang = @loom.Language(lexer=@lexer.make_markdown_lexer(), parse=f)
  ignore(lang.parse_once(source_id, source))
}

///|
/// Advance to the first Newline softbreak. A source that begins with `\n`
/// tokenizes that leading break as BlankLine, which is not the observation
/// point used by the inline continuation driver.
fn seek_continuation_newline(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  while !(ctx.peek() is Newline) && ctx.peek() != EOF {
    match ctx.peek() {
      BlankLine => ctx.bump(@syntax.BlankLineToken)
      Text(_) => ctx.bump(@syntax.TextToken)
      Indentation(_) => ctx.bump(@syntax.IndentationToken)
      _ => abort("continuation fixture could not reach newline")
    }
  }
  guard ctx.peek() is Newline else {
    abort("continuation fixture source lacks a newline softbreak")
  }
}

///|
fn assert_decision_at_newline_pure(
  source_id : @diagnostic.SourceId,
  source : String,
  decision : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Unit,
) -> Unit raise {
  let mut failure : String? = None
  run_with_continuation_context(source_id, source, fn(ctx) {
    seek_continuation_newline(ctx)
    let before_range = ctx.current_range()
    decision(ctx)
    if ctx.current_range() != before_range {
      failure = Some(
        "expected token range \{@debug.to_string(before_range)}, got \{@debug.to_string(ctx.current_range())}",
      )
    }
  })
  match failure {
    Some(msg) => fail(msg)
    None => ()
  }
}

///|
fn assert_decision_at_start_pure(
  source_id : @diagnostic.SourceId,
  source : String,
  decision : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind]) -> Unit,
) -> Unit raise {
  let mut failure : String? = None
  run_with_continuation_context(source_id, source, fn(ctx) {
    let before_range = ctx.current_range()
    decision(ctx)
    if ctx.current_range() != before_range {
      failure = Some(
        "expected token range \{@debug.to_string(before_range)}, got \{@debug.to_string(ctx.current_range())}",
      )
    }
  })
  match failure {
    Some(msg) => fail(msg)
    None => ()
  }
}

///|
test "continuation decisions: root variants" {
  let source_id = @diagnostic.SourceId("markdown-continuation-root-variants")
  assert_decision_at_newline_pure(source_id, "para\nbar\n", no_prefix => {
    match decide_root_paragraph_continuation(no_prefix) {
      Continue(ContinueNoPrefix) => ()
      _ => abort("expected root NoPrefix")
    }
  })

  // Indented thematic-break-looking line (indent >= 4) continues as text.
  // Bare "\n---\n" / "\n ---\n" stop via prefix dispatch or block boundary.
  assert_decision_at_newline_pure(source_id, "para\n    ---\n", thematic => {
    match decide_root_paragraph_continuation(thematic) {
      Continue(ContinueIndentedStructuralPrefix) => ()
      _ => abort("expected root IndentedStructuralPrefix")
    }
  })

  // Lone list marker continues as text; "\n- item\n" interrupts as a list.
  assert_decision_at_newline_pure(source_id, "para\n-\n", list_marker => {
    match decide_root_paragraph_continuation(list_marker) {
      Continue(ContinueListMarkerPrefix) => ()
      _ => abort("expected root ListMarkerPrefix")
    }
  })

  // Ordered markers with start != 1 are ListMarkerPrefix continuations.
  assert_decision_at_newline_pure(source_id, "para\n2. x\n", ordered => {
    match decide_root_paragraph_continuation(ordered) {
      Continue(ContinueListMarkerPrefix) => ()
      _ => abort("expected root ListMarkerPrefix for non-1 ordered marker")
    }
  })

  // Type 7 HTML block opens do not interrupt paragraphs.
  assert_decision_at_newline_pure(source_id, "Foo\n<a href=\"bar\">\nbaz\n", type7 => {
    match decide_root_paragraph_continuation(type7) {
      Continue(ContinueInlineHtmlPrefix) => ()
      _ => abort("expected root InlineHtmlPrefix for type 7")
    }
  })
}

///|
test "continuation decisions: root Stop" {
  let source_id = @diagnostic.SourceId("markdown-continuation-root-stop")
  assert_decision_at_newline_pure(source_id, "para\n\n", blank => {
    match decide_root_paragraph_continuation(blank) {
      Stop => ()
      _ => abort("expected root Stop for blank line")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n---\n", thematic => {
    match decide_root_paragraph_continuation(thematic) {
      Stop => ()
      _ => abort("expected root Stop for bare thematic break")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n- item\n", list_item => {
    match decide_root_paragraph_continuation(list_item) {
      Stop => ()
      _ => abort("expected root Stop for list item")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n1. x\n", ordered_one => {
    match decide_root_paragraph_continuation(ordered_one) {
      Stop => ()
      _ => abort("expected root Stop for ordered start 1")
    }
  })

  // Type 6 HTML block opens interrupt paragraphs.
  assert_decision_at_newline_pure(source_id, "para\n</td>\n", type6 => {
    match decide_root_paragraph_continuation(type6) {
      Stop => ()
      _ => abort("expected root Stop for type 6 HtmlBlockOpen")
    }
  })
}

///|
test "continuation decisions: setext variants" {
  let source_id = @diagnostic.SourceId("markdown-continuation-setext-variants")
  assert_decision_at_newline_pure(source_id, "para\nbar\n", no_prefix => {
    match decide_setext_continuation(no_prefix) {
      Continue(ContinueNoPrefix) => ()
      _ => abort("expected setext NoPrefix")
    }
  })

  // Ordered marker at the post-newline cursor becomes text when start != 1.
  assert_decision_at_newline_pure(source_id, "para\n2. x\n", ordered => {
    match decide_setext_continuation(ordered) {
      Continue(ContinueOrderedMarkerAsText) => ()
      _ => abort("expected setext OrderedMarkerAsText")
    }
  })
}

///|
test "continuation decisions: setext Stop" {
  let source_id = @diagnostic.SourceId("markdown-continuation-setext-stop")
  assert_decision_at_start_pure(source_id, "bar\n", not_newline => {
    match decide_setext_continuation(not_newline) {
      Stop => ()
      _ => abort("expected setext Stop when not at newline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n===\n", underline => {
    match decide_setext_continuation(underline) {
      Stop => ()
      _ => abort("expected setext Stop for underline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n---\n", thematic => {
    match decide_setext_continuation(thematic) {
      Stop => ()
      _ => abort("expected setext Stop for thematic underline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n1. x\n", ordered_one => {
    match decide_setext_continuation(ordered_one) {
      Stop => ()
      _ => abort("expected setext Stop for ordered start 1")
    }
  })
}

///|
fn assert_root_setext_candidate_is_complete(
  source : String,
  prefixed : Bool,
) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-root-setext-candidate-parity")
  let prefix = current_line_prefix(prefixed)
  let mut candidate = false
  let mut parsed = false
  run_with_continuation_context(source_id, source, fn(ctx) {
    candidate = root_paragraph_has_setext_candidate(ctx, prefix)
  })
  run_with_continuation_context(source_id, source, fn(ctx) {
    parsed = try_parse_setext_heading(ctx, prefix)
  })
  guard !parsed || candidate else {
    abort("root Setext candidate scan rejected a valid heading")
  }
}

///|
fn run_with_list_item_setext_body_context(
  source_id : @diagnostic.SourceId,
  source : String,
  f : (@loom.SyntaxContext[@token.Token, @syntax.SyntaxKind], Int32) -> Unit,
) -> Unit {
  run_with_continuation_context(source_id, source, fn(ctx) {
    let marker_start_column = consume_list_item_prefix(ctx)
    let content_indent = current_list_item_content_indent(
      ctx, marker_start_column,
    )
    ctx.bump(@syntax.ListMarkerToken)
    f(ctx, content_indent)
  })
}

///|
fn assert_list_item_setext_candidate_is_complete(source : String) -> Unit {
  let source_id = @diagnostic.SourceId("markdown-list-setext-candidate-parity")
  let mut candidate = false
  let mut parsed = false
  run_with_list_item_setext_body_context(source_id, source, fn(ctx, indent) {
    candidate = list_item_has_setext_candidate(
      ctx,
      indent,
      allow_ordered_marker=true,
    )
  })
  run_with_list_item_setext_body_context(source_id, source, fn(ctx, indent) {
    parsed = try_parse_list_item_setext_heading(
      ctx,
      indent,
      allow_ordered_marker=true,
    )
  })
  guard !parsed || candidate else {
    abort("list-item Setext candidate scan rejected a valid heading")
  }
}

///|
test "Setext candidate scan admits every full-parser success" {
  for
    case in [
      ("Title\n---\n", false),
      ("Foo *bar\nbaz*\n====\n", false),
      ("`Foo\n----\n`\n", false),
      ("  Indented\n  ===\n", true),
      ("Foo\n2. continuation\n---\n", false),
    ] {
    let (source, prefixed) = case
    assert_root_setext_candidate_is_complete(source, prefixed)
  }
  for
    source in [
      "- Listed\n  ---\n", "- Foo *bar\n  baz*\n  ===\n", "- x `a\n  b`\n  ---\n",
    ] {
    assert_list_item_setext_candidate_is_complete(source)
  }
}

///|
test "continuation decisions: block-quote variants" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-block-quote-variants",
  )
  assert_decision_at_newline_pure(source_id, "para\n> bar\n", marker_no_prefix => {
    match decide_block_quote_paragraph_continuation(marker_no_prefix) {
      Continue(ContinueQuoteMarker(ContinuationPrefixKind::NoPrefix)) => ()
      _ => abort("expected MarkerAndPrefix(NoPrefix)")
    }
  })

  // Indented thematic-break-looking line after `>` continues as text.
  assert_decision_at_newline_pure(source_id, "para\n>    ---\n", marker_thematic => {
    match decide_block_quote_paragraph_continuation(marker_thematic) {
      Continue(ContinueQuoteMarker(IndentedStructuralPrefix)) => ()
      _ => abort("expected MarkerAndPrefix(IndentedStructuralPrefix)")
    }
  })

  // Ordered markers with start != 1 continue as text after `>`.
  assert_decision_at_newline_pure(source_id, "para\n>2. x\n", marker_list => {
    match decide_block_quote_paragraph_continuation(marker_list) {
      Continue(ContinueQuoteMarker(ListMarkerPrefix)) => ()
      _ => abort("expected MarkerAndPrefix(ListMarkerPrefix)")
    }
  })

  // Four or more literal columns before `>` are not an explicit quote
  // continuation marker.
  assert_decision_at_newline_pure(source_id, "para\n    > bar\n", over_indented_marker => {
    match decide_block_quote_paragraph_continuation(over_indented_marker) {
      Continue(ContinueQuoteMarker(_)) =>
        abort("over-indented quote must not be an explicit marker")
      _ => ()
    }
  })

  assert_decision_at_newline_pure(source_id, "para\nbar\n", prefix_only => {
    match decide_block_quote_paragraph_continuation(prefix_only) {
      Continue(ContinueQuoteLazy(ContinuationPrefixKind::NoPrefix)) => ()
      _ => abort("expected PrefixOnly(NoPrefix)")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n    ---\n", prefix_thematic => {
    match decide_block_quote_paragraph_continuation(prefix_thematic) {
      Continue(ContinueQuoteLazy(IndentedStructuralPrefix)) => ()
      _ => abort("expected PrefixOnly(IndentedStructuralPrefix)")
    }
  })

  // CommonMark 238: ≥4-space indented list marker is lazy paragraph text.
  assert_decision_at_newline_pure(source_id, "para\n    - bar\n", prefix_indented_list => {
    match decide_block_quote_paragraph_continuation(prefix_indented_list) {
      Continue(ContinueQuoteLazy(IndentedStructuralPrefix)) => ()
      _ =>
        abort("expected PrefixOnly(IndentedStructuralPrefix) for indented list")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n2. x\n", prefix_list => {
    match decide_block_quote_paragraph_continuation(prefix_list) {
      Continue(ContinueQuoteLazy(ListMarkerPrefix)) => ()
      _ => abort("expected PrefixOnly(ListMarkerPrefix)")
    }
  })
}

///|
test "continuation decisions: block-quote Stop" {
  let source_id = @diagnostic.SourceId("markdown-continuation-block-quote-stop")
  assert_decision_at_newline_pure(source_id, "para\n---\n", thematic => {
    match decide_block_quote_paragraph_continuation(thematic) {
      Stop => ()
      _ => abort("expected block-quote Stop for thematic break")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n- item\n", list_item => {
    match decide_block_quote_paragraph_continuation(list_item) {
      Stop => ()
      _ => abort("expected block-quote Stop for list item")
    }
  })
}

///|
test "continuation decisions: block-quote setext variants" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-block-quote-setext-variants",
  )
  assert_decision_at_newline_pure(source_id, "para\n> bar\n", marker => {
    match decide_block_quote_heading_continuation(marker) {
      Continue(ContinueQuoteMarker(ContinuationPrefixKind::NoPrefix)) => ()
      _ => abort("expected block-quote setext MarkerAndPrefix(NoPrefix)")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n>2. x\n", ordered => {
    match decide_block_quote_heading_continuation(ordered) {
      Continue(ContinueQuoteMarker(ListMarkerPrefix)) => ()
      _ =>
        abort("expected block-quote setext MarkerAndPrefix(ListMarkerPrefix)")
    }
  })
}

///|
test "continuation decisions: block-quote setext Stop" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-block-quote-setext-stop",
  )
  assert_decision_at_start_pure(source_id, "bar\n", not_newline => {
    match decide_block_quote_heading_continuation(not_newline) {
      Stop => ()
      _ => abort("expected block-quote setext Stop when not at newline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n> ===\n", underline => {
    match decide_block_quote_heading_continuation(underline) {
      Stop => ()
      _ => abort("expected block-quote setext Stop for underline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n> ---\n", thematic_underline => {
    match decide_block_quote_heading_continuation(thematic_underline) {
      Stop => ()
      _ => abort("expected block-quote setext Stop for thematic underline")
    }
  })
}

///|
test "continuation decisions: list-item variants" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-list-item-variants",
  )
  assert_decision_at_newline_pure(source_id, "para\nchild\n", no_prefix => {
    match
      decide_list_item_continuation(
        no_prefix,
        2,
        allow_ordered_marker=true,
        has_paragraph_content=true,
      ) {
      Continue(ContinueNoPrefix) => ()
      _ => abort("expected list-item NoPrefix")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n  child\n", indentation => {
    match
      decide_list_item_continuation(
        indentation,
        2,
        allow_ordered_marker=true,
        has_paragraph_content=true,
      ) {
      Continue(ContinueIndentationPrefix) => ()
      _ => abort("expected list-item IndentationPrefix")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n2. child\n", ordered => {
    match
      decide_list_item_continuation(
        ordered,
        2,
        allow_ordered_marker=true,
        has_paragraph_content=true,
      ) {
      Continue(ContinueOrderedMarkerAsText) => ()
      _ => abort("expected list-item OrderedMarkerAsText")
    }
  })
}

///|
test "continuation decisions: list-item Stop" {
  let source_id = @diagnostic.SourceId("markdown-continuation-list-item-stop")
  assert_decision_at_newline_pure(source_id, "para\nchild\n", no_paragraph => {
    match
      decide_list_item_continuation(
        no_paragraph,
        2,
        allow_ordered_marker=true,
        has_paragraph_content=false,
      ) {
      Stop => ()
      _ => abort("expected list-item Stop without paragraph content")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n# heading\n", boundary => {
    match
      decide_list_item_continuation(
        boundary,
        2,
        allow_ordered_marker=true,
        has_paragraph_content=true,
      ) {
      Stop => ()
      _ => abort("expected list-item Stop at block boundary")
    }
  })
}

///|
test "continuation decisions: list-item setext variants" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-list-item-setext-variants",
  )
  assert_decision_at_newline_pure(source_id, "para\nchild\n", no_prefix => {
    match
      decide_list_item_setext_continuation(
        no_prefix,
        2,
        allow_ordered_marker=true,
      ) {
      Continue(ContinueNoPrefix) => ()
      _ => abort("expected list-item setext NoPrefix")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n  child\n", indentation => {
    match
      decide_list_item_setext_continuation(
        indentation,
        2,
        allow_ordered_marker=true,
      ) {
      Continue(ContinueIndentationPrefix) => ()
      _ => abort("expected list-item setext IndentationPrefix")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n2. child\n", ordered => {
    match
      decide_list_item_setext_continuation(
        ordered,
        2,
        allow_ordered_marker=true,
      ) {
      Continue(ContinueOrderedMarkerAsText) => ()
      _ => abort("expected list-item setext OrderedMarkerAsText")
    }
  })
}

///|
test "continuation decisions: list-item setext Stop" {
  let source_id = @diagnostic.SourceId(
    "markdown-continuation-list-item-setext-stop",
  )
  assert_decision_at_newline_pure(source_id, "para\n===\n", underline => {
    match
      decide_list_item_setext_continuation(
        underline,
        0,
        allow_ordered_marker=true,
      ) {
      Stop => ()
      _ => abort("expected list-item setext Stop for underline")
    }
  })

  assert_decision_at_newline_pure(source_id, "para\n# heading\n", boundary => {
    match
      decide_list_item_setext_continuation(
        boundary,
        2,
        allow_ordered_marker=true,
      ) {
      Stop => ()
      _ => abort("expected list-item setext Stop at block boundary")
    }
  })
}

///|
test "continuation action rolls back with SyntaxContext lookahead" {
  let source_id = @diagnostic.SourceId("markdown-continuation-action-rollback")
  assert_decision_at_newline_pure(source_id, "para\nchild\n", ctx => {
    ctx.lookahead(() => {
      match decide_root_paragraph_continuation(ctx) {
        Continue(action) => InlineContinuationAction::apply(action, ctx)
        Stop => abort("expected paragraph continuation")
      }
    })
  })
}
