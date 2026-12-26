///|
type Ctx = @loom.SyntaxContext[@token.Token, @syntax.SyntaxKind, Unit, Unit]

///|
fn is_ws_cu(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_digit_cu(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ident_start_cu(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || c == '-'
}

///|
fn is_ident_cu(c : UInt16) -> Bool {
  is_ident_start_cu(c) || is_digit_cu(c)
}

///|
/// Stateless CSS lexer producing `@token.Token` steps.
fn css_step_lexer(input : StringView) -> @loom.LexStep[@token.Token] {
  let len = input.length()
  if len == 0 {
    return @loom.LexStep::Done
  }
  let c = input[0]
  if is_ws_cu(c) {
    let mut i : Int32 = 1
    while i < len && is_ws_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(@token.Whitespace, len=i)
  }
  if is_digit_cu(c) {
    let mut i : Int32 = 1
    while i < len && is_digit_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(@token.Number, len=i)
  }
  if is_ident_start_cu(c) {
    let mut i : Int32 = 1
    while i < len && is_ident_cu(input[i]) {
      i = i + 1
    }
    return @loom.LexStep::Token(@token.Ident, len=i)
  }
  if c == ':' {
    return @loom.LexStep::Token(@token.Colon, len=1)
  }
  if c == ';' {
    return @loom.LexStep::Token(@token.Semicolon, len=1)
  }
  if c == '{' {
    return @loom.LexStep::Token(@token.LBrace, len=1)
  }
  if c == '}' {
    return @loom.LexStep::Token(@token.RBrace, len=1)
  }
  let width : Int32 = if c >= 0xD800 && c <= 0xDBFF && len >= 2 { 2 } else { 1 }
  @loom.LexStep::Invalid(
    offset=0,
    len=width,
    message="Unexpected character: " + input[:width].to_owned(),
  )
}

///|
fn expect_token(
  ctx : Ctx,
  expected : @token.Token,
  kind : @syntax.SyntaxKind,
) -> Unit {
  if !ctx.eat(expected, as_=kind) {
    ctx.error_expected(expected.to_string())
    ctx.insert_empty(@syntax.ErrorToken)
  }
}

///|
/// Decl = Ident Colon (Ident | Number)* Semicolon
fn parse_decl(ctx : Ctx) -> Unit {
  ignore(
    ctx.node(@syntax.Decl, () => {
      expect_token(ctx, @token.Ident, @syntax.IdentToken)
      expect_token(ctx, @token.Colon, @syntax.ColonToken)
      while true {
        match ctx.peek() {
          @token.Ident => ctx.bump(@syntax.IdentToken)
          @token.Number => ctx.bump(@syntax.NumberToken)
          _ => break
        }
      }
      expect_token(ctx, @token.Semicolon, @syntax.SemicolonToken)
    }),
  )
}

///|
/// Decls = Decl* (recover until RBrace)
fn parse_decls(ctx : Ctx) -> Unit {
  ignore(
    ctx.node(@syntax.Decls, () => {
      while ctx.peek() == @token.Ident {
        parse_decl(ctx)
      }
      if ctx.peek() != @token.RBrace && !ctx.at_eof() {
        ctx.error_expected("'}'")
        ignore(ctx.skip_until(t => t == @token.RBrace || t == @token.EOF))
      }
    }),
  )
}

///|
/// Rule = Ident LBrace Decls RBrace
fn parse_rule(ctx : Ctx) -> Unit {
  ignore(
    ctx.node(@syntax.Rule, () => {
      ctx.bump(@syntax.IdentToken)
      expect_token(ctx, @token.LBrace, @syntax.LBraceToken)
      parse_decls(ctx)
      expect_token(ctx, @token.RBrace, @syntax.RBraceToken)
    }),
  )
}

///|
/// Stylesheet = Rule*
fn parse_stylesheet(ctx : Ctx) -> Unit {
  while !ctx.at_eof() {
    if ctx.peek() == @token.Ident {
      parse_rule(ctx)
    } else {
      ctx.error_expected("selector")
      ctx.bump_as_error()
    }
  }
}

///|
fn css_token_kind(tok : @token.Token) -> @syntax.SyntaxKind {
  match tok {
    Ident => IdentToken
    Colon => ColonToken
    Semicolon => SemicolonToken
    LBrace => LBraceToken
    RBrace => RBraceToken
    Number => NumberToken
    Whitespace => WhitespaceToken
    Error(_) => ErrorToken
    EOF => EofToken
  }
}

///|
/// CSS language definition wiring the stateless lexer and recursive-descent parser.
pub let css_language : @loom.Language[@token.Token, @syntax.SyntaxKind] = @loom.Language(
  lexer=@loom.Lexer::Stateless(css_step_lexer),
  token_kind=css_token_kind,
  parse=parse_stylesheet,
  max_errors=50,
)
