// Step-based stateful lexer for simplified HTML.
// Tags are coarse tokens: OpenTag(name) spans `<name attrs>`, CloseTag(name) spans `</name>`.

///|
fn is_whitespace_code_unit(c : UInt16) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn ascii_lower_tag_name(name : String) -> String {
  let out = StringBuilder()
  for c in name {
    let n = c.to_int()
    out.write_char(
      (if n >= 65 && n <= 90 { n + 32 } else { n }).to_char().unwrap(),
    )
  }
  out.to_string()
}

///|
fn is_alpha_cu(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

///|
fn is_digit_cu(c : UInt16) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_tag_name_cu(c : UInt16) -> Bool {
  is_alpha_cu(c) || is_digit_cu(c) || c == '-' || c == '_' || c == ':'
}

///|
fn starts_with_at(src : StringView, pos : Int32, prefix : String) -> Bool {
  let plen = prefix.length()
  if pos + plen > src.length() {
    return false
  }
  for i = 0; i < plen; i = i + 1 {
    if src[pos + i] != prefix[i] {
      return false
    }
  }
  true
}

///|
fn skip_ws(src : StringView, pos : Int32) -> Int32 {
  let mut i = pos
  let len = src.length()
  while i < len && is_whitespace_code_unit(src[i]) {
    i += 1
  }
  i
}

///|
fn read_tag_name(src : StringView, pos : Int32) -> (String, Int32) {
  let mut i = pos
  let len = src.length()
  while i < len && is_tag_name_cu(src[i]) {
    i += 1
  }
  (src[pos:i].to_owned(), i)
}

///|
fn read_attr_value(src : StringView, pos : Int32) -> Int32 {
  let len = src.length()
  if pos >= len {
    return pos
  }
  let q = src[pos]
  if q == '"' {
    let mut i = pos + 1
    while i < len {
      let c = src[i]
      if c == '"' {
        return i + 1
      } else if c == '\\' {
        i += 1
        if i < len {
          i += 1
        }
      } else {
        i += 1
      }
    }
    i
  } else if q == '\'' {
    let mut i = pos + 1
    while i < len {
      if src[i] == '\'' {
        return i + 1
      }
      i += 1
    }
    i
  } else {
    pos
  }
}

///|
fn read_open_tag_body(src : StringView, pos : Int32) -> (String, Int32) {
  let len = src.length()
  let mut i = skip_ws(src, pos)
  let (name, next_i) = read_tag_name(src, i)
  i = next_i
  let mut done = false
  while !done && i < len {
    i = skip_ws(src, i)
    if i >= len {
      break
    }
    let ch = src[i]
    if ch == '>' {
      i += 1
      done = true
    } else if ch == '/' {
      i += 1
      if i < len && src[i] == '>' {
        i += 1
        done = true
      }
    } else if is_tag_name_cu(ch) {
      let (_, after_attr) = read_tag_name(src, i)
      i = skip_ws(src, after_attr)
      if i < len && src[i] == '=' {
        i = skip_ws(src, i + 1)
        i = read_attr_value(src, i)
      }
    } else if ch == '"' || ch == '\'' {
      i = read_attr_value(src, i)
    } else {
      done = true
    }
  }
  (name, i)
}

///|
fn read_close_tag_body(src : StringView, pos : Int32) -> (String, Int32) {
  let len = src.length()
  let mut i = skip_ws(src, pos)
  let (name, next_i) = read_tag_name(src, i)
  i = skip_ws(src, next_i)
  if i < len && src[i] == '>' {
    i += 1
  }
  (name, i)
}

///|
fn html_step_normal(src : StringView) -> @loom.LexStep[@token.Token] {
  let len = src.length()
  if len == 0 {
    return Done
  }
  let ch = src[0]
  if is_whitespace_code_unit(ch) {
    return Token(@token.Whitespace, len=skip_ws(src, 1))
  }
  if ch == '<' {
    if starts_with_at(src, 0, "</") {
      let (name, end) = read_close_tag_body(src, 2)
      return Token(@token.CloseTag(name), len=end)
    } else if starts_with_at(src, 0, "<!--") {
      let mut i = 4
      while i < len {
        if starts_with_at(src, i, "-->") {
          i += 3
          break
        }
        i += 1
      }
      return Token(@token.Comment, len=i)
    } else if starts_with_at(src, 0, "<![CDATA[") {
      let mut i = 9
      while i < len {
        if starts_with_at(src, i, "]]>") {
          i += 3
          break
        }
        i += 1
      }
      return Token(@token.CData, len=i)
    } else if starts_with_at(src, 0, "<!") {
      let mut i = 2
      while i < len {
        if src[i] == '>' {
          i += 1
          break
        }
        i += 1
      }
      return Token(@token.Doctype, len=i)
    } else {
      let (tag_name, end) = read_open_tag_body(src, 1)
      return Token(@token.OpenTag(tag_name), len=end)
    }
  }
  if ch == '=' {
    return Token(@token.Eq, len=1)
  }
  if ch == '"' || ch == '\'' {
    let end = read_attr_value(src, 0)
    return Token(@token.StringLit, len=end)
  }
  let mut i = 1
  while i < len && src[i] != '<' {
    i += 1
  }
  Token(@token.Text, len=i)
}

///|
/// Lexer mode for `<script>`/`<style>` raw-text content (loom #626).
#derive(Eq)
priv enum HtmlLexMode {
  Normal
  RawText(String)
}

///|
fn matches_raw_text_close(src : StringView, pos : Int32, tag : String) -> Bool {
  let len = src.length()
  let tlen = tag.length()
  if pos + 2 + tlen > len {
    return false
  }
  if src[pos] != '<' || src[pos + 1] != '/' {
    return false
  }
  for i = 0; i < tlen; i = i + 1 {
    let c = src[pos + 2 + i]
    let lower = if c >= 'A' && c <= 'Z' {
      (c.to_int() + 32).to_uint16()
    } else {
      c
    }
    if lower != tag[i] {
      return false
    }
  }
  let after = pos + 2 + tlen
  after >= len || !is_tag_name_cu(src[after])
}

///|
fn find_raw_text_close(src : StringView, tag : String) -> Int32 {
  let len = src.length()
  let mut i = 0
  while i < len {
    if src[i] == '<' && matches_raw_text_close(src, i, tag) {
      return i
    }
    i += 1
  }
  len
}

///|
fn html_mode_lex_step(
  src : StringView,
  mode : HtmlLexMode,
) -> (@loom.LexStep[@token.Token], HtmlLexMode) {
  match mode {
    Normal => {
      let step = html_step_normal(src)
      let next_mode = match step {
        Token(@token.OpenTag(name), ..) =>
          match @syntax.classify_element(name) {
            Some(kind) if @syntax.is_raw_text_element(kind) =>
              RawText(ascii_lower_tag_name(name))
            _ => Normal
          }
        _ => Normal
      }
      (step, next_mode)
    }
    RawText(tag) => {
      let close_at = find_raw_text_close(src, tag)
      if close_at > 0 {
        (Token(@token.RawText, len=close_at), Normal)
      } else {
        // Empty content (e.g. `<script></script>`) — re-dispatch in Normal mode.
        html_mode_lex_step(src, Normal)
      }
    }
  }
}

///|
let html_stateful_lexer : @loom.StatefulLexer[@token.Token] = @loom.StatefulLexer(
  initial_mode=Normal,
  step=html_mode_lex_step,
  can_resume=mode => mode == Normal,
)

///|
pub fn lex(
  source_id : @diagnostic.SourceId,
  input : String,
) -> @loom.LexResult[@token.Token] {
  @loom.Lexer::Stateful(html_stateful_lexer).lex(input, source_id~)
}
