// Recursive descent parser for simplified JSX with streaming-prefix error recovery.

///|
const MAX_DEPTH : Int32 = 512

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
fn at_close_tag(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  ctx.peek() is @token.OpenTagStart && ctx.peek_ahead(1) is @token.Slash
}

///|
fn peek_close_tag_name(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> String? {
  ctx.lookahead(() => {
    ctx.bump(@syntax.OpenTagStartToken)
    ctx.bump(@syntax.SlashToken)
    if ctx.peek() is @token.TagName {
      Some(ctx.current_text().to_owned())
    } else {
      None
    }
  })
}

///|
fn emit_close_tag(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_name : String,
) -> Unit {
  ctx.bump(@syntax.OpenTagStartToken)
  ctx.bump(@syntax.SlashToken)
  if ctx.peek() is @token.TagName {
    ctx.bump(@syntax.TagNameToken)
  }
  match ctx.peek() {
    @token.TagEnd => ctx.bump(@syntax.TagEndToken)
    _ => ctx.error_at_current("Truncated close tag: </" + tag_name + ">")
  }
}

///|
fn parse_text_leaf(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.TextLeaf, () => ctx.bump(@syntax.TextToken))
}

///|
fn parse_expr_span(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.ExprSpanNode, fn() {
    ctx.bump(@syntax.BraceOpenToken)
    while true {
      match ctx.peek() {
        @token.ExprRawText => ctx.bump(@syntax.ExprRawTextToken)
        @token.ExprStringUnterminated => {
          ctx.error_at_current("Unterminated string literal in expression")
          ctx.bump(@syntax.ExprStringUnterminatedToken)
        }
        @token.BraceClose => {
          ctx.bump(@syntax.BraceCloseToken)
          return
        }
        _ => {
          ctx.error_at_current("Unclosed expression: missing '}'")
          return
        }
      }
    }
  })
}

///|
fn parse_attribute(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = ctx.node(@syntax.AttrNode, fn() {
    ctx.bump(@syntax.AttrNameToken)
    if ctx.peek() is @token.Eq {
      ctx.bump(@syntax.EqToken)
      match ctx.peek() {
        @token.AttrStringLit => ctx.bump(@syntax.AttrStringLitToken)
        @token.AttrStringLitUnterminated => {
          ctx.error_at_current("Unterminated attribute string literal")
          ctx.bump(@syntax.AttrStringLitUnterminatedToken)
        }
        @token.BraceOpen => parse_expr_span(ctx)
        _ => ctx.error_at_current("Expected attribute value")
      }
    }
  })
}

///|
fn parse_element(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  depth~ : Int32,
) -> Unit {
  if depth > MAX_DEPTH {
    ctx.error_at_current("Maximum JSX nesting depth exceeded")
    skip_until_progress(ctx, @token.is_sync_point)
    return
  }
  let _ = ctx.node(@syntax.ElementNode, fn() {
    ctx.bump(@syntax.OpenTagStartToken)
    let tag_name = if ctx.peek() is @token.TagName {
      let name = ctx.current_text().to_owned()
      ctx.bump(@syntax.TagNameToken)
      name
    } else {
      ctx.error_at_current("Expected tag name")
      ""
    }
    while true {
      match ctx.peek() {
        @token.SelfCloseEnd => {
          ctx.bump(@syntax.SelfCloseEndToken)
          return
        }
        @token.TagEnd => {
          ctx.bump(@syntax.TagEndToken)
          parse_content(ctx, tag_name, depth=depth + 1)
          return
        }
        @token.AttrName => parse_attribute(ctx)
        @token.EOF => {
          ctx.error_at_current("Truncated tag: <" + tag_name + ">")
          return
        }
        _ => {
          ctx.error_at_current("Unexpected token in tag")
          skip_until_progress(ctx, @token.is_sync_point)
        }
      }
    }
  })
}

///|
fn parse_content(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  tag_name : String,
  depth~ : Int32,
) -> Unit {
  while !ctx.at_eof() {
    if at_close_tag(ctx) {
      match peek_close_tag_name(ctx) {
        Some(name) if name == tag_name => {
          emit_close_tag(ctx, tag_name)
          return
        }
        Some(other) => {
          ctx.error_at_current(
            "Mismatched close tag: expected </" +
            tag_name +
            ">, got </" +
            other +
            ">",
          )
          ctx.insert_empty(@syntax.ErrorToken)
          return
        }
        None => {
          emit_close_tag(ctx, tag_name)
          return
        }
      }
    }
    match ctx.peek() {
      @token.OpenTagStart => parse_element(ctx, depth~)
      @token.FragmentOpen => parse_fragment(ctx, depth~)
      @token.FragmentClose => {
        ctx.error_at_current(
          "Mismatched close tag: expected </" + tag_name + ">, got </>",
        )
        ctx.insert_empty(@syntax.ErrorToken)
        return
      }
      @token.Text => parse_text_leaf(ctx)
      @token.BraceOpen => parse_expr_span(ctx)
      _ => {
        ctx.error_at_current("Unexpected token in element content")
        skip_until_progress(ctx, @token.is_sync_point)
      }
    }
  }
  ctx.error_at_current("Unclosed JSX element: <" + tag_name + ">")
}

///|
fn parse_fragment(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  depth~ : Int32,
) -> Unit {
  if depth > MAX_DEPTH {
    ctx.error_at_current("Maximum JSX nesting depth exceeded")
    skip_until_progress(ctx, @token.is_sync_point)
    return
  }
  let _ = ctx.node(@syntax.FragmentNode, fn() {
    ctx.bump(@syntax.FragmentOpenToken)
    parse_fragment_content(ctx, depth=depth + 1)
  })
}

///|
fn parse_fragment_content(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  depth~ : Int32,
) -> Unit {
  while !ctx.at_eof() {
    if at_close_tag(ctx) {
      let got = match peek_close_tag_name(ctx) {
        Some(name) => "</" + name + ">"
        None => "</"
      }
      ctx.error_at_current("Mismatched close tag: expected </>, got " + got)
      ctx.insert_empty(@syntax.ErrorToken)
      return
    }
    match ctx.peek() {
      @token.FragmentClose => {
        ctx.bump(@syntax.FragmentCloseToken)
        return
      }
      @token.OpenTagStart => parse_element(ctx, depth~)
      @token.FragmentOpen => parse_fragment(ctx, depth~)
      @token.Text => parse_text_leaf(ctx)
      @token.BraceOpen => parse_expr_span(ctx)
      _ => {
        ctx.error_at_current("Unexpected token in fragment content")
        skip_until_progress(ctx, @token.is_sync_point)
      }
    }
  }
  ctx.error_at_current("Unclosed JSX fragment")
}

///|
fn parse_jsx_root(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  if ctx.at_eof() {
    ctx.error_at_current("Empty JSX input")
    ctx.insert_empty(@syntax.ErrorToken)
    return
  }
  while !ctx.at_eof() {
    if at_close_tag(ctx) {
      ctx.error_at_current("Unexpected close tag")
      let _ = ctx.node(@syntax.ErrorNode, fn() {
        ctx.bump(@syntax.ErrorToken)
        ctx.bump(@syntax.ErrorToken)
        if ctx.peek() is @token.TagName {
          ctx.bump(@syntax.ErrorToken)
        }
        if ctx.peek() is @token.TagEnd {
          ctx.bump(@syntax.ErrorToken)
        }
      })
      continue
    }
    match ctx.peek() {
      @token.OpenTagStart => parse_element(ctx, depth=0)
      @token.FragmentOpen => parse_fragment(ctx, depth=0)
      @token.Text => parse_text_leaf(ctx)
      @token.BraceOpen => parse_expr_span(ctx)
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
  let snap = jsx_language.parse_once(source, source_id~)
  (snap.syntax.cst_node(), snap.diagnostics)
}
