///|
/// The source offset where the definition that starts here ends, or `None`
/// without one. Its text is read like that of a paragraph, without the quote
/// markers and indentation of its lines, and it cannot reach past the paragraph
/// or over a line that underlines a Setext heading.
fn scan_reference_definition_end(ctx : Ctx) -> Int32? {
  ctx.lookahead(() => {
    let texts : Array[StringView] = []
    // Where each line break ends, in that text and in the source.
    let line_ends : Map[Int32, Int32] = Map([])
    let mut length = 0
    let mut paragraph_ends = false
    let cursor = @link_syntax.new_reference_definition_cursor(index => {
      while texts.length() <= index {
        guard !paragraph_ends && !(ctx.peek() is EOF) else { return None }
        let text = ctx.current_text()
        length += text.length()
        texts.push(text)
        if at_line_break(ctx) {
          line_ends[length] = ctx.current_range().end.value
          match decide_text_block_line(ctx) {
            Continue(line) => ignore(line.enter(ctx))
            SetextUnderline | Stop => paragraph_ends = true
          }
        } else {
          ctx.bump(kind=@syntax.TextToken)
        }
      }
      Some(texts[index])
    })
    @link_syntax.scan_reference_definition_cursor(cursor).map(definition => {
      guard line_ends.get(definition.end) is Some(end) else {
        guard ctx.peek() is EOF else {
          abort("reference definition ended inside a line")
        }
        ctx.current_range().start.value
      }
      end
    })
  })
}

///|
/// The source offset where the definition on the current line ends. The caller
/// knows that the line, measured in its container, is not indented code, so any
/// indentation is skipped. Behind a list marker the lexer reads it as text.
fn current_link_reference_definition_end(ctx : Ctx) -> Int32? {
  ctx.lookahead(() => {
    consume_line_prefix(ctx, token_is_blank(ctx.peek()))
    guard ctx.peek() is LeftBracket else { return None }
    scan_reference_definition_end(ctx)
  })
}

///|
fn current_line_is_link_reference_definition(ctx : Ctx) -> Bool {
  current_link_reference_definition_end(ctx) is Some(_)
}

///|
fn parse_link_reference_definition(ctx : Ctx) -> Unit {
  // Scan inside `ctx.node` so the scanner's lookahead past the definition
  // (e.g. a multiline title closing delimiter) is tracked automatically by
  // `lookahead_len` without needing a separate node key.
  ignore(
    ctx.node(@syntax.LinkReferenceDefinitionNode, () => {
      guard current_link_reference_definition_end(ctx) is Some(end) else {
        abort("reference-definition parser requires a complete definition")
      }
      consume_line_prefix(ctx, token_is_blank(ctx.peek()))
      while ctx.current_range().start.value < end {
        if at_line_break(ctx) && ctx.current_range().end.value < end {
          guard decide_paragraph_continuation(ctx) is Some(line) else {
            abort("reference definition crossed its container boundary")
          }
          ignore(line.enter(ctx))
        } else if at_line_break(ctx) {
          consume_newline(ctx)
        } else {
          // Here a `>` is text, and must not read as a quote marker.
          ctx.bump(kind=@syntax.TextToken)
        }
      }
      guard ctx.current_range().start.value == end else {
        abort("reference-definition parser did not reach its scanned end")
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
          labels.insert(
            @link_syntax.DefinitionSyntax(
              @paragraph_text.of_definition(@seam.SyntaxNode(child)).text,
            ).label,
          )
        BlockQuoteNode | UnorderedListNode | OrderedListNode | ListItemNode =>
          visit(child)
        _ => ()
      }
    }
  }
  visit(root)
  labels
}
