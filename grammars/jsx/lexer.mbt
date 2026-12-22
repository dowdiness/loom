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
fn starts_with_prefix(src : StringView, prefix : String) -> Bool {
  let plen = prefix.length()
  if plen > src.length() {
    return false
  }
  for i = 0; i < plen; i = i + 1 {
    if src[i] != prefix[i] {
      return false
    }
  }
  true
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
fn lex_children(src : StringView) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let len = src.length()
  if len == 0 {
    return (Done, Children)
  }
  let ch = src[0]
  if ch == '<' {
    if starts_with_prefix(src, "</>") {
      (Token(@token.FragmentClose, len=3), Children)
    } else if starts_with_prefix(src, "<>") {
      (Token(@token.FragmentOpen, len=2), Children)
    } else {
      (Token(@token.OpenTagStart, len=1), TagBody(expects_tag_name=true))
    }
  } else if ch == '{' {
    (Token(@token.BraceOpen, len=1), JsExprRaw(depth=1, origin=FromChildren))
  } else {
    let mut i = 1
    while i < len && src[i] != '<' && src[i] != '{' {
      i += 1
    }
    (Token(@token.Text, len=i), Children)
  }
}

///|
fn lex_attr_string(
  src : StringView,
  quote : UInt16,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let len = src.length()
  let mut i = 1
  while i < len {
    let c = src[i]
    if c == quote {
      return (
        Token(@token.AttrStringLit, len=i + 1),
        TagBody(expects_tag_name=false),
      )
    } else if c == '\\' {
      i += 1
      if i < len {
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
  src : StringView,
  expects_tag_name : Bool,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let len = src.length()
  if len == 0 {
    return (Done, TagBody(expects_tag_name~))
  }
  let ch = src[0]
  if is_jsx_whitespace_cu(ch) {
    let mut i = 1
    while i < len && is_jsx_whitespace_cu(src[i]) {
      i += 1
    }
    (Token(@token.Whitespace, len=i), TagBody(expects_tag_name~))
  } else if ch == '/' && starts_with_prefix(src, "/>") {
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
    lex_attr_string(src, ch)
  } else if is_jsx_name_start_cu(ch) {
    let mut i = 1
    while i < len && is_jsx_name_cu(src[i]) {
      i += 1
    }
    let kind = if expects_tag_name { @token.TagName } else { @token.AttrName }
    (Token(kind, len=i), TagBody(expects_tag_name=false))
  } else {
    (
      Invalid(offset=0, len=1, message="unexpected character in tag"),
      TagBody(expects_tag_name~),
    )
  }
}

///|
fn lex_expr_string_literal(
  src : StringView,
  quote : UInt16,
  depth : Int32,
  origin : ExprOrigin,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let len = src.length()
  let mut i = 1
  while i < len {
    let c = src[i]
    if c == quote {
      return (Token(@token.ExprRawText, len=i + 1), JsExprRaw(depth~, origin~))
    } else if c == '\\' {
      i += 1
      if i < len {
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
  src : StringView,
  depth : Int32,
  origin : ExprOrigin,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  let len = src.length()
  if len == 0 {
    return (Done, JsExprRaw(depth~, origin~))
  }
  let ch = src[0]
  if is_jsx_quote_cu(ch) {
    return lex_expr_string_literal(src, ch, depth, origin)
  }
  if ch == '}' && depth == 1 {
    let return_mode = match origin {
      FromChildren => Children
      FromAttrValue => TagBody(expects_tag_name=false)
    }
    return (Token(@token.BraceClose, len=1), return_mode)
  }
  let mut local_depth = depth
  let mut i = 0
  while i < len {
    let c = src[i]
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
  src : StringView,
  mode : JsxLexMode,
) -> (@loom.LexStep[@token.Token], JsxLexMode) {
  if src.length() == 0 {
    return (Done, mode)
  }
  match mode {
    Children => lex_children(src)
    TagBody(expects_tag_name~) => lex_tag_body(src, expects_tag_name)
    JsExprRaw(depth~, origin~) => lex_expr_raw(src, depth, origin)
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
