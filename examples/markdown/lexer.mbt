///|
fn char_at(input : String, pos : Int32) -> Char? {
  input.get_char(pos)
}

///|
#cfg(target="js")
extern "js" fn detach_owned_lexeme(text : String) -> String =
  #| (text) => [" ", text].join("").slice(1)

///|
#cfg(not(target="js"))
fn detach_owned_lexeme(text : String) -> String {
  text
}

///|
fn detach_lexeme(text : StringView) -> String {
  detach_owned_lexeme(text.to_owned())
}

///|
/// Count consecutive backticks starting at pos.
fn count_backticks(input : String, pos : Int32) -> Int32 {
  let mut n = 0
  while pos + n < input.length() {
    match char_at(input, pos + n) {
      Some('`') => n = n + 1
      _ => break
    }
  }
  n
}

///|
fn count_fence_characters(
  input : String,
  pos : Int32,
  fence_character : Char,
) -> Int32 {
  let mut n = 0
  while pos + n < input.length() {
    match char_at(input, pos + n) {
      Some(ch) if ch == fence_character => n = n + 1
      _ => break
    }
  }
  n
}

///|
/// Count consecutive '#' starting at pos.
fn count_hashes(input : String, pos : Int32) -> Int32 {
  let mut n = 0
  while pos + n < input.length() && n < 6 {
    match char_at(input, pos + n) {
      Some('#') => n = n + 1
      _ => break
    }
  }
  n
}

///|
/// True when the character at `pos` is preceded by an odd-length contiguous
/// backslash run (CommonMark §6.5: only odd runs escape the following char).
fn preceded_by_odd_backslashes(input : String, pos : Int32) -> Bool {
  for i = pos - 1, count = 0; i >= 0; {
    match char_at(input, i) {
      Some('\\') => continue i - 1, count + 1
      _ => break count % 2 == 1
    }
  } nobreak {
    count % 2 == 1
  }
}

///|
fn ordered_list_marker_at(input : String, pos : Int32) -> OrderedListMarker? {
  let digits = count_ordered_marker_digits(input, pos)
  guard digits > 0 else { return None }
  guard char_at(input, pos + digits + 1) is Some(' ' | '\t') else {
    return None
  }
  match char_at(input, pos + digits) {
    Some('.') | Some(')') =>
      ordered_list_marker_from_text(input[pos:pos + digits + 1].to_owned())
    _ => None
  }
}

///|
fn find_line_end(input : String, pos : Int32) -> Int32 {
  let mut line_end = pos
  while line_end < input.length() {
    match char_at(input, line_end) {
      Some('\r') | Some('\n') | None => break
      _ => line_end = next_char_offset(input, line_end)
    }
  }
  line_end
}

///|
fn line_is_blank(input : String, pos : Int32, line_end : Int32) -> Bool {
  input[pos:line_end].is_blank()
}

///|
fn line_end_including_break(input : String, line_end : Int32) -> Int32 {
  if line_end >= input.length() {
    line_end
  } else {
    match char_at(input, line_end) {
      Some('\r') => {
        let next = next_char_offset(input, line_end)
        if next < input.length() && char_at(input, next) == Some('\n') {
          next_char_offset(input, next)
        } else {
          next
        }
      }
      Some('\n') => next_char_offset(input, line_end)
      _ => line_end
    }
  }
}

///|
fn is_ascii_letter(ch : Char) -> Bool {
  match ch {
    'A'..<='Z' | 'a'..<='z' => true
    _ => false
  }
}

///|
fn is_html_name_char(ch : Char) -> Bool {
  match ch {
    'A'..<='Z' | 'a'..<='z' | '0'..<='9' | '-' => true
    _ => false
  }
}

///|
fn is_type1_tag_name(tag : String) -> Bool {
  match tag.to_lower() {
    "pre" | "script" | "style" | "textarea" => true
    _ => false
  }
}

///|
fn is_type6_tag_name(tag : String) -> Bool {
  match tag.to_lower() {
    "address"
    | "article"
    | "aside"
    | "base"
    | "basefont"
    | "blockquote"
    | "body"
    | "caption"
    | "center"
    | "col"
    | "colgroup"
    | "dd"
    | "details"
    | "dialog"
    | "dir"
    | "div"
    | "dl"
    | "dt"
    | "fieldset"
    | "figcaption"
    | "figure"
    | "footer"
    | "form"
    | "frame"
    | "frameset"
    | "h1"
    | "h2"
    | "h3"
    | "h4"
    | "h5"
    | "h6"
    | "head"
    | "header"
    | "hr"
    | "html"
    | "iframe"
    | "legend"
    | "li"
    | "link"
    | "main"
    | "menu"
    | "menuitem"
    | "nav"
    | "noframes"
    | "ol"
    | "optgroup"
    | "option"
    | "p"
    | "param"
    | "search"
    | "section"
    | "summary"
    | "table"
    | "tbody"
    | "td"
    | "tfoot"
    | "th"
    | "thead"
    | "title"
    | "tr"
    | "track"
    | "ul" => true
    _ => false
  }
}

///|
fn extract_html_tag_name(line : StringView, pos : Int32) -> (String, Int32)? {
  guard line.get_char(pos).map_or(false, is_ascii_letter) else { return None }
  let mut end = pos
  while end < line.length() {
    match line.get_char(end) {
      Some(ch) if is_html_name_char(ch) => end = end + 1
      _ => break
    }
  }
  Some((line[pos:end].to_owned(), end))
}

///|
fn html_tag_name_follow_is_valid(line : StringView, tag_end : Int32) -> Bool {
  if tag_end >= line.length() {
    true
  } else {
    match line.get_char(tag_end) {
      Some(' ') | Some('\t') | Some('/') | Some('>') => true
      _ => false
    }
  }
}

///|
fn line_is_complete_type7_html_tag(line : StringView) -> Bool {
  let owned = line.to_owned()
  match classify_inline_html_at(owned, 0, None) {
    Some({ kind: InlineHtmlAngle, end, }) => owned[end:].trim().is_empty()
    _ => false
  }
}

///|
priv enum HtmlBlockKind {
  Type1(String)
  Until(String)
  Type6
  Type7
}

///|
fn is_type1_html_block_delimiter(delimiter : String) -> Bool {
  delimiter == "</script>" ||
  delimiter == "</pre>" ||
  delimiter == "</style>" ||
  delimiter == "</textarea>"
}

///|
fn line_contains_type1_html_block_end(line : StringView) -> Bool {
  let lower = line.to_lower()
  lower.contains("</script>") ||
  lower.contains("</pre>") ||
  lower.contains("</style>") ||
  lower.contains("</textarea>")
}

///|
fn html_block_until_line_ends(line : StringView, delimiter : String) -> Bool {
  if is_type1_html_block_delimiter(delimiter) {
    line_contains_type1_html_block_end(line)
  } else {
    line.to_lower().contains(delimiter)
  }
}

///|
fn HtmlBlockKind::interrupts_paragraph(self : HtmlBlockKind) -> Bool {
  match self {
    Type7 => false
    Type1(_) | Until(_) | Type6 => true
  }
}

///|
fn classify_html_block_opening(line : StringView) -> HtmlBlockKind? {
  let trimmed = line.trim_start()
  guard trimmed.has_prefix("<") else { return None }
  if trimmed.has_prefix("<!--") {
    return Some(Until("-->"))
  }
  if trimmed.has_prefix("<?") {
    return Some(Until("?>"))
  }
  if trimmed.has_prefix("<![CDATA[") {
    return Some(Until("]]>"))
  }
  if trimmed.has_prefix("<!") {
    match trimmed.get_char(2) {
      Some(ch) if is_ascii_letter(ch) => return Some(Until(">"))
      _ => return None
    }
  }
  let name_start = if trimmed.has_prefix("</") { 2 } else { 1 }
  match extract_html_tag_name(trimmed, name_start) {
    // Type 1 is open tags only (`<pre>`, not `</pre>`), and any complete
    // closing tag from the Type 1 set terminates the block.
    Some((tag, tag_end)) if name_start == 1 &&
      html_tag_name_follow_is_valid(trimmed, tag_end) &&
      is_type1_tag_name(tag) => Some(Type1("</" + tag.to_lower() + ">"))
    Some((tag, tag_end)) if html_tag_name_follow_is_valid(trimmed, tag_end) &&
      is_type6_tag_name(tag) => Some(Type6)
    Some((_tag, tag_end)) if html_tag_name_follow_is_valid(trimmed, tag_end) &&
      (name_start == 1 || name_start == 2) &&
      line_is_complete_type7_html_tag(trimmed) => Some(Type7)
    _ => None
  }
}

///|

///|
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn next_char_clamped(input : String, offset : Int32, limit : Int32) -> Int32 {
  if offset >= limit {
    limit
  } else {
    next_char_offset(input, offset)
  }
}

///|
/// Check whether `input[pos:line_end]` is a thematic break, returning
/// `(is_thematic_break, read_extent)` where `read_extent` is the furthest
/// offset inspected.
fn check_thematic_break(
  input : String,
  pos : Int32,
  line_end : Int32,
) -> (Bool, Int32) {
  guard pos < line_end else { return (false, pos) }
  let marker = match char_at(input, pos) {
    Some('-' | '_' | '*' as ch) => ch
    Some(_) => return (false, next_char_offset(input, pos))
    None => return (false, pos)
  }
  let mut count = 1
  let mut i = next_char_offset(input, pos)
  while i < line_end {
    let next = next_char_offset(input, i)
    match char_at(input, i) {
      Some(ch) if ch == marker => count += 1
      Some(' ' | '\t') => ()
      _ => return (false, next)
    }
    i = next
  }
  (count >= 3, line_end)
}

///|
/// Classify an HTML block opening at `pos` (where `input[pos] == '<'`),
/// returning `(kind, read_extent)` where `read_extent` is the furthest offset
/// inspected to make the decision.
fn classify_html_block_opening_with_extent(
  input : String,
  pos : Int32,
  line_end : Int32,
) -> (HtmlBlockKind?, Int32) {
  let line : StringView = input[pos:line_end]
  match classify_html_block_opening(line) {
    Some(kind) => (Some(kind), line_end)
    None => {
      if line.has_prefix("<!") {
        let extent = if pos + 9 < line_end { pos + 9 } else { line_end }
        return (None, extent)
      }
      let name_start = if line.has_prefix("</") { 2 } else { 1 }
      match extract_html_tag_name(line, name_start) {
        Some((_, tag_end)) =>
          if html_tag_name_follow_is_valid(line, tag_end) {
            // Reached Type 7 check which inspects through line_end.
            (None, line_end)
          } else {
            (None, next_char_clamped(input, pos + tag_end, line_end))
          }
        None => (None, next_char_clamped(input, pos + name_start, line_end))
      }
    }
  }
}

///|
fn html_block_next_line_mode(
  line : StringView,
  kind : HtmlBlockKind,
  defer_type6_body : Bool,
) -> MarkdownLexMode {
  match kind {
    Type1(delimiter) =>
      if html_block_until_line_ends(line, delimiter) {
        LineStart
      } else {
        HtmlBlockUntil(delimiter)
      }
    Type6 => if defer_type6_body { LineStart } else { HtmlBlockRaw }
    Type7 => LineStart
    Until(delimiter) =>
      if html_block_until_line_ends(line, delimiter) {
        LineStart
      } else {
        HtmlBlockUntil(delimiter)
      }
  }
}

///|
fn emit_newline_if_present(
  emit : @loom.LexEmitter[Token],
  line_end : Int32,
  break_end : Int32,
) -> Unit {
  if break_end > line_end {
    emit.token(Newline, len=break_end - line_end)
  }
}

///|
fn emit_html_block_open_line(
  input : String,
  pos : Int32,
  line_end : Int32,
  break_end : Int32,
  kind : HtmlBlockKind,
  emit : @loom.LexEmitter[Token],
  defer_type6_body~ : Bool = false,
) -> MarkdownLexMode {
  let line : StringView = input[pos:line_end]
  emit.token(HtmlBlockOpen(detach_lexeme(line)), len=line_end - pos)
  emit_newline_if_present(emit, line_end, break_end)
  html_block_next_line_mode(line, kind, defer_type6_body)
}

///|
fn opening_fence_mode(
  input : String,
  line_start : Int32,
  pos : Int32,
  fence_len : Int32,
  fence_char : Char,
  quoted : Bool,
) -> MarkdownLexMode {
  let opening_indent = visual_column_at_offset(input, pos)
  if quoted {
    let quote_indents = source_fence_quote_indents(input, line_start, pos)
    QuotedCodeBlock(fence_len~, fence_char~, opening_indent~, quote_indents~)
  } else {
    CodeBlock(fence_len~, fence_char~, opening_indent~)
  }
}

///|
fn find_backtick_in_slice(input : String, start : Int32, end : Int32) -> Int32? {
  let mut i = start
  while i < end {
    match char_at(input, i) {
      Some('`') => return Some(i)
      None => break
      _ => i = next_char_offset(input, i)
    }
  }
  None
}

///|
priv enum FenceAttempt {
  Opened(MarkdownLexMode)
  InlineBackticks(len~ : Int32, read_extent~ : Int32)
  NotAFence(read_extent~ : Int32)
}

///|
fn try_emit_code_fence_line(
  input : String,
  line_start : Int32,
  pos : Int32,
  line_end : Int32,
  break_end : Int32,
  fence_character : Char,
  quoted : Bool,
  emit : @loom.LexEmitter[Token],
) -> FenceAttempt {
  if fence_character == '`' {
    match @payload_lexer.step_lex(input, pos) {
      @loom.LexStep::Token(
        @payload_lexer.Token::CodeFenceOpen(length, info_text),
        len~,
      ) =>
        match find_backtick_in_slice(input, pos + length, line_end) {
          Some(bt_pos) => {
            emit.token(Backtick, len=length)
            InlineBackticks(len=length, read_extent=bt_pos + 1)
          }
          None => {
            let mode = opening_fence_mode(
              input, line_start, pos, length, fence_character, quoted,
            )
            emit.token(CodeFenceOpen(length, detach_lexeme(info_text[:])), len~)
            emit_newline_if_present(emit, line_end, break_end)
            Opened(mode)
          }
        }
      _ => {
        let n = count_backticks(input, pos)
        NotAFence(read_extent=next_char_clamped(input, pos + n, line_end))
      }
    }
  } else {
    let n = count_fence_characters(input, pos, fence_character)
    if n < 3 {
      return NotAFence(read_extent=next_char_clamped(input, pos + n, line_end))
    }
    let info : StringView = input[pos + n:line_end]
    let mode = opening_fence_mode(
      input, line_start, pos, n, fence_character, quoted,
    )
    emit.token(CodeFenceOpen(n, detach_lexeme(info)), len=line_end - pos)
    emit_newline_if_present(emit, line_end, break_end)
    Opened(mode)
  }
}

///|
fn try_emit_heading_marker(
  input : String,
  pos : Int32,
  line_end : Int32,
  emit : @loom.LexEmitter[Token],
) -> (Int32?, Int32) {
  match @payload_lexer.step_lex(input, pos) {
    @loom.LexStep::Token(@payload_lexer.Token::HeadingMarker(level), len~) => {
      emit.token(HeadingMarker(level), len~)
      (Some(pos + len), pos + len)
    }
    _ => {
      let n = count_hashes(input, pos)
      if n > 0 && n <= 6 {
        if pos + n == line_end {
          emit.token(HeadingMarker(n), len=n)
          (Some(line_end), line_end)
        } else {
          (None, next_char_clamped(input, pos + n, line_end))
        }
      } else {
        (None, next_char_clamped(input, pos + n, line_end))
      }
    }
  }
}

///|
/// Special characters that terminate a Text run in Inline mode.
fn is_inline_special(ch : Char) -> Bool {
  match ch {
    '*' | '_' | '`' | '[' | ']' | '(' | ')' | '<' | '>' | '\r' | '\n' => true
    _ => false
  }
}

///|
/// Emit one pure inline token at `pos` (strictly before a line break / EOF)
/// and return the next offset.
fn emit_inline_token(
  input : String,
  pos : Int32,
  emit : @loom.LexEmitter[Token],
) -> Int32 {
  match char_at(input, pos) {
    Some('*') => {
      emit.token(Star, len=1)
      pos + 1
    }
    Some('_') => {
      emit.token(Underscore, len=1)
      pos + 1
    }
    Some('`') => {
      let run_len = count_backticks(input, pos)
      emit.token(Backtick, len=run_len)
      pos + run_len
    }
    Some('[') => {
      emit.token(LeftBracket, len=1)
      pos + 1
    }
    Some(']') => {
      emit.token(RightBracket, len=1)
      pos + 1
    }
    Some('(') => {
      emit.token(LeftParen, len=1)
      pos + 1
    }
    Some(')') => {
      emit.token(RightParen, len=1)
      pos + 1
    }
    Some('<') => {
      emit.token(Text("<"), len=1)
      pos + 1
    }
    Some('>') => {
      emit.token(Text(">"), len=1)
      pos + 1
    }
    _ => {
      let mut end = next_char_offset(input, pos)
      while end < input.length() {
        match char_at(input, end) {
          Some(ch) if is_inline_special(ch) =>
            if ch != '`' &&
              ch != '>' &&
              ch != '\r' &&
              ch != '\n' &&
              end > pos &&
              preceded_by_odd_backslashes(input, end) {
              end = next_char_offset(input, end)
            } else {
              break
            }
          None => break
          _ => end = next_char_offset(input, end)
        }
      }
      emit.token(Text(detach_lexeme(input[pos:end])), len=end - pos)
      end
    }
  }
}

///|
priv enum PrefixState {
  AtLineStart
  AfterBlockQuote
  AfterListMarker
}

///|
/// Lex from `LineStart` as a single chunk: parse the line's prefix once,
/// tracking the exact `read_extent` of every prefix decision, then emit
/// inline tokens until `cur >= read_extent` (switching to resumable `Inline`)
/// or until the end of the line (switching to `LineStart`).
fn lex_line_start_chunk(
  input : String,
  line_start : Int32,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  let line_end = find_line_end(input, line_start)
  let break_end = line_end_including_break(input, line_end)
  let mut cur = line_start
  let mut read_extent = line_start
  let mut state = AtLineStart
  // Memoize the most recent failed thematic-break scan on this line so
  // repeated identical markers (e.g. 1024 `- ` markers) stay O(N).
  let mut non_tb_char : Char = '\u{0}'
  let mut non_tb_stop : Int32 = -1
  let check_tb = fn(pos : Int32) -> Bool {
    match char_at(input, pos) {
      Some(ch) if ch == non_tb_char && pos < non_tb_stop => {
        read_extent = max_i32(read_extent, non_tb_stop)
        false
      }
      Some('-' | '_' | '*' as ch) => {
        let (is_tb, extent) = check_thematic_break(input, pos, line_end)
        read_extent = max_i32(read_extent, extent)
        if !is_tb {
          non_tb_char = ch
          non_tb_stop = extent
        }
        is_tb
      }
      _ => {
        read_extent = max_i32(
          read_extent,
          next_char_clamped(input, pos, line_end),
        )
        false
      }
    }
  }
  while cur < line_end {
    match state {
      AtLineStart | AfterBlockQuote => {
        let quoted = state is AfterBlockQuote
        match char_at(input, cur) {
          Some(' ' | '\t') => {
            let (indent_end, _) = leading_indent_end_offset_and_column(
              input, cur, 0,
            )
            if indent_end >= line_end {
              emit.token(BlankLine, len=break_end - cur)
              return LineStart
            }
            read_extent = max_i32(
              read_extent,
              next_char_clamped(input, indent_end, line_end),
            )
            emit.token(
              Indentation(detach_lexeme(input[cur:indent_end])),
              len=indent_end - cur,
            )
            cur = indent_end
            continue
          }
          Some('<') => {
            let (kind, extent) = classify_html_block_opening_with_extent(
              input, cur, line_end,
            )
            read_extent = max_i32(read_extent, extent)
            match kind {
              Some(kind) =>
                return emit_html_block_open_line(
                  input,
                  cur,
                  line_end,
                  break_end,
                  kind,
                  emit,
                  defer_type6_body=quoted,
                )
              None => break
            }
          }
          Some('`' | '~' as fence) =>
            match
              try_emit_code_fence_line(
                input, line_start, cur, line_end, break_end, fence, quoted, emit,
              ) {
              Opened(mode) => return mode
              InlineBackticks(len~, read_extent=extent) => {
                read_extent = max_i32(read_extent, extent)
                cur += len
                break
              }
              NotAFence(read_extent=extent) => {
                read_extent = max_i32(read_extent, extent)
                break
              }
            }
          Some('-' | '_' | '*' as ch) => {
            if check_tb(cur) {
              emit.token(ThematicBreak, len=line_end - cur)
              if break_end > line_end {
                emit.token(BlankLine, len=break_end - line_end)
              }
              return LineStart
            }
            if ch == '_' {
              break
            }
            match char_at(input, cur + 1) {
              Some(' ' | '\t') => {
                read_extent = max_i32(read_extent, cur + 2)
                emit.token(ListMarker, len=2)
                cur += 2
                state = AfterListMarker
                continue
              }
              _ if cur + 1 == line_end => {
                read_extent = max_i32(read_extent, line_end)
                emit.token(ListMarker, len=1)
                cur = line_end
                state = AfterListMarker
                break
              }
              _ => {
                read_extent = max_i32(
                  read_extent,
                  next_char_clamped(input, cur + 1, line_end),
                )
                break
              }
            }
          }
          Some('+') =>
            match char_at(input, cur + 1) {
              Some(' ' | '\t') => {
                read_extent = max_i32(read_extent, cur + 2)
                emit.token(ListMarker, len=2)
                cur += 2
                state = AfterListMarker
                continue
              }
              _ if cur + 1 == line_end => {
                read_extent = max_i32(read_extent, line_end)
                emit.token(ListMarker, len=1)
                cur = line_end
                state = AfterListMarker
                break
              }
              _ => {
                read_extent = max_i32(
                  read_extent,
                  next_char_clamped(input, cur + 1, line_end),
                )
                break
              }
            }
          Some('#') => {
            let (next_cur, extent) = try_emit_heading_marker(
              input, cur, line_end, emit,
            )
            read_extent = max_i32(read_extent, extent)
            match next_cur {
              Some(next_cur) => cur = next_cur
              None => ()
            }
            break
          }
          Some('>') => {
            let len = match char_at(input, cur + 1) {
              Some(' ' | '\t') => 2
              _ => 1
            }
            read_extent = max_i32(
              read_extent,
              next_char_clamped(input, cur + 1, line_end),
            )
            emit.token(BlockQuoteMarker, len~)
            cur += len
            state = AfterBlockQuote
            continue
          }
          Some(ch) if is_decimal_digit(ch) => {
            let digits = count_ordered_marker_digits(input, cur)
            match ordered_list_marker_at(input, cur) {
              Some(marker) => {
                let marker_len = digits + 2
                read_extent = max_i32(read_extent, cur + marker_len)
                emit.token(OrderedListMarker(marker), len=marker_len)
                cur += marker_len
                state = AfterListMarker
                continue
              }
              None => {
                let delim_pos = cur + digits
                if delim_pos + 1 == line_end &&
                  char_at(input, delim_pos) is Some('.' | ')') {
                  match
                    ordered_list_marker_from_text(
                      input[cur:delim_pos + 1].to_owned(),
                    ) {
                    Some(marker) => {
                      read_extent = max_i32(read_extent, line_end)
                      emit.token(OrderedListMarker(marker), len=digits + 1)
                      cur = line_end
                      state = AfterListMarker
                      break
                    }
                    None => {
                      read_extent = max_i32(read_extent, line_end)
                      break
                    }
                  }
                }
                let probe_end = if delim_pos + 1 < line_end {
                  next_char_clamped(input, delim_pos + 1, line_end)
                } else {
                  line_end
                }
                read_extent = max_i32(read_extent, probe_end)
                break
              }
            }
          }
          _ => {
            read_extent = max_i32(
              read_extent,
              next_char_clamped(input, cur, line_end),
            )
            break
          }
        }
      }
      AfterListMarker => {
        // Optional spaces/tabs before a nested block start are emitted as
        // `Text` ONLY when a nested block start actually follows; otherwise
        // they stay merged with the following inline text run.
        let mut probe = cur
        while probe < line_end && char_at(input, probe) is Some(' ' | '\t') {
          probe += 1
        }
        if probe >= line_end {
          break
        }
        let emit_padding = fn() {
          if probe > cur {
            emit.token(Text(detach_lexeme(input[cur:probe])), len=probe - cur)
          }
        }
        match char_at(input, probe) {
          Some('-' | '*' | '+') => {
            let is_tb = if char_at(input, probe) is Some('+') {
              false
            } else {
              check_tb(probe)
            }
            if is_tb {
              break
            }
            match char_at(input, probe + 1) {
              Some(' ' | '\t') => {
                read_extent = max_i32(read_extent, probe + 2)
                emit_padding()
                emit.token(ListMarker, len=2)
                cur = probe + 2
                continue
              }
              _ if probe + 1 == line_end => {
                read_extent = max_i32(read_extent, line_end)
                emit_padding()
                emit.token(ListMarker, len=1)
                cur = line_end
                break
              }
              _ => {
                read_extent = max_i32(
                  read_extent,
                  next_char_clamped(input, probe + 1, line_end),
                )
                break
              }
            }
          }
          Some(ch) if is_decimal_digit(ch) => {
            let digits = count_ordered_marker_digits(input, probe)
            match ordered_list_marker_at(input, probe) {
              Some(marker) => {
                let marker_len = digits + 2
                read_extent = max_i32(read_extent, probe + marker_len)
                emit_padding()
                emit.token(OrderedListMarker(marker), len=marker_len)
                cur = probe + marker_len
                continue
              }
              None => {
                let probe_end = if probe + digits + 1 < line_end {
                  next_char_clamped(input, probe + digits + 1, line_end)
                } else {
                  line_end
                }
                read_extent = max_i32(read_extent, probe_end)
                break
              }
            }
          }
          Some('#') => {
            let n = count_hashes(input, probe)
            if n > 0 && n <= 6 {
              match char_at(input, probe + n) {
                Some(' ' | '\t') => {
                  read_extent = max_i32(read_extent, probe + n + 1)
                  emit_padding()
                  emit.token(HeadingMarker(n), len=n + 1)
                  cur = probe + n + 1
                  break
                }
                _ if probe + n == line_end => {
                  read_extent = max_i32(read_extent, line_end)
                  emit_padding()
                  emit.token(HeadingMarker(n), len=n)
                  cur = line_end
                  break
                }
                _ => {
                  read_extent = max_i32(
                    read_extent,
                    next_char_clamped(input, probe + n, line_end),
                  )
                  break
                }
              }
            } else {
              read_extent = max_i32(
                read_extent,
                next_char_clamped(input, probe + n, line_end),
              )
              break
            }
          }
          Some('>') => {
            let len = match char_at(input, probe + 1) {
              Some(' ' | '\t') => 2
              _ => 1
            }
            read_extent = max_i32(
              read_extent,
              next_char_clamped(input, probe + 1, line_end),
            )
            emit_padding()
            emit.token(BlockQuoteMarker, len~)
            cur = probe + len
            state = AfterBlockQuote
            continue
          }
          Some('`' | '~' as fence) => {
            let n = count_fence_characters(input, probe, fence)
            if n >= 3 {
              emit_padding()
              match
                try_emit_code_fence_line(
                  input, line_start, probe, line_end, break_end, fence, false, emit,
                ) {
                Opened(mode) => return mode
                InlineBackticks(len~, read_extent=extent) => {
                  read_extent = max_i32(read_extent, extent)
                  cur = probe + len
                  break
                }
                NotAFence(read_extent=extent) => {
                  read_extent = max_i32(read_extent, extent)
                  cur = probe
                  break
                }
              }
            } else {
              read_extent = max_i32(
                read_extent,
                next_char_clamped(input, probe + n, line_end),
              )
              break
            }
          }
          Some('<') => {
            let (kind, extent) = classify_html_block_opening_with_extent(
              input, probe, line_end,
            )
            read_extent = max_i32(read_extent, extent)
            match kind {
              Some(Type6) => {
                emit_padding()
                return emit_html_block_open_line(
                  input,
                  probe,
                  line_end,
                  break_end,
                  Type6,
                  emit,
                  defer_type6_body=true,
                )
              }
              _ => break
            }
          }
          _ => {
            read_extent = max_i32(
              read_extent,
              next_char_clamped(input, probe, line_end),
            )
            break
          }
        }
      }
    }
  }
  // Empty line or trailing empty after BlockQuoteMarker -> BlankLine.
  if cur == line_end {
    if break_end > line_end {
      match state {
        AtLineStart | AfterBlockQuote =>
          emit.token(BlankLine, len=break_end - line_end)
        AfterListMarker => emit.token(Newline, len=break_end - line_end)
      }
    }
    return LineStart
  }
  // Emit inline tokens until we have passed `read_extent`, so the subsequent
  // `Inline` step boundary is guaranteed not to have been read by any prefix
  // decision.
  while cur < line_end && (cur < read_extent || cur == line_start) {
    cur = emit_inline_token(input, cur, emit)
  }
  if cur < line_end {
    Inline
  } else {
    emit_newline_if_present(emit, line_end, break_end)
    LineStart
  }
}

///|
fn lex_inline_chunk(
  input : String,
  pos : Int32,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  match input.legacy_view(start=pos) {
    ['\r', '\n', ..] => {
      emit.token(Newline, len=2)
      LineStart
    }
    ['\r', ..] | ['\n', ..] => {
      emit.token(Newline, len=1)
      LineStart
    }
    _ => {
      ignore(emit_inline_token(input, pos, emit))
      Inline
    }
  }
}

///|
fn line_starts_with_block_quote_marker(input : String, pos : Int32) -> Bool {
  let line_end = find_line_end(input, pos)
  let (start, col) = leading_indent_end_offset_and_column(input, pos, 0)
  guard start < line_end && col <= 3 else { return false }
  char_at(input, start) is Some('>')
}

///|
fn code_fence_close_end(
  input : String,
  fence_start : Int32,
  fence_len : Int32,
  fence_character : Char,
) -> Int32? {
  let n = count_fence_characters(input, fence_start, fence_character)
  if n < fence_len {
    return None
  }
  let mut after = fence_start + n
  while after < input.length() {
    match char_at(input, after) {
      Some('\r') | Some('\n') | None => break
      Some(' ') | Some('\t') => after = after + 1
      _ => return None
    }
  }
  if after < input.length() {
    match input.legacy_view(start=after) {
      ['\r', '\n', .. rest] => Some(rest.start_offset())
      ['\r', .. rest] | ['\n', .. rest] => Some(rest.start_offset())
      _ => Some(after)
    }
  } else {
    Some(after)
  }
}

///|
fn code_block_close_end_at(
  input : String,
  pos : Int32,
  fence_len : Int32,
  fence_character : Char,
  opening_indent : Int32,
) -> Int32? {
  let max_leading_spaces = code_block_max_leading_spaces(opening_indent)
  let mut fence_start = pos
  let mut leading_spaces = 0
  while leading_spaces < max_leading_spaces &&
        char_at(input, fence_start) is Some(' ') {
    fence_start = fence_start + 1
    leading_spaces = leading_spaces + 1
  }
  code_fence_close_end(input, fence_start, fence_len, fence_character)
}

///|
fn lex_code_block_body_line(
  input : String,
  pos : Int32,
  fence_len : Int32,
  fence_character : Char,
  opening_indent : Int32,
  mode : MarkdownLexMode,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  match
    code_block_close_end_at(
      input, pos, fence_len, fence_character, opening_indent,
    ) {
    Some(fence_end) => {
      emit.token(CodeFenceClose, len=fence_end - pos)
      LineStart
    }
    None => {
      let line_end = find_line_end(input, pos)
      let break_end = line_end_including_break(input, line_end)
      if line_end > pos {
        emit.token(
          CodeText(detach_lexeme(input[pos:line_end])),
          len=line_end - pos,
        )
      }
      emit_newline_if_present(emit, line_end, break_end)
      mode
    }
  }
}

///|
fn lex_quoted_code_block_chunk(
  input : String,
  pos : Int32,
  fence_len : Int32,
  fence_character : Char,
  opening_indent : Int32,
  mode : MarkdownLexMode,
  quote_indents : Array[Int32],
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  match quoted_code_prefix_end(input, pos, quote_indents) {
    None => lex_line_start_chunk(input, pos, emit)
    Some(prefix_end) => {
      let mut cur = pos
      if char_at(input, cur) is Some(' ' | '\t') {
        let (indent_end, _) = leading_indent_end_offset_and_column(
          input, cur, 0,
        )
        if indent_end > cur {
          emit.token(
            Indentation(detach_lexeme(input[cur:indent_end])),
            len=indent_end - cur,
          )
          cur = indent_end
        }
      }
      if prefix_end > cur {
        emit.token(BlockQuoteMarker, len=prefix_end - cur)
        cur = prefix_end
      }
      lex_code_block_body_line(
        input, cur, fence_len, fence_character, opening_indent, mode, emit,
      )
    }
  }
}

///|
fn lex_html_block_raw_chunk(
  input : String,
  pos : Int32,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  let line_end = find_line_end(input, pos)
  let break_end = line_end_including_break(input, line_end)
  if line_is_blank(input, pos, line_end) {
    if break_end > pos {
      emit.token(BlankLine, len=break_end - pos)
    }
    LineStart
  } else {
    emit.token(HtmlText(detach_lexeme(input[pos:line_end])), len=line_end - pos)
    emit_newline_if_present(emit, line_end, break_end)
    HtmlBlockRaw
  }
}

///|
fn lex_html_block_until_chunk(
  input : String,
  pos : Int32,
  delimiter : String,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  let line_end = find_line_end(input, pos)
  let break_end = line_end_including_break(input, line_end)
  let line : StringView = input[pos:line_end]
  let closes = line_end > pos && html_block_until_line_ends(line, delimiter)
  if line_end > pos {
    emit.token(HtmlText(detach_lexeme(line)), len=line_end - pos)
  }
  emit_newline_if_present(emit, line_end, break_end)
  if closes {
    LineStart
  } else {
    HtmlBlockUntil(delimiter)
  }
}

///|
/// Chunk-oriented mode-aware lexer step.
fn lex_chunk(
  input : String,
  pos : Int32,
  mode : MarkdownLexMode,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  if pos >= input.length() {
    return mode
  }
  match mode {
    LineStart => lex_line_start_chunk(input, pos, emit)
    Inline => lex_inline_chunk(input, pos, emit)
    CodeBlock(fence_len~, fence_char~, opening_indent~) =>
      lex_code_block_body_line(
        input, pos, fence_len, fence_char, opening_indent, mode, emit,
      )
    QuotedCodeBlock(fence_len~, fence_char~, opening_indent~, quote_indents~) =>
      lex_quoted_code_block_chunk(
        input, pos, fence_len, fence_char, opening_indent, mode, quote_indents, emit,
      )
    HtmlBlockRaw => lex_html_block_raw_chunk(input, pos, emit)
    HtmlBlockUntil(delimiter) =>
      lex_html_block_until_chunk(input, pos, delimiter, emit)
  }
}

///|
/// Tokenize a full Markdown source string.
pub fn tokenize(input : String) -> Array[@loom.TokenInfo[Token]] {
  let result = make_markdown_lexer().lex(
    @diagnostic.SourceId("markdown"),
    input,
  )
  let tokens = result.tokens().iter().collect()
  tokens.push(@loom.TokenInfo(EOF, len=0))
  tokens
}
