///|
type Ctx = @loom.SyntaxContext[MoonToken, MoonbitSyntaxKind]

///|
const MAX_ITEM_PREFIX_LOOKAHEAD : Int32 = 8

///|
/// Parse a coarse token-stream CST.
///
/// This is intentionally not the real MoonBit grammar yet. It establishes the
/// Loom integration points: official lexer tokens in, reusable CST nodes out.
fn parse_moonbit_root(ctx : Ctx) -> Unit {
  consume_layout_tokens(ctx)
  while !ctx.at_eof() {
    parse_source_item(ctx)
    consume_layout_tokens(ctx)
  }
}

///|
fn consume_layout_tokens(ctx : Ctx) -> Unit {
  while !ctx.at_eof() && ctx.peek().is_layout_token() {
    let token = ctx.peek()
    ctx.bump(token.syntax_kind())
  }
}

///|
fn parse_source_item(ctx : Ctx) -> Unit {
  let kind = source_item_node_kind(ctx)
  let _ = ctx.node(kind, fn() {
    parse_source_item_header(ctx, kind)
    let (consumed, group_depth) = consume_source_item_tokens(ctx)
    report_unclosed_group(ctx, group_depth)
    if consumed == 0 && !ctx.at_eof() {
      ctx.error_at_current("moonbit skeleton parser made no progress")
      ctx.bump_as_error()
    }
  })
}

///|
fn parse_source_item_header(ctx : Ctx, item_kind : MoonbitSyntaxKind) -> Unit {
  guard item_kind.item_header_kind() is Some(header_kind) &&
    item_header_rule(item_kind) is Some(rule) else {
    return
  }
  let _ = ctx.node(header_kind, fn() {
    let (_, group_depth) = parse_source_item_header_tokens(ctx, rule)
    report_unclosed_group(ctx, group_depth)
  })
}

///|
/// Report a group left open at the end of the source. The node that read the
/// tokens calls this itself: a reused node cannot hand its depth to the parent.
fn report_unclosed_group(ctx : Ctx, group_depth : Int32) -> Unit {
  if group_depth > 0 {
    ctx.error_at_current(
      "moonbit skeleton parser reached item boundary with an unclosed delimiter",
    )
    ctx.insert_empty(IncompleteToken)
  }
}

///|
/// What tells one item kind's header from another's: the keyword that opens it
/// and the token its body starts with. `starts_body` also learns whether the
/// header has named its type yet, since a legacy `type T U` body is just the
/// next name.
priv struct ItemHeaderRule {
  is_keyword : (MoonToken) -> Bool
  starts_body : (MoonToken, Bool) -> Bool
}

///|
fn item_header_rule(item_kind : MoonbitSyntaxKind) -> ItemHeaderRule? {
  match item_kind {
    LetItemNode =>
      Some({
        is_keyword: token => token.is_let_item_keyword(),
        starts_body: (token, _) => token.starts_let_item_body(),
      })
    FunctionItemNode =>
      Some({
        is_keyword: token => token.is_function_item_keyword(),
        starts_body: (token, _) => token.starts_function_item_body(),
      })
    StructItemNode =>
      Some({
        is_keyword: token => token.is_struct_item_keyword(),
        starts_body: (token, _) => token.starts_struct_item_body(),
      })
    EnumItemNode =>
      Some({
        is_keyword: token => token.is_enum_item_keyword(),
        starts_body: (token, _) => token.starts_enum_item_body(),
      })
    TypeItemNode =>
      Some({
        is_keyword: token => token.is_type_item_keyword(),
        starts_body: (token, type_name_seen) => {
          token.starts_type_item_body() ||
          token.starts_legacy_type_body_after_name(type_name_seen)
        },
      })
    _ => None
  }
}

///|
fn parse_source_item_header_tokens(
  ctx : Ctx,
  rule : ItemHeaderRule,
) -> (Int32, Int32) {
  let (prefix_consumed, prefix_depth) = parse_source_item_prefixes(ctx)
  guard prefix_depth <= 0 else { return (prefix_consumed, prefix_depth) }
  let keyword_consumed = consume_item_header_keyword(ctx, rule.is_keyword)
  let (tail_consumed, tail_depth) = consume_header_tokens_until(
    ctx,
    rule.starts_body,
  )
  (prefix_consumed + keyword_consumed + tail_consumed, tail_depth)
}

///|
fn consume_item_header_keyword(
  ctx : Ctx,
  is_item_keyword : (MoonToken) -> Bool,
) -> Int32 {
  if !ctx.at_eof() && is_item_keyword(ctx.peek()) {
    let token = ctx.peek()
    ctx.bump(token.syntax_kind())
    1
  } else {
    0
  }
}

///|
fn parse_source_item_prefixes(ctx : Ctx) -> (Int32, Int32) {
  for consumed = 0; !ctx.at_eof(); {
    let token = ctx.peek()
    if token.is_layout_token() {
      ctx.bump(token.syntax_kind())
      continue consumed + 1
    }
    if token.is_source_item_prefix() {
      ctx.bump(token.syntax_kind())
      let (payload_consumed, payload_depth) = parse_source_item_prefix_payload(
        ctx, token,
      )
      if payload_depth > 0 {
        break (consumed + 1 + payload_consumed, payload_depth)
      }
      continue consumed + 1 + payload_consumed
    }
    break (consumed, 0)
  } nobreak {
    (consumed, 0)
  }
}

///|
fn parse_source_item_prefix_payload(
  ctx : Ctx,
  prefix : MoonToken,
) -> (Int32, Int32) {
  if prefix.accepts_source_item_prefix_group_payload() {
    parse_group_prefix_payload(ctx)
  } else if prefix.accepts_source_item_prefix_literal_payload() {
    parse_literal_prefix_payload(ctx)
  } else {
    (0, 0)
  }
}

///|
fn parse_group_prefix_payload(ctx : Ctx) -> (Int32, Int32) {
  let layout_consumed = consume_header_layout_tokens(ctx)
  if !ctx.at_eof() && ctx.peek().opens_balanced_group() {
    let (payload_consumed, payload_depth) = consume_balanced_header_group(ctx)
    (layout_consumed + payload_consumed, payload_depth)
  } else {
    (layout_consumed, 0)
  }
}

///|
fn parse_literal_prefix_payload(ctx : Ctx) -> (Int32, Int32) {
  let layout_consumed = consume_header_layout_tokens(ctx)
  if !ctx.at_eof() && ctx.peek().is_source_item_prefix_literal_payload() {
    let token = ctx.peek()
    ctx.bump(token.syntax_kind())
    (layout_consumed + 1, 0)
  } else {
    (layout_consumed, 0)
  }
}

///|
fn consume_header_layout_tokens(ctx : Ctx) -> Int32 {
  for consumed = 0; !ctx.at_eof() && ctx.peek().is_layout_token(); {
    let token = ctx.peek()
    ctx.bump(token.syntax_kind())
    continue consumed + 1
  } nobreak {
    consumed
  }
}

///|
fn consume_balanced_header_group(ctx : Ctx) -> (Int32, Int32) {
  for consumed = 0, group_depth = 0; !ctx.at_eof(); {
    let token = ctx.peek()
    ctx.bump(token.syntax_kind())
    let next_depth = token.next_group_depth(group_depth)
    if next_depth == 0 {
      break (consumed + 1, next_depth)
    }
    continue consumed + 1, next_depth
  } nobreak {
    (consumed, group_depth)
  }
}

///|
fn consume_header_tokens_until(
  ctx : Ctx,
  starts_item_body : (MoonToken, Bool) -> Bool,
) -> (Int32, Int32) {
  for consumed = 0, group_depth = 0, type_name_seen = false; !ctx.at_eof(); {
    let token = ctx.peek()
    if group_depth == 0 &&
      (token.is_item_delimiter() || starts_item_body(token, type_name_seen)) {
      break (consumed, group_depth)
    }
    ctx.bump(token.syntax_kind())
    continue consumed + 1,
      token.next_group_depth(group_depth),
      type_name_seen || (group_depth == 0 && token.is_type_header_name())
  } nobreak {
    (consumed, group_depth)
  }
}

///|
fn source_item_node_kind(ctx : Ctx) -> MoonbitSyntaxKind {
  for index = 0, meaningful = 0; meaningful < MAX_ITEM_PREFIX_LOOKAHEAD; {
    let token = ctx.peek_ahead(index)
    match token.source_item_node_kind() {
      Some(kind) => break kind
      None =>
        if token.is_layout_token() {
          continue index + 1, meaningful
        } else if token.is_source_item_prefix() {
          continue skip_source_item_prefix(ctx, index, token), meaningful + 1
        } else {
          break SourceItemNode
        }
    }
  } nobreak {
    SourceItemNode
  }
}

///|
fn skip_source_item_prefix(
  ctx : Ctx,
  index : Int32,
  token : MoonToken,
) -> Int32 {
  let next_index = skip_layout_from(ctx, index + 1)
  let next = ctx.peek_ahead(next_index)
  if token.accepts_source_item_prefix_group_payload() &&
    next.opens_balanced_group() {
    skip_balanced_prefix_group(ctx, next_index)
  } else if token.accepts_source_item_prefix_literal_payload() &&
    next.is_source_item_prefix_literal_payload() {
    next_index + 1
  } else {
    next_index
  }
}

///|
fn skip_layout_from(ctx : Ctx, index : Int32) -> Int32 {
  for next_index = index; ctx.peek_ahead(next_index).is_layout_token(); {
    continue next_index + 1
  } nobreak {
    next_index
  }
}

///|
fn skip_balanced_prefix_group(ctx : Ctx, group_start : Int32) -> Int32 {
  for index = group_start, depth = 0, meaningful = 0; meaningful <
     MAX_ITEM_PREFIX_LOOKAHEAD; {
    let token = ctx.peek_ahead(index)
    let next_index = index + 1
    if token.is_layout_token() {
      continue next_index, depth, meaningful
    }
    let next_depth = token.next_group_depth(depth)
    if next_depth == 0 {
      break next_index
    }
    continue next_index, next_depth, meaningful + 1
  } nobreak {
    group_start + 1
  }
}

///|
fn consume_source_item_tokens(ctx : Ctx) -> (Int32, Int32) {
  for consumed = 0, group_depth = 0; !ctx.at_eof(); {
    let token = ctx.peek()
    if group_depth == 0 {
      if token.is_item_delimiter() {
        ctx.bump(token.syntax_kind())
        break (consumed + 1, group_depth)
      }
      match token {
        Official(kind=TK_LBRACE) => {
          ignore(parse_block_expr(ctx))
          continue consumed + 1, 0
        }
        Official(kind=TK_IF) => {
          ignore(parse_if_expr(ctx))
          continue consumed + 1, 0
        }
        Official(kind=TK_WHILE) => {
          ignore(parse_while_expr(ctx))
          continue consumed + 1, 0
        }
        Official(kind=TK_MATCH) => {
          ignore(parse_match_expr(ctx))
          continue consumed + 1, 0
        }
        Official(kind=TK_FOR) => {
          ignore(parse_for_expr(ctx))
          continue consumed + 1, 0
        }
        _ =>
          // Only parse as binary expression if a binary operator follows
          if is_atom_start_token(token) {
            let next = next_non_trivial_token(ctx, 1)
            if infix_op_precedence(next) > 0 {
              ignore(parse_bin_expr(ctx, 0))
              continue consumed + 1, 0
            }
          }
      }
    }
    ctx.bump(token.syntax_kind())
    continue consumed + 1, token.next_group_depth(group_depth)
  } nobreak {
    (consumed, group_depth)
  }
}

///|
/// Check if the current token is `{`.
fn is_lbrace(token : MoonToken) -> Bool {
  token is Official(kind=TK_LBRACE)
}

///|
/// Check if the current token is `}`.
fn is_rbrace(token : MoonToken) -> Bool {
  token is Official(kind=TK_RBRACE)
}

///|
/// Parse a keyword-before-body construct: emit `keyword_token`, consume
/// the condition/scrutinee, then parse a `{ ... }` block. Used by match,
/// while, and similar constructs whose shape is keyword + condition + block.
fn parse_keyword_body_expr(
  ctx : Ctx,
  node_kind : MoonbitSyntaxKind,
  keyword_token : MoonbitSyntaxKind,
) -> Unit {
  let _ = ctx.node(node_kind, fn() {
    ctx.bump(keyword_token)
    consume_until_body(ctx)
    if !ctx.at_eof() && is_lbrace(ctx.peek()) {
      ignore(parse_block_expr(ctx))
    }
  })
}

///|
/// Parse a `match expr { arm; arm; ... }` expression.
fn parse_match_expr(ctx : Ctx) -> Unit {
  parse_keyword_body_expr(ctx, MatchExprNode, MatchToken)
}

///|
/// Parse a `while cond { body }` expression.
fn parse_while_expr(ctx : Ctx) -> Unit {
  parse_keyword_body_expr(ctx, WhileExprNode, WhileToken)
}

///|
/// Parse a `for init; cond; step { body }` expression.
fn parse_for_expr(ctx : Ctx) -> Unit {
  parse_keyword_body_expr(ctx, ForExprNode, ForToken)
}

///|
/// Parse an `if cond { then } else { else }` expression.

///|
/// Parse an `if cond { then } else { else }` expression.
fn parse_if_expr(ctx : Ctx) -> Unit {
  let _ = ctx.node(IfExprNode, fn() {
    ctx.bump(IfToken)
    consume_until_body(ctx)
    if !ctx.at_eof() && is_lbrace(ctx.peek()) {
      ignore(parse_block_expr(ctx))
    }
    if !ctx.at_eof() && ctx.peek() is Official(kind=TK_ELSE) {
      ctx.bump(ElseToken)
      if !ctx.at_eof() && is_lbrace(ctx.peek()) {
        ignore(parse_block_expr(ctx))
      }
    }
  })
}

///|
/// Consume tokens that form the condition, stopping at `{`, `}`, or item delimiter.
fn consume_until_body(ctx : Ctx) -> Unit {
  while !ctx.at_eof() {
    let token = ctx.peek()
    if is_lbrace(token) || is_rbrace(token) || token.is_item_delimiter() {
      break
    }
    if token.is_layout_token() {
      ctx.bump(token.syntax_kind())
      continue
    }
    if is_atom_start_token(token) {
      ignore(parse_bin_expr(ctx, 0))
    } else {
      ctx.bump(token.syntax_kind())
    }
  }
}

///|
/// separated by `;` or NEWLINE (ASI).
fn parse_block_expr(ctx : Ctx) -> Unit {
  let _ = ctx.node(BlockExprNode, fn() {
    ctx.bump(LbraceToken)
    while !ctx.at_eof() {
      let token = ctx.peek()
      if is_rbrace(token) {
        break
      }
      if token.is_layout_token() || token.is_item_delimiter() {
        ctx.bump(token.syntax_kind())
        continue
      }
      match token {
        Official(kind=TK_IF) => ignore(parse_if_expr(ctx))
        Official(kind=TK_WHILE) => ignore(parse_while_expr(ctx))
        Official(kind=TK_MATCH) => ignore(parse_match_expr(ctx))
        Official(kind=TK_FOR) => ignore(parse_for_expr(ctx))
        _ =>
          if is_atom_start_token(token) {
            ignore(parse_bin_expr(ctx, 0))
          } else {
            ctx.bump(token.syntax_kind())
          }
      }
    }
    if !ctx.at_eof() && is_rbrace(ctx.peek()) {
      ctx.bump(RbraceToken)
    } else {
      ctx.error_at_current(
        "moonbit skeleton parser reached EOF with an unclosed block",
      )
      ctx.insert_empty(IncompleteToken)
    }
  })
}

///|
/// Pratt parser precedence for MoonBit infix operators.
/// Follows the official MoonBit parser precedence table:
///   `&` (6), INFIX1 (7), INFIX2 (8), `+`/`-` (9), INFIX3 (10), INFIX4 (11)
fn infix_op_precedence(token : MoonToken) -> Int32 {
  match token {
    Official(kind=TK_AMPER) => 6
    Official(kind=TK_INFIX1) => 7
    Official(kind=TK_INFIX2) => 8
    Official(kind=TK_PLUS | TK_MINUS) => 9
    Official(kind=TK_INFIX3 | TK_STAR) => 10
    Official(kind=TK_INFIX4) => 11
    _ => 0
  }
}

///|
/// Check if `token` can start an atomic expression.
fn is_atom_start_token(token : MoonToken) -> Bool {
  match token {
    Official(kind~) =>
      match kind {
        TK_INT
        | TK_STRING
        | TK_CHAR
        | TK_BYTE
        | TK_BYTES
        | TK_FLOAT
        | TK_DOUBLE
        | TK_FALSE
        | TK_TRUE
        | TK_LIDENT
        | TK_UIDENT
        | TK_UNDERSCORE
        | TK_DOT_INT
        | TK_DOT_LIDENT
        | TK_DOT_UIDENT
        | TK_LPAREN => true
        _ => false
      }
    _ => false
  }
}

///|
fn next_non_trivial_token(ctx : Ctx, start : Int32) -> MoonToken {
  for i = start; ; i = i + 1 {
    let t = ctx.peek_ahead(i)
    if t == EOF || (t != Whitespace && !t.is_layout_token()) {
      break t
    }
  } nobreak {
    ctx.peek_ahead(start)
  }
}

///|
/// Parse an atomic expression: literals, identifiers, parenthesized groups.
fn parse_atom_expr(ctx : Ctx) -> Unit {
  if ctx.at_eof() {
    return
  }
  let token = ctx.peek()
  match token {
    Official(kind=TK_LPAREN) => {
      ctx.bump(LparenToken)
      // Recursively parse the content as a binary expression
      parse_bin_expr(ctx, 0)
      if !ctx.at_eof() && ctx.peek() is Official(kind=TK_RPAREN) {
        ctx.bump(RparenToken)
      }
    }
    _ =>
      // Non-special tokens and Whitespace/Error/EOF — emit normally
      ctx.bump(token.syntax_kind())
  }
}

///|
/// Parse a binary expression using a Pratt parser loop.
/// Breaks at `{`, `}`, `(`, `)`, `[`, `]`, `;`, layout tokens, and item delimiters.
fn parse_bin_expr(ctx : Ctx, min_prec : Int32) -> Unit {
  if ctx.at_eof() {
    return
  }
  let _ = ctx.node(BinExprNode, fn() {
    parse_atom_expr(ctx)
    // Pratt loop: consume operators at or above min_prec
    while !ctx.at_eof() {
      let token = ctx.peek()
      // Stop at block/item boundaries, balanced delimiters, layout
      if token.is_layout_token() ||
        token.is_item_delimiter() ||
        token.closes_balanced_group() ||
        is_lbrace(token) {
        break
      }
      let prec = infix_op_precedence(token)
      // prec == 0 means not a binary operator
      if prec == 0 || prec < min_prec {
        break
      }
      // Consume the operator
      ctx.bump(token.syntax_kind())
      // Parse right-hand side with higher min precedence (left-assoc)
      parse_bin_expr(ctx, prec + 1)
    }
  })
}
