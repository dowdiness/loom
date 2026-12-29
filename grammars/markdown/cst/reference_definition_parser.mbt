///|
/// Scan the paragraph that starts here in the active container. A definition
/// cannot reach past its paragraph.
fn current_reference_definition_scan(
  ctx : Ctx,
) -> @link_syntax.LinkReferenceDefinitionMatch? {
  ctx.lookahead(fn() {
    let texts : Array[StringView] = []
    let mut paragraph_ends = false
    let cursor = @link_syntax.new_reference_definition_cursor(offset => {
      while texts.length() <= offset {
        match ctx.peek() {
          EOF | BlankLine => return None
          _ if paragraph_ends => return None
          token => {
            paragraph_ends = token is Newline &&
              decide_paragraph_continuation(ctx) is None
            texts.push(ctx.current_text())
            ctx.bump(kind=@syntax.TextToken)
          }
        }
      }
      Some(texts[offset])
    })
    @link_syntax.scan_reference_definition_cursor(cursor)
  })
}

///|
/// The definition on the current line. The caller knows that the line, measured
/// in its container, is not indented code, so any indentation is skipped.
fn current_link_reference_definition(
  ctx : Ctx,
) -> @link_syntax.LinkReferenceDefinitionMatch? {
  ctx.lookahead(() => {
    consume_line_prefix(ctx, ctx.peek() is Indentation(_))
    guard ctx.peek() is LeftBracket else { return None }
    current_reference_definition_scan(ctx)
  })
}

///|
fn current_line_is_link_reference_definition(ctx : Ctx) -> Bool {
  current_link_reference_definition(ctx) is Some(_)
}

///|
fn parse_link_reference_definition(ctx : Ctx) -> Unit {
  let indented = ctx.peek() is Indentation(_)
  // Lowering reads the node's text by itself, where four columns are code.
  let code_indented = indented && current_token_leading_indent(ctx) > 3
  consume_line_prefix(ctx, code_indented)
  // Scan inside `ctx.node` so the classifier's lookahead past the definition
  // (e.g. a multiline title closing delimiter) is tracked automatically by
  // `lookahead_len` without needing a separate node key.
  ignore(
    ctx.node(@syntax.LinkReferenceDefinitionNode, () => {
      guard current_link_reference_definition(ctx) is Some(definition) else {
        abort("reference-definition parser requires a complete definition")
      }
      consume_line_prefix(ctx, indented && !code_indented)
      let mut consumed = 0
      while consumed < definition.end {
        let token_length = ctx.current_text().length()
        guard token_length > 0 else {
          abort("reference-definition parser stopped before its classified end")
        }
        guard consumed + token_length <= definition.end else {
          abort("reference-definition classifier ended inside a token")
        }
        ctx.bump()
        consumed = consumed + token_length
      }
      guard consumed == definition.end else {
        abort("reference-definition parser did not reach its classified end")
      }
    }),
  )
}

///|
/// Parse the definitions at the head of a paragraph, and return whether text
/// goes on from them. A definition cannot interrupt a paragraph, nor can the
/// line after one open a block that would not.
fn parse_reference_definitions(ctx : Ctx) -> Bool {
  while true {
    parse_link_reference_definition(ctx)
    let rejoins = try_consume(ctx, () => {
      let carried = consume_carried_prefix(ctx)
      if carried.line_interrupts_paragraph(ctx) {
        None
      } else {
        Some(())
      }
    })
    guard rejoins is Some(_) else { return false }
    guard current_line_is_link_reference_definition(ctx) else { return true }
  } nobreak {
    false
  }
}

///|
/// The labels that the document defines. Definitions are blocks, so only the
/// containers of blocks are searched.
fn defined_labels(root : @seam.CstNode) -> Set[String] {
  let labels : Set[String] = Set([])
  letrec visit = fn(node : @seam.CstNode) -> Unit {
    for element in node.elements() {
      guard element is Node(child) else { continue }
      match @syntax.SyntaxKind::from_raw(child.kind()) {
        LinkReferenceDefinitionNode =>
          if @link_syntax.defined_label(child.text()) is Some(label) {
            labels.insert(label)
          }
        BlockQuoteNode | UnorderedListNode | OrderedListNode | ListItemNode =>
          visit(child)
        _ => ()
      }
    }
  }
  visit(root)
  labels
}
