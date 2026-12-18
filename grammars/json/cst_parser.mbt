// Recursive descent parser for JSON with error recovery on MoonBit 1.0 loom API.

///|
const MAX_NESTING_DEPTH : Int32 = 512

///|
fn json_expect(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  expected : Token,
  kind : SyntaxKind,
) -> Bool {
  if ctx.eat(expected, as_=kind) {
    true
  } else {
    ctx.error_expected(expected.to_string())
    ctx.insert_empty(ErrorToken)
    false
  }
}

///|
fn parse_value(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  depth~ : Int32,
) -> Unit {
  if depth > MAX_NESTING_DEPTH {
    ctx.error_at_current("Maximum JSON nesting depth exceeded")
    if is_sync_point(ctx.peek()) || ctx.at_eof() {
      ignore(ctx.node(ErrorNode, () => ctx.insert_empty(ErrorToken)))
    } else {
      ignore(ctx.skip_until(t => is_sync_point(t) || t == EOF))
    }
    return
  }
  match ctx.peek() {
    LBrace => parse_object_at_depth(ctx, depth~)
    LBracket => parse_array_at_depth(ctx, depth~)
    StringLit => ignore(ctx.node(StringValue, () => ctx.bump(StringToken)))
    NumberLit => ignore(ctx.node(NumberValue, () => ctx.bump(NumberToken)))
    True => ignore(ctx.node(BoolValue, () => ctx.bump(TrueKeyword)))
    False => ignore(ctx.node(BoolValue, () => ctx.bump(FalseKeyword)))
    Null => ignore(ctx.node(NullValue, () => ctx.bump(NullKeyword)))
    _ => {
      ctx.error_expected("JSON value")
      if is_sync_point(ctx.peek()) || ctx.at_eof() {
        ignore(ctx.node(ErrorNode, () => ctx.insert_empty(ErrorToken)))
      } else {
        ignore(
          ctx.node(ErrorNode, () => {
            ignore(ctx.skip_until(t => is_sync_point(t) || t == EOF))
          }),
        )
      }
    }
  }
}

///|
fn parse_object_at_depth(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  depth~ : Int32,
) -> Unit {
  ignore(
    ctx.node(ObjectNode, () => {
      ctx.bump(LBraceToken)
      if !ctx.at(RBrace) && !ctx.at_eof() {
        parse_member(ctx, value_depth=depth + 1)
        while !ctx.at(RBrace) && !ctx.at_eof() {
          if ctx.eat(Comma, as_=CommaToken) {
            if ctx.at(RBrace) || ctx.at_eof() {
              ctx.error_at_current("Trailing comma in object")
              ctx.insert_empty(ErrorToken)
              break
            }
            parse_member(ctx, value_depth=depth + 1)
          } else if ctx.at(StringLit) {
            ctx.error_expected(",")
            ctx.insert_empty(ErrorToken)
            parse_member(ctx, value_depth=depth + 1)
          } else {
            ctx.error_expected(",")
            ctx.bump_as_error()
          }
        }
      }
      ignore(json_expect(ctx, RBrace, RBraceToken))
    }),
  )
}

///|
fn parse_array_at_depth(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  depth~ : Int32,
) -> Unit {
  ignore(
    ctx.node(ArrayNode, () => {
      ctx.bump(LBracketToken)
      if !ctx.at(RBracket) && !ctx.at_eof() {
        parse_value(ctx, depth=depth + 1)
        while !ctx.at(RBracket) && !ctx.at_eof() {
          if ctx.eat(Comma, as_=CommaToken) {
            if ctx.at(RBracket) || ctx.at_eof() {
              ctx.error_at_current("Trailing comma in array")
              ctx.insert_empty(ErrorToken)
              break
            }
            parse_value(ctx, depth=depth + 1)
          } else if is_value_start(ctx.peek()) {
            ctx.error_expected(",")
            ctx.insert_empty(ErrorToken)
            parse_value(ctx, depth=depth + 1)
          } else {
            ctx.error_expected(",")
            ctx.bump_as_error()
          }
        }
      }
      ignore(json_expect(ctx, RBracket, RBracketToken))
    }),
  )
}

///|
fn parse_member(
  ctx : @loom.SyntaxContext[Token, SyntaxKind],
  value_depth~ : Int32,
) -> Unit {
  ignore(
    ctx.node(MemberNode, () => {
      if !ctx.eat(StringLit, as_=StringToken) {
        ctx.error_expected("string key")
        ctx.insert_empty(ErrorToken)
      }
      ignore(json_expect(ctx, Colon, ColonToken))
      parse_value(ctx, depth=value_depth)
    }),
  )
}

///|
/// Root entry point for JSON grammar.
fn parse_json_root(ctx : @loom.SyntaxContext[Token, SyntaxKind]) -> Unit {
  if ctx.at_eof() {
    ctx.error_at_current("Empty JSON input")
    ctx.insert_empty(ErrorToken)
    return
  }
  parse_value(ctx, depth=0)
  if !ctx.at_eof() {
    ctx.error_at_current("Unexpected tokens after JSON value")
    ignore(ctx.skip_until(t => t == EOF))
  }
}

///|
/// Parse a source string into a CST with error recovery.
pub fn parse_cst(
  source_id : @diagnostic.SourceId,
  source : String,
) -> (@seam.CstNode, @loom.DiagnosticSet) {
  let snap = json_language.parse_once(source, source_id~)
  (snap.syntax.cst_node(), snap.diagnostics)
}
