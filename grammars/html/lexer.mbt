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
fn starts_with_at(cur : @loom.LexCursor, pos : Int32, prefix : String) -> Bool {
  let plen = prefix.length()
  for i in 0..<plen {
    let raw = cur.at(pos + i)
    if raw < 0 || raw.to_uint16() != prefix[i] {
      return false
    }
  }
  true
}

///|
fn skip_ws(cur : @loom.LexCursor, pos : Int32) -> Int32 {
  cur.skip_while(pos, is_whitespace_code_unit)
}

///|
fn read_tag_name(cur : @loom.LexCursor, pos : Int32) -> (String, Int32) {
  let i = cur.skip_while(pos, is_tag_name_cu)
  (cur.slice(pos, i).to_owned(), i)
}

///|
fn read_attr_value(cur : @loom.LexCursor, pos : Int32) -> Int32 {
  let q = cur.at(pos)
  if q < 0 {
    return pos
  }
  if q == '"' {
    let mut i = pos + 1
    while true {
      let c = cur.at(i)
      if c < 0 {
        break
      }
      if c == '"' {
        return i + 1
      } else if c == '\\' {
        i += 1
        if cur.at(i) >= 0 {
          i += 1
        }
      } else {
        i += 1
      }
    }
    i
  } else if q == '\'' {
    let mut i = pos + 1
    while true {
      let c = cur.at(i)
      if c < 0 {
        break
      }
      if c == '\'' {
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
fn read_open_tag_body(cur : @loom.LexCursor, pos : Int32) -> (String, Int32) {
  let mut i = skip_ws(cur, pos)
  let (name, next_i) = read_tag_name(cur, i)
  i = next_i
  let mut done = false
  while !done {
    i = skip_ws(cur, i)
    let raw = cur.at(i)
    if raw < 0 {
      break
    }
    let ch = raw.to_uint16()
    if ch == '>' {
      i += 1
      done = true
    } else if ch == '/' {
      i += 1
      if cur.at(i) == '>' {
        i += 1
        done = true
      }
    } else if is_tag_name_cu(ch) {
      let (_, after_attr) = read_tag_name(cur, i)
      i = skip_ws(cur, after_attr)
      if cur.at(i) == '=' {
        i = skip_ws(cur, i + 1)
        i = read_attr_value(cur, i)
      }
    } else if ch == '"' || ch == '\'' {
      i = read_attr_value(cur, i)
    } else {
      done = true
    }
  }
  (name, i)
}

///|
fn read_close_tag_body(cur : @loom.LexCursor, pos : Int32) -> (String, Int32) {
  let mut i = skip_ws(cur, pos)
  let (name, next_i) = read_tag_name(cur, i)
  i = skip_ws(cur, next_i)
  if cur.at(i) == '>' {
    i += 1
  }
  (name, i)
}

///|
fn html_step_normal(cur : @loom.LexCursor) -> @loom.LexStep[@token.Token] {
  let raw = cur.at(0)
  if raw < 0 {
    return Done
  }
  let ch = raw.to_uint16()
  if is_whitespace_code_unit(ch) {
    return Token(@token.Whitespace, len=skip_ws(cur, 1))
  }
  if ch == '<' {
    if cur.starts_with("</") {
      let (name, end) = read_close_tag_body(cur, 2)
      return Token(@token.CloseTag(name), len=end)
    } else if cur.starts_with("<!--") {
      let mut i : Int32 = 4
      while cur.at(i) >= 0 {
        if starts_with_at(cur, i, "-->") {
          i += 3
          break
        }
        i += 1
      }
      return Token(@token.Comment, len=i)
    } else if cur.starts_with("<![CDATA[") {
      let mut i : Int32 = 9
      while cur.at(i) >= 0 {
        if starts_with_at(cur, i, "]]>") {
          i += 3
          break
        }
        i += 1
      }
      return Token(@token.CData, len=i)
    } else if cur.starts_with("<!") {
      let mut i : Int32 = 2
      while true {
        let c = cur.at(i)
        if c < 0 {
          break
        }
        if c == '>' {
          i += 1
          break
        }
        i += 1
      }
      return Token(@token.Doctype, len=i)
    } else {
      let (tag_name, end) = read_open_tag_body(cur, 1)
      return Token(@token.OpenTag(tag_name), len=end)
    }
  }
  if ch == '=' {
    return Token(@token.Eq, len=1)
  }
  if ch == '"' || ch == '\'' {
    let end = read_attr_value(cur, 0)
    return Token(@token.StringLit, len=end)
  }
  let i = cur.skip_while(1, c => c != '<')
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
fn matches_raw_text_close(
  cur : @loom.LexCursor,
  pos : Int32,
  tag : String,
) -> Bool {
  let tlen = tag.length()
  if cur.at(pos) != '<' || cur.at(pos + 1) != '/' {
    return false
  }
  for i in 0..<tlen {
    let raw = cur.at(pos + 2 + i)
    if raw < 0 {
      return false
    }
    let c = raw.to_uint16()
    let lower = if c >= 'A' && c <= 'Z' {
      (c.to_int() + 32).to_uint16()
    } else {
      c
    }
    if lower != tag[i] {
      return false
    }
  }
  let after = cur.at(pos + 2 + tlen)
  after < 0 || !is_tag_name_cu(after.to_uint16())
}

///|
fn find_raw_text_close(cur : @loom.LexCursor, tag : String) -> Int32 {
  let mut i : Int32 = 0
  while true {
    let c = cur.at(i)
    if c < 0 {
      return i
    }
    if c == '<' && matches_raw_text_close(cur, i, tag) {
      return i
    }
    i += 1
  }
  i
}

///|
fn html_mode_lex_step(
  cur : @loom.LexCursor,
  mode : HtmlLexMode,
) -> (@loom.LexStep[@token.Token], HtmlLexMode) {
  match mode {
    Normal => {
      let step = html_step_normal(cur)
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
      let close_at = find_raw_text_close(cur, tag)
      if close_at > 0 {
        (Token(@token.RawText, len=close_at), Normal)
      } else {
        // Empty content (e.g. `<script></script>`) — re-dispatch in Normal mode.
        html_mode_lex_step(cur, Normal)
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
