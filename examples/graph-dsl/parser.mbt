///|
fn is_statement_start(token : Token) -> Bool {
  token == Identifier
}

///|
fn is_value_start(token : Token) -> Bool {
  match token {
    Number | StringLit | Identifier => true
    _ => false
  }
}

///|
fn is_argument_end(token : Token) -> Bool {
  match token {
    Comma | RParen | Newline | EOF => true
    _ => false
  }
}

///|
fn graph_expect(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  expected : Token,
  kind : SyntaxKind,
  label : String,
) -> Bool {
  if ctx.eat(expected, as_=kind) {
    true
  } else {
    ctx.error_expected(label)
    ctx.insert_empty(ErrorToken)
    false
  }
}

///|
fn parse_value(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  ignore(
    ctx.node(ValueNode, fn() {
      match ctx.peek() {
        Number => {
          ctx.bump(NumberToken)
          if ctx.peek() == Identifier {
            // Unit suffix, for example `440Hz` or `2ms`. The projection assigns
            // the semantic Unit role; syntactically it is still an identifier.
            ctx.bump(IdentifierToken)
          }
        }
        StringLit => ctx.bump(StringToken)
        Identifier => ctx.bump(IdentifierToken)
        _ => {
          ctx.error_at_current("Expected argument value")
          if is_argument_end(ctx.peek()) {
            ctx.insert_empty(ErrorToken)
          } else {
            ctx.bump_as_error()
          }
        }
      }
    }),
  )
}

///|
fn parse_argument(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  ignore(
    ctx.node(ArgumentNode, fn() {
      if ctx.peek() == Identifier {
        ctx.bump(IdentifierToken)
      } else {
        ctx.error_at_current("Expected argument name")
        ctx.insert_empty(ErrorToken)
      }
      let _ = graph_expect(ctx, Colon, ColonToken, "':'")
      parse_value(ctx)
    }),
  )
}

///|
fn parse_arguments(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  let mut need_argument = true
  while ctx.peek() != RParen && ctx.peek() != Newline && ctx.peek() != EOF {
    if need_argument {
      if is_value_start(ctx.peek()) {
        parse_argument(ctx)
        need_argument = false
      } else {
        ctx.error_at_current("Expected argument")
        ctx.bump_as_error()
        need_argument = false
      }
    } else if ctx.peek() == Comma {
      ctx.bump(CommaToken)
      need_argument = true
    } else if ctx.peek() == Identifier {
      ctx.error_at_current("Expected ',' between arguments")
      parse_argument(ctx)
      need_argument = false
    } else {
      ctx.error_at_current("Expected ',' or ')' after argument")
      ctx.bump_as_error()
    }
  }
}

///|
fn parse_call(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  ignore(
    ctx.node(CallNode, fn() {
      if ctx.peek() == Identifier {
        ctx.bump(IdentifierToken)
      } else {
        ctx.error_at_current("Expected constructor name")
        ctx.insert_empty(ErrorToken)
      }
      if graph_expect(ctx, LParen, LParenToken, "'('") {
        parse_arguments(ctx)
        let _ = graph_expect(ctx, RParen, RParenToken, "')'")
      }
    }),
  )
}

///|
fn parse_output(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  ignore(
    ctx.node(OutputNode, fn() {
      ctx.bump(ArrowToken)
      if ctx.peek() == Identifier {
        ctx.bump(IdentifierToken)
      } else {
        ctx.error_at_current("Expected output name")
        ctx.insert_empty(ErrorToken)
      }
    }),
  )
}

///|
fn skip_statement_tail(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  while ctx.peek() != Newline && ctx.peek() != EOF {
    ctx.error_at_current("Unexpected token after graph binding")
    ctx.bump_as_error()
  }
}

///|
fn parse_binding(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  ignore(
    ctx.node(BindingNode, fn() {
      if ctx.peek() == Identifier {
        ctx.bump(IdentifierToken)
      } else {
        ctx.error_at_current("Expected node binding name")
        ctx.insert_empty(ErrorToken)
      }
      let _ = graph_expect(ctx, Equal, EqualToken, "'='")
      parse_call(ctx)
      if ctx.peek() == Arrow {
        parse_output(ctx)
      }
    }),
  )
  skip_statement_tail(ctx)
}

///|
fn parse_graph_root(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  while !ctx.at_eof() {
    match ctx.peek() {
      Newline => ctx.bump(NewlineToken)
      token if is_statement_start(token) => parse_binding(ctx)
      _ => {
        ctx.error_at_current("Expected graph node binding")
        ctx.bump_as_error()
      }
    }
  }
}
