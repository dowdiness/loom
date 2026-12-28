// Mode-aware stateful lexer for simplified JSX with embedded `{...}` expressions.

///|
fn is_jsx_whitespace_cu(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn is_jsx_name_start_cu(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn is_jsx_name_cu(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') ||
  (c >= 'A' && c <= 'Z') ||
  (c >= '0' && c <= '9') ||
  c == '-' ||
  c == '_' ||
  c == ':'
}

///|
fn is_jsx_quote_cu(c : UInt16) -> Bool {
  c == '"' || c == '\'' || c == '`'
}

///|
#derive(Eq)
priv enum ExprOrigin {
  FromChildren
  FromAttrValue
}

///|
#derive(Eq)
priv enum JsxLexMode {
  Children
  TagBody(expects_tag_name~ : Bool)
  JsExprRaw(depth~ : Int32, origin~ : ExprOrigin)
}

///|
fn lex_children(
  cur : @loom.LexCursor,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let raw = cur.at(0)
  if raw < 0 {
    return (Done, Children)
  }
  let ch = raw.to_uint16()
  if ch == '<' {
    if cur.starts_with("</>") {
      (Token(@token.FragmentClose, len=3), Children)
    } else if cur.starts_with("<>") {
      (Token(@token.FragmentOpen, len=2), Children)
    } else {
      (Token(@token.OpenTagStart, len=1), TagBody(expects_tag_name=true))
    }
  } else if ch == '{' {
    (Token(@token.BraceOpen, len=1), JsExprRaw(depth=1, origin=FromChildren))
  } else {
    let i = cur.skip_while(1, c => c != '<' && c != '{')
    (Token(@token.Text, len=i), Children)
  }
}

///|
fn lex_attr_string(
  cur : @loom.LexCursor,
  quote : UInt16,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let mut i : Int32 = 1
  while true {
    let raw = cur.at(i)
    if raw < 0 {
      break
    }
    let c = raw.to_uint16()
    if c == quote {
      return (
        Token(@token.AttrStringLit, len=i + 1),
        TagBody(expects_tag_name=false),
      )
    } else if c == '\\' {
      i += 1
      if cur.at(i) >= 0 {
        i += 1
      }
    } else {
      i += 1
    }
  }
  (
    Token(@token.AttrStringLitUnterminated, len=i),
    TagBody(expects_tag_name=false),
  )
}

///|
fn lex_tag_body(
  cur : @loom.LexCursor,
  expects_tag_name : Bool,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let raw = cur.at(0)
  if raw < 0 {
    return (Done, TagBody(expects_tag_name~))
  }
  let ch = raw.to_uint16()
  if is_jsx_whitespace_cu(ch) {
    (
      Token(@token.Whitespace, len=cur.skip_while(1, is_jsx_whitespace_cu)),
      TagBody(expects_tag_name~),
    )
  } else if ch == '/' && cur.starts_with("/>") {
    (Token(@token.SelfCloseEnd, len=2), Children)
  } else if ch == '/' {
    (Token(@token.Slash, len=1), TagBody(expects_tag_name~))
  } else if ch == '>' {
    (Token(@token.TagEnd, len=1), Children)
  } else if ch == '=' {
    (Token(@token.Eq, len=1), TagBody(expects_tag_name=false))
  } else if ch == '{' {
    (Token(@token.BraceOpen, len=1), JsExprRaw(depth=1, origin=FromAttrValue))
  } else if is_jsx_quote_cu(ch) {
    lex_attr_string(cur, ch)
  } else if is_jsx_name_start_cu(ch) {
    let i = cur.skip_while(1, is_jsx_name_cu)
    let kind = if expects_tag_name { @token.TagName } else { @token.AttrName }
    (Token(kind, len=i), TagBody(expects_tag_name=false))
  } else {
    // Cover the whole character: a diagnostic range that ends inside a
    // surrogate pair cannot be rendered.
    (
      Invalid(
        offset=0,
        len=cur.next_cu_len(0),
        message="unexpected character in tag",
      ),
      TagBody(expects_tag_name~),
    )
  }
}

///|
fn lex_expr_string_literal(
  cur : @loom.LexCursor,
  quote : UInt16,
  depth : Int32,
  origin : ExprOrigin,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let mut i : Int32 = 1
  while true {
    let raw = cur.at(i)
    if raw < 0 {
      break
    }
    let c = raw.to_uint16()
    if c == quote {
      return (Token(@token.ExprRawText, len=i + 1), JsExprRaw(depth~, origin~))
    } else if c == '\\' {
      i += 1
      if cur.at(i) >= 0 {
        i += 1
      }
    } else {
      i += 1
    }
  }
  (Token(@token.ExprStringUnterminated, len=i), JsExprRaw(depth~, origin~))
}

///|
fn lex_expr_raw(
  cur : @loom.LexCursor,
  depth : Int32,
  origin : ExprOrigin,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let raw = cur.at(0)
  if raw < 0 {
    return (Done, JsExprRaw(depth~, origin~))
  }
  let ch = raw.to_uint16()
  if is_jsx_quote_cu(ch) {
    return lex_expr_string_literal(cur, ch, depth, origin)
  }
  if ch == '}' && depth == 1 {
    let return_mode = match origin {
      FromChildren => Children
      FromAttrValue => TagBody(expects_tag_name=false)
    }
    return (Token(@token.BraceClose, len=1), return_mode)
  }
  let mut local_depth = depth
  let mut i : Int32 = 0
  while true {
    let r = cur.at(i)
    if r < 0 {
      break
    }
    let c = r.to_uint16()
    if c == '{' {
      local_depth += 1
      i += 1
    } else if c == '}' {
      if local_depth == 1 {
        break
      }
      local_depth -= 1
      i += 1
    } else if is_jsx_quote_cu(c) {
      break
    } else {
      i += 1
    }
  }
  (Token(@token.ExprRawText, len=i), JsExprRaw(depth=local_depth, origin~))
}

///|
fn jsx_lex_step(
  cur : @loom.LexCursor,
  mode : JsxLexMode,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  if cur.is_eof(0) {
    return (Done, mode)
  }
  match mode {
    Children => lex_children(cur)
    TagBody(expects_tag_name~) => lex_tag_body(cur, expects_tag_name)
    JsExprRaw(depth~, origin~) => lex_expr_raw(cur, depth, origin)
  }
}

///|
let jsx_stateful_lexer : @loom.StatefulLexer[@token.Token] = @loom.StatefulLexer(
  initial_mode=Children,
  step=jsx_lex_step,
  can_resume=mode => mode == Children,
)

///|
pub fn lex(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @loom.LexResult[@token.Token] {
  @loom.Lexer::Stateful(jsx_stateful_lexer).lex(input, source_id~)
}
