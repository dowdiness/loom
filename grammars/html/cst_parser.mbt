// Recursive descent parser for simplified HTML with error recovery.
//
// This is a simplified tree builder, NOT a full HTML5 spec parser.
// Out of scope: optional closing tags, implied elements, foster parenting,
// namespace handling, entity references, and attribute value resolution.

///|
const MAX_DEPTH : Int32 = 512

///|
fn close_matches_top(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_stack : Array[String],
) -> Bool {
  match (ctx.peek(), tag_stack.last()) {
    (@token.CloseTag(close_name), Some(open_name)) =>
      ascii_lower_tag_name(close_name) == ascii_lower_tag_name(open_name)
    _ => false
  }
}

///|
fn skip_until_progress(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  stop : (@token.Token) -> Bool,
) -> Unit {
  if !ctx.at_eof() && stop(ctx.peek()) {
    ctx.bump_as_error()
  }
  let _ = ctx.skip_until(stop)
}

///|
fn parse_element(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_stack : Array[String],
  depth~ : Int32,
) -> Unit {
  if depth > MAX_DEPTH {
    ctx.error_at_current("Maximum HTML nesting depth exceeded")
    skip_until_progress(ctx, @token.is_sync_point)
    return
  }

  match ctx.peek() {
    @token.OpenTag(name) => {
      let tag_name = name
      let kind = @syntax.classify_element(tag_name)
      let is_void = match kind {
        Some(value) => @syntax.is_void_element(value)
        None => false
      }
      let is_raw = match kind {
        Some(value) => @syntax.is_raw_text_element(value)
        None => false
      }
      let _ = ctx.node(@syntax.ElementNode, fn() {
        ctx.bump(@syntax.OpenTagToken)
        if is_void {
          return
        }
        let base = tag_stack.length()
        tag_stack.push(tag_name)
        if is_raw {
          match ctx.peek() {
            @token.RawText => {
              let _ = ctx.node(@syntax.RawTextLeaf, () => {
                ctx.bump(@syntax.RawTextToken)
              })
            }
            _ => ()
          }
          finish_element(ctx, tag_stack, tag_name)
          while tag_stack.length() > base {
            ignore(tag_stack.pop())
          }
          return
        }
        parse_content(ctx, tag_stack, tag_name, depth=depth + 1)
        while tag_stack.length() > base {
          ignore(tag_stack.pop())
        }
      })
    }
    _ => {
      ctx.error_at_current("Expected HTML element")
      ctx.insert_empty(@syntax.ErrorNode)
    }
  }
}

///|
fn parse_content(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_stack : Array[String],
  tag_name : String,
  depth~ : Int32,
) -> Unit {
  while !ctx.at_eof() {
    match ctx.peek() {
      @token.CloseTag(name) => {
        if close_matches_top(ctx, tag_stack) {
          ctx.bump(@syntax.CloseTagToken)
          return
        }
        match tag_stack.last() {
          Some(expected_name) =>
            ctx.error_at_current(
              "Mismatched close tag: expected </" +
              expected_name +
              ">, got </" +
              name +
              ">",
            )
          None => ctx.error_at_current("Unexpected close tag: </" + name + ">")
        }
        ctx.insert_empty(@syntax.ErrorNode)
        return
      }
      @token.OpenTag(_) => parse_element(ctx, tag_stack, depth~)
      @token.Text => {
        let _ = ctx.node(@syntax.TextLeaf, () => ctx.bump(@syntax.TextToken))
      }
      _ => {
        ctx.error_at_current("Unexpected token in element content")
        skip_until_progress(ctx, @token.is_sync_point)
      }
    }
  }
  ctx.error_at_current("Unclosed element: " + tag_name)
}

///|
fn finish_element(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_stack : Array[String],
  tag_name : String,
) -> Unit {
  match ctx.peek() {
    @token.CloseTag(name) =>
      if close_matches_top(ctx, tag_stack) {
        ctx.bump(@syntax.CloseTagToken)
      } else {
        match tag_stack.last() {
          Some(expected_name) =>
            ctx.error_at_current(
              "Mismatched close tag: expected </" +
              expected_name +
              ">, got </" +
              name +
              ">",
            )
          None => ctx.error_at_current("Unexpected close tag: </" + name + ">")
        }
        ctx.insert_empty(@syntax.ErrorNode)
      }
    _ => {
      ctx.error_at_current("Expected </" + tag_name + ">")
      ctx.insert_empty(@syntax.ErrorNode)
    }
  }
}

///|
fn parse_html_root(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let tag_stack : Array[String] = []
  if ctx.at_eof() {
    ctx.error_at_current("Empty HTML input")
    ctx.insert_empty(@syntax.ErrorNode)
    return
  }
  while !ctx.at_eof() {
    match ctx.peek() {
      @token.OpenTag(_) => parse_element(ctx, tag_stack, depth=0)
      @token.Comment => {
        let _ = ctx.node(@syntax.CommentNode, () => {
          ctx.bump(@syntax.CommentToken)
        })
      }
      @token.Doctype => {
        let _ = ctx.node(@syntax.DoctypeNode, () => {
          ctx.bump(@syntax.DoctypeToken)
        })
      }
      @token.Text => {
        let _ = ctx.node(@syntax.TextLeaf, () => ctx.bump(@syntax.TextToken))
      }
      _ => {
        ctx.error_at_current("Unexpected token")
        skip_until_progress(ctx, @token.is_sync_point)
      }
    }
  }
}

///|
pub fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snap = html_language.parse_once(source, source_id~)
  (snap.syntax.cst_node(), snap.diagnostics)
}
