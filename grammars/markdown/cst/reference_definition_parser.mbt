///|
fn current_reference_definition_scan(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> @link_syntax.ReferenceDefinitionScanOutcome {
  ctx.lookahead(fn() {
    let texts : Array[StringView] = []
    let cursor = @link_syntax.new_reference_definition_cursor(offset => {
      while texts.length() <= offset {
        match ctx.peek() {
          EOF | BlankLine => return None
          _ => {
            texts.push(ctx.current_text())
            ctx.bump(@syntax.TextToken)
          }
        }
      }
      Some(texts[offset])
    })
    @link_syntax.scan_reference_definition_cursor(cursor)
  })
}

///|
fn current_link_reference_definition(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> @link_syntax.LinkReferenceDefinitionMatch? {
  let possible_opener = match ctx.peek() {
    LeftBracket => true
    Indentation(_) =>
      current_token_leading_indent(ctx) <= 3 && ctx.peek_ahead(1) is LeftBracket
    _ => false
  }
  guard possible_opener else { return None }
  match current_reference_definition_scan(ctx) {
    @link_syntax.ReferenceDefinitionFound(definition) => Some(definition)
    _ => None
  }
}

///|
fn current_line_is_link_reference_definition(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  current_link_reference_definition(ctx) is Some(_)
}

///|
fn current_line_has_invalid_reference_definition_angle_destination(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  let possible_opener = match ctx.peek() {
    LeftBracket => true
    Indentation(_) =>
      current_token_leading_indent(ctx) <= 3 && ctx.peek_ahead(1) is LeftBracket
    _ => false
  }
  possible_opener &&
  current_reference_definition_scan(ctx) is InvalidAngleDestinationLiteral
}

///|
fn parse_link_reference_definition(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  guard current_link_reference_definition(ctx) is Some(definition) else {
    abort("reference-definition parser requires a complete definition")
  }
  let _ = ctx.node(@syntax.LinkReferenceDefinitionNode, fn() {
    let mut consumed = 0
    while consumed < definition.end {
      let token_length = ctx.current_text().length()
      guard token_length > 0 else {
        abort("reference-definition parser stopped before its classified end")
      }
      guard consumed + token_length <= definition.end else {
        abort("reference-definition classifier ended inside a token")
      }
      emit_current_token_with_actual_kind(ctx)
      consumed = consumed + token_length
    }
    guard consumed == definition.end else {
      abort("reference-definition parser did not reach its classified end")
    }
  })
}

///|
/// A malformed angle destination remains an ordinary paragraph, but block
/// ownership emits its tokens literally so inline recovery cannot reinterpret
/// the candidate.
fn parse_invalid_reference_definition_angle_destination_paragraph(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.ParagraphNode, fn() {
    parse_indexed_inline_angles_in_literal_line(
      ctx,
      InlineParsePolicy::paragraph(),
    )
    parse_indexed_inline_container(ctx, InlineParsePolicy::paragraph(), () => {
      decide_root_paragraph_continuation(ctx)
    })
    if ctx.peek() is Newline {
      ctx.bump(@syntax.NewlineToken)
    }
  })
}
