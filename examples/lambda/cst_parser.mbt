// Recursive descent CST parser for Lambda Calculus on MoonBit 1.0 loom API.

// ─── Grammar helpers ──────────────────────────────────────────────────────────

///|
fn token_starts_expression(token : @token.Token) -> Bool {
  match token {
    @token.If
    | @token.LeftParen
    | @token.LBrace
    | @token.Hole
    | @token.Identifier
    | @token.Integer => true
    _ => false
  }
}

///|
fn token_is_binary_operator(token : @token.Token) -> Bool {
  match token {
    @token.Plus | @token.Minus => true
    _ => false
  }
}

///|
fn token_starts_application_atom(token : @token.Token) -> Bool {
  match token {
    @token.LeftParen
    | @token.LBrace
    | @token.Identifier
    | @token.Integer
    | @token.Hole => true
    _ => false
  }
}

///|
/// Consume consecutive Newline tokens, emitting each into the CST.
fn consume_newline_tokens(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32 {
  for count = 0 {
    guard ctx.peek() == @token.Newline else { break count }
    ctx.bump(@syntax.NewlineToken)
    continue count + 1
  }
}

///|
/// Consume Newline and Semicolon tokens as block delimiters.
fn consume_delimiters(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32 {
  let mut count = 0
  while true {
    match ctx.peek() {
      @token.Newline => ctx.bump(@syntax.NewlineToken)
      @token.Semicolon => ctx.bump(@syntax.SemicolonToken)
      _ => break
    }
    count += 1
  }
  count
}

///|
fn consume_soft_newlines_if(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  pred : (@token.Token) -> Bool,
) -> Unit {
  if pred(ctx.peek_past(t => t == @token.Newline)) {
    ctx.bump_while(t => t == @token.Newline, as_=@syntax.NewlineToken)
  }
}

///|
fn consume_soft_newlines_before_expression(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  consume_soft_newlines_if(ctx, token_starts_expression)
}

///|
fn consume_soft_newlines_before_expected(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  expected : @token.Token,
) -> Unit {
  consume_soft_newlines_if(ctx, t => t == expected)
}

///|
fn consume_soft_newlines_before_binary_operator(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  consume_soft_newlines_if(ctx, token_is_binary_operator)
}

///|
fn consume_soft_newlines_before_application_atom(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  consume_soft_newlines_if(ctx, token_starts_application_atom)
}

///|
/// Expect a specific token, consuming optional soft newlines before it.
/// Returns true when the token was consumed, false when recovery fired.
fn lambda_expect(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  expected : @token.Token,
  kind : @syntax.SyntaxKind,
) -> Bool {
  consume_soft_newlines_before_expected(ctx, expected)
  if ctx.eat(expected, as_=kind) {
    true
  } else {
    if expected == @token.Else {
      let current = ctx.current_range()
      let replacement = if ctx.at_eof() { " else _" } else { " else _ " }
      let range = try! @diagnostic.TextRange::from_offsets(
        current.start().value(),
        current.start().value(),
      )
      let span = @diagnostic.SourceSpan(ctx.source_id(), range)
      let fix = try! @diagnostic.DiagnosticFix(
        ctx.source_id(),
        title="Insert missing else branch",
        applicability=@diagnostic.FixApplicability::Always,
        edits=[@diagnostic.TextReplacement(range, replacement)],
      )
      ctx.report(
        @diagnostic.Diagnostic(
          origin=@diagnostic.DiagnosticOrigin("parser"),
          severity=@diagnostic.DiagnosticSeverity::all()[0],
          code=Some(@diagnostic.DiagnosticCode("loom.lambda.expected_else")),
          message="Expected else",
          labels=[
            @diagnostic.DiagnosticLabel(
              @diagnostic.LabelStyle::Primary,
              span,
              None,
            ),
          ],
          notes=["An if expression requires an else branch"],
          fixes=[fix],
        ),
      )
    } else {
      ctx.error_at_current("Expected " + @token.print_token(expected))
    }
    ctx.insert_empty(@syntax.ErrorToken)
    false
  }
}

///|
/// Skip malformed paren payload while preserving parent-level sync tokens.
fn skip_until_paren_close_or_sync(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Int32 {
  let mut paren_depth = 0
  let mut brace_depth = 0
  let mut skipped = 0
  let stop = fn(token : @token.Token) -> Bool {
    if token == @token.EOF {
      true
    } else if token == @token.RightParen {
      paren_depth == 0 && brace_depth == 0
    } else if token == @token.RBrace {
      brace_depth == 0 && paren_depth == 0
    } else {
      paren_depth == 0 && brace_depth == 0 && @token.is_sync_point(token)
    }
  }
  if stop(ctx.peek()) {
    return 0
  }
  ignore(
    ctx.node(@syntax.ErrorNode, () => {
      while !ctx.at_eof() {
        let token = ctx.peek()
        if stop(token) {
          break
        }
        if token == @token.RightParen && paren_depth > 0 {
          paren_depth = paren_depth - 1
        } else if token == @token.LeftParen {
          paren_depth = paren_depth + 1
        } else if token == @token.RBrace && brace_depth > 0 {
          brace_depth = brace_depth - 1
        } else if token == @token.LBrace {
          brace_depth = brace_depth + 1
        }
        ctx.bump_as_error()
        skipped = skipped + 1
      }
    }),
  )
  skipped
}

// ─── Grammar (entry point + rules) ───────────────────────────────────────────

///|
fn parse_expression(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  parse_expression_with_mode(ctx, true)
}

///|
fn parse_expression_with_mode(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_newline_application : Bool,
) -> Unit {
  consume_soft_newlines_before_expression(ctx)
  ignore(parse_binary_op(ctx, allow_newline_application))
}

///|
fn parse_binary_op(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_newline_application : Bool,
) -> @loom.CompletedMarker {
  let lhs = parse_application(ctx, allow_newline_application)
  consume_soft_newlines_before_binary_operator(ctx)
  match ctx.peek() {
    @token.Plus | @token.Minus =>
      ctx.wrap(lhs, @syntax.BinaryExpr, fn() {
        while true {
          consume_soft_newlines_before_binary_operator(ctx)
          match ctx.peek() {
            @token.Plus => {
              ctx.bump(@syntax.PlusToken)
              ignore(parse_application(ctx, allow_newline_application))
            }
            @token.Minus => {
              ctx.bump(@syntax.MinusToken)
              ignore(parse_application(ctx, allow_newline_application))
            }
            _ => break
          }
        }
      })
    _ => lhs
  }
}

///|
fn parse_application(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_newline_application : Bool,
) -> @loom.CompletedMarker {
  if allow_newline_application {
    consume_soft_newlines_before_application_atom(ctx)
  }
  let head = parse_atom(ctx, allow_newline_application)
  if allow_newline_application {
    consume_soft_newlines_before_application_atom(ctx)
  }
  match ctx.peek() {
    @token.LeftParen
    | @token.LBrace
    | @token.Identifier
    | @token.Integer
    | @token.Hole =>
      ctx.wrap(head, @syntax.AppExpr, fn() {
        while true {
          if allow_newline_application {
            consume_soft_newlines_before_application_atom(ctx)
          }
          match ctx.peek() {
            @token.LeftParen
            | @token.LBrace
            | @token.Identifier
            | @token.Integer
            | @token.Hole => ignore(parse_atom(ctx, allow_newline_application))
            _ => break
          }
        }
      })
    _ => head
  }
}

///|
fn token_starts_definition(token : @token.Token) -> Bool {
  match token {
    @token.Fn | @token.Let => true
    _ => false
  }
}

///|
fn parse_definition_item(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  match ctx.peek() {
    @token.Fn => parse_fn_item(ctx)
    @token.Let => parse_let_item(ctx)
    _ => ()
  }
}

///|
/// Parse block expression: { ((FnDef | LetDef) (Newline|;))* Expression? }
pub fn parse_block_expr(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> @loom.CompletedMarker {
  ctx.node(@syntax.BlockExpr, fn() {
    ctx.bump(@syntax.LBraceToken) // {
    let _ = consume_delimiters(ctx)
    if ctx.peek() == @token.RBrace {
      ctx.error_at_current("Empty block expression")
      ctx.bump(@syntax.RBraceToken) // }
      return
    }
    while token_starts_definition(ctx.peek()) {
      parse_definition_item(ctx)
      let delim_count = consume_delimiters(ctx)
      if delim_count == 0 && ctx.peek() != @token.RBrace && !ctx.at_eof() {
        ctx.error_at_current("Expected ';' or newline between definitions")
      }
    }
    let _ = consume_delimiters(ctx)
    if ctx.peek() != @token.RBrace && !ctx.at_eof() {
      parse_expression(ctx)
    }
    let _ = consume_delimiters(ctx)
    if !lambda_expect(ctx, @token.RBrace, @syntax.RBraceToken) {
      let _ = skip_until_paren_close_or_sync(ctx)
      if ctx.peek() == @token.RBrace {
        ctx.bump(@syntax.RBraceToken)
      }
    }
  })
}

///|
fn token_after_soft_newlines(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  start_index : Int32,
) -> @token.Token? {
  for index = start_index {
    match ctx.peek_ahead(index) {
      @token.EOF => break None
      @token.Newline => continue index + 1
      token => break Some(token)
    }
  }
}

///|
fn token_after_matching_right_paren(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> @token.Token? {
  for index = 1, paren_depth = 0 {
    match ctx.peek_ahead(index) {
      @token.EOF => break None
      @token.LeftParen => continue index + 1, paren_depth + 1
      @token.RightParen =>
        if paren_depth == 0 {
          break token_after_soft_newlines(ctx, index + 1)
        } else {
          continue index + 1, paren_depth - 1
        }
      _ => continue index + 1, paren_depth
    }
  }
}

///|
fn left_paren_starts_arrow_lambda(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Bool {
  match token_after_matching_right_paren(ctx) {
    Some(@token.FatArrow) => true
    _ => false
  }
}

///|
fn parse_arrow_lambda(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_newline_application : Bool,
) -> @loom.CompletedMarker {
  ctx.recover(@syntax.LambdaExpr, sync_at=@token.is_sync_point, () => {
    let _ = parse_param_list(ctx, allow_empty=false)
    if !lambda_expect(ctx, @token.FatArrow, @syntax.FatArrowToken) {
      raise @loom.Recover
    }
    ignore(
      ctx.node(@syntax.LambdaBody, fn() {
        match ctx.peek() {
          @token.LBrace => ignore(parse_block_expr(ctx))
          _ => parse_expression_with_mode(ctx, allow_newline_application)
        }
      }),
    )
  })
}

///|
fn parse_atom(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_newline_application : Bool,
) -> @loom.CompletedMarker {
  match ctx.peek() {
    @token.Integer =>
      ctx.node(@syntax.IntLiteral, fn() { ctx.bump(@syntax.IntToken) })
    @token.Identifier =>
      ctx.node(@syntax.VarRef, fn() { ctx.bump(@syntax.IdentToken) })
    @token.If =>
      ctx.recover(@syntax.IfExpr, sync_at=@token.is_sync_point, () => {
        ctx.bump(@syntax.IfKeyword)
        ignore(
          ctx.node(@syntax.IfCondition, fn() {
            parse_expression_with_mode(ctx, allow_newline_application)
          }),
        )
        if !lambda_expect(ctx, @token.Then, @syntax.ThenKeyword) {
          raise @loom.Recover
        }
        ignore(
          ctx.node(@syntax.IfThen, fn() {
            parse_expression_with_mode(ctx, allow_newline_application)
          }),
        )
        if !lambda_expect(ctx, @token.Else, @syntax.ElseKeyword) {
          raise @loom.Recover
        }
        ignore(
          ctx.node(@syntax.IfElse, fn() {
            parse_expression_with_mode(ctx, allow_newline_application)
          }),
        )
      })
    @token.Hole =>
      ctx.node(@syntax.HoleLiteral, fn() { ctx.bump(@syntax.HoleToken) })
    @token.LBrace => parse_block_expr(ctx)
    @token.LeftParen =>
      if left_paren_starts_arrow_lambda(ctx) {
        parse_arrow_lambda(ctx, allow_newline_application)
      } else {
        ctx.node(@syntax.ParenExpr, () => {
          ctx.bump(@syntax.LeftParenToken)
          parse_expression_with_mode(ctx, allow_newline_application)
          if !lambda_expect(ctx, @token.RightParen, @syntax.RightParenToken) {
            let _ = skip_until_paren_close_or_sync(ctx)
            if ctx.peek() == @token.RightParen {
              ctx.bump(@syntax.RightParenToken)
            }
          }
        })
      }
    _ => {
      ctx.error_at_current("Unexpected token")
      if @token.is_sync_point(ctx.peek()) {
        ctx.node(@syntax.ErrorNode, fn() {
          ctx.insert_empty(@syntax.ErrorToken)
        })
      } else {
        ctx.node(@syntax.ErrorNode, fn() {
          ignore(ctx.skip_until(@token.is_sync_point))
        })
      }
    }
  }
}

// ─── Lambda grammar ((FnDef | LetDef)* Expression?) ───────────────────────────

///|
fn parse_param_list(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
  allow_empty~ : Bool,
) -> Int32 {
  let mut count = 0
  ignore(
    ctx.node(@syntax.ParamList, fn() {
      ctx.bump(@syntax.LeftParenToken) // (
      match ctx.peek() {
        @token.RightParen =>
          if !allow_empty {
            ctx.error_at_current("Empty parameter list")
            ctx.insert_empty(@syntax.ErrorToken)
          }
        @token.Identifier => {
          ctx.bump(@syntax.IdentToken)
          count += 1
          if ctx.peek() == @token.Colon {
            parse_type_annotation(ctx)
          }
          while ctx.peek() == @token.Comma {
            ctx.bump(@syntax.CommaToken) // ,
            match ctx.peek() {
              @token.Identifier => {
                ctx.bump(@syntax.IdentToken)
                count += 1
              }
              @token.RightParen => {
                ctx.error_at_current("Trailing comma in parameter list")
                break
              }
              _ => {
                ctx.error_at_current("Expected parameter name")
                ctx.insert_empty(@syntax.ErrorToken)
              }
            }
            if ctx.peek() == @token.Colon {
              parse_type_annotation(ctx)
            }
          }
        }
        _ => {
          ctx.error_at_current("Expected parameter name")
          ctx.insert_empty(@syntax.ErrorToken)
        }
      }
      let _ = lambda_expect(ctx, @token.RightParen, @syntax.RightParenToken)
    }),
  )
  count
}

///|
fn parse_let_item(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  ignore(
    ctx.node(@syntax.LetDef, fn() {
      ctx.bump(@syntax.LetKeyword)
      match ctx.peek() {
        @token.Identifier => ctx.bump(@syntax.IdentToken)
        _ => {
          ctx.error_at_current("Expected variable name after 'let'")
          ctx.insert_empty(@syntax.ErrorToken)
        }
      }
      if ctx.peek() == @token.LeftParen {
        ctx.error_at_current(
          "'let' declarations do not take parameter lists; use 'fn'",
        )
      }
      let _ = lambda_expect(ctx, @token.Eq, @syntax.EqToken)
      parse_expression_with_mode(ctx, false)
    }),
  )
}

///|
fn parse_fn_item(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  ignore(
    ctx.node(@syntax.LetDef, fn() {
      ctx.bump(@syntax.FnKeyword)
      match ctx.peek() {
        @token.Identifier => ctx.bump(@syntax.IdentToken)
        _ => {
          ctx.error_at_current("Expected function name after 'fn'")
          ctx.insert_empty(@syntax.ErrorToken)
        }
      }
      if ctx.peek() == @token.LeftParen {
        let _ = parse_param_list(ctx, allow_empty=true)
      } else {
        ctx.error_at_current("Expected parameter list after function name")
        ctx.insert_empty(@syntax.ErrorToken)
      }
      match ctx.peek() {
        @token.LBrace => ignore(parse_block_expr(ctx))
        _ => {
          ctx.error_at_current("Expected function body")
          ctx.insert_empty(@syntax.ErrorToken)
        }
      }
    }),
  )
}

///|
/// Entry point for lambda grammar: (FnDef | LetDef)* Expression?
fn parse_lambda_root(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  let _ = consume_newline_tokens(ctx)
  while token_starts_definition(ctx.peek()) {
    parse_definition_item(ctx)
    let delimiter_count = consume_newline_tokens(ctx)
    if delimiter_count == 0 && !ctx.at_eof() {
      if token_starts_definition(ctx.peek()) {
        ctx.error_at_current("Expected newline between top-level definitions")
      } else {
        ctx.error_at_current("Expected newline after top-level definition")
      }
    }
  }
  let _ = consume_newline_tokens(ctx)
  if !ctx.at_eof() {
    parse_expression(ctx)
  }
  let _ = consume_newline_tokens(ctx)
  if !ctx.at_eof() {
    ctx.error_at_current("Unexpected tokens after expression")
    ignore(
      ctx.node(@syntax.ErrorNode, fn() {
        while !ctx.at_eof() {
          ctx.bump_as_error()
        }
      }),
    )
  }
}

///|
fn parse_type(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  match ctx.peek() {
    @token.LeftParen =>
      if token_after_matching_right_paren(ctx) == Some(@token.Arrow) {
        ignore(
          ctx.node(@syntax.TypeArrow, fn() {
            ctx.bump(@syntax.LeftParenToken)
            parse_type(ctx)
            let _ = lambda_expect(
              ctx,
              @token.RightParen,
              @syntax.RightParenToken,
            )
            ctx.bump(@syntax.ArrowToken)
            parse_type(ctx)
          }),
        )
      } else {
        ctx.bump(@syntax.LeftParenToken)
        parse_type(ctx)
        let _ = lambda_expect(ctx, @token.RightParen, @syntax.RightParenToken)
      }
    _ => {
      let lhs = parse_atom_type(ctx)
      if ctx.peek() == @token.Arrow {
        ignore(
          ctx.wrap(lhs, @syntax.TypeArrow, fn() {
            ctx.bump(@syntax.ArrowToken)
            parse_type(ctx)
          }),
        )
      }
    }
  }
}

///|
fn parse_atom_type(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> @loom.CompletedMarker {
  match ctx.peek() {
    @token.Identifier => {
      let text = ctx.current_text().to_owned()
      match text {
        "Int" =>
          ctx.node(@syntax.TypeInt, fn() { ctx.bump(@syntax.IdentToken) })
        "Unit" =>
          ctx.node(@syntax.TypeUnit, fn() { ctx.bump(@syntax.IdentToken) })
        _ => {
          ctx.error_at_current("expected type, got identifier '" + text + "'")
          ctx.node(@syntax.ErrorNode, fn() {
            ctx.insert_empty(@syntax.ErrorToken)
          })
        }
      }
    }
    _ => {
      ctx.error_at_current("expected type")
      ctx.node(@syntax.ErrorNode, fn() { ctx.insert_empty(@syntax.ErrorToken) })
    }
  }
}

///|
fn parse_type_annotation(
  ctx : @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind],
) -> Unit {
  ignore(
    ctx.node(@syntax.TypeAnnot, fn() {
      ctx.bump(@syntax.ColonToken)
      parse_type(ctx)
    }),
  )
}

///|
/// Parse a source string (LetDef* Expression?). Returns CST and diagnostics.
pub fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snap = @loom.Parser(source_id, source, lambda_language).snapshot()
  (snap.syntax.cst_node(), snap.diagnostics)
}
