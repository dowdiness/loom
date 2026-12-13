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
/// Line-bounded reader that automatically tracks the furthest offset inspected
/// (`max_read`) across prefix decisions so incremental relex boundaries derive
/// directly from actual reads without manual extent bookkeeping.
priv struct LineReader {
  input : String
  line_end : Int32
  mut max_read : Int32
}

///|
fn LineReader::new(
  input : String,
  start : Int32,
  line_end : Int32,
) -> LineReader {
  { input, line_end, max_read: start, }
}

///|
fn LineReader::mark(self : LineReader, end : Int32) -> Unit {
  let clamped = if end <= self.line_end { end } else { self.line_end }
  if clamped > self.max_read {
    self.max_read = clamped
  }
}

///|
/// Peek the character at `pos` within the line, recording the read.
fn LineReader::peek(self : LineReader, pos : Int32) -> Char? {
  if pos >= self.line_end {
    self.mark(self.line_end)
    None
  } else {
    let next = next_char_offset(self.input, pos)
    self.mark(next)
    char_at(self.input, pos)
  }
}

///|
/// Check whether `self.input[pos:self.line_end]` starts with ASCII `prefix`,
/// recording the furthest offset compared.
fn LineReader::has_prefix(
  self : LineReader,
  pos : Int32,
  prefix : String,
) -> Bool {
  let plen = prefix.length()
  let mut i = 0
  while i < plen {
    match self.peek(pos + i) {
      Some(ch) if ch == prefix.get_char(i).unwrap() => i += 1
      _ => return false
    }
  }
  true
}

///|
/// Count consecutive occurrences of ASCII `target` starting at `pos` (up to
/// `limit` when `limit > 0`), recording the terminating character read.
fn LineReader::count_char(
  self : LineReader,
  pos : Int32,
  target : Char,
  limit~ : Int32 = 0,
) -> Int32 {
  let mut n = 0
  while limit == 0 || n < limit {
    match self.peek(pos + n) {
      Some(ch) if ch == target => n += 1
      _ => break
    }
  }
  n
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
/// Classify an HTML block opening at `pos` through `reader`, recording every
/// character inspected automatically in `reader.max_read`.
fn classify_html_block_opening_at(
  reader : LineReader,
  pos : Int32,
) -> HtmlBlockKind? {
  guard reader.peek(pos) is Some('<') else { return None }
  if reader.has_prefix(pos, "<!--") {
    reader.mark(reader.line_end)
    return Some(Until("-->"))
  }
  if reader.has_prefix(pos, "<?") {
    reader.mark(reader.line_end)
    return Some(Until("?>"))
  }
  if reader.has_prefix(pos, "<![CDATA[") {
    reader.mark(reader.line_end)
    return Some(Until("]]>"))
  }
  if reader.has_prefix(pos, "<!") {
    return match reader.peek(pos + 2) {
      Some(ch) if is_ascii_letter(ch) => {
        reader.mark(reader.line_end)
        Some(Until(">"))
      }
      _ => None
    }
  }
  let is_close = reader.peek(pos + 1) is Some('/')
  let name_start = if is_close { pos + 2 } else { pos + 1 }
  guard reader.peek(name_start).map_or(false, is_ascii_letter) else {
    return None
  }
  let mut tag_end = name_start + 1
  let follow = while true {
    match reader.peek(tag_end) {
      Some(ch) if is_html_name_char(ch) => tag_end += 1
      other => break other
    }
  } nobreak {
    None
  }
  let valid_follow = match follow {
    None | Some(' ' | '\t' | '/' | '>') => true
    _ => false
  }
  guard valid_follow else { return None }
  let tag = reader.input[name_start:tag_end].to_owned()
  if !is_close && is_type1_tag_name(tag) {
    reader.mark(reader.line_end)
    return Some(Type1("</" + tag.to_lower() + ">"))
  }
  if is_type6_tag_name(tag) {
    reader.mark(reader.line_end)
    return Some(Type6)
  }
  reader.mark(reader.line_end)
  if line_is_complete_type7_html_tag(reader.input[pos:reader.line_end]) {
    Some(Type7)
  } else {
    None
  }
}

///|
fn classify_html_block_opening(line : StringView) -> HtmlBlockKind? {
  let trimmed = line.trim_start()
  let start = trimmed.start_offset()
  let reader = LineReader::new(trimmed.data(), start, start + trimmed.length())
  classify_html_block_opening_at(reader, start)
}

///|
/// Check whether `reader` has a thematic break starting at `pos`.
fn check_thematic_break(reader : LineReader, pos : Int32) -> Bool {
  let marker = match reader.peek(pos) {
    Some('-' | '_' | '*' as ch) => ch
    _ => return false
  }
  let mut count = 1
  let mut i = pos + 1
  while i < reader.line_end {
    match reader.peek(i) {
      Some(ch) if ch == marker => count += 1
      Some(' ' | '\t') => ()
      _ => return false
    }
    i = next_char_offset(reader.input, i)
  }
  count >= 3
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
fn find_backtick_in_line(reader : LineReader, start : Int32) -> Int32? {
  let mut i = start
  while i < reader.line_end {
    match reader.peek(i) {
      Some('`') => return Some(i)
      None => break
      _ => i = next_char_offset(reader.input, i)
    }
  }
  None
}

///|
priv enum FenceAttempt {
  Opened(MarkdownLexMode)
  InlineBackticks(len~ : Int32)
  NotAFence
}

///|
fn try_emit_code_fence_line(
  reader : LineReader,
  line_start : Int32,
  pos : Int32,
  break_end : Int32,
  fence_character : Char,
  quoted : Bool,
  emit_padding : () -> Unit,
  emit : @loom.LexEmitter[Token],
) -> FenceAttempt {
  let n = reader.count_char(pos, fence_character)
  if n < 3 {
    return NotAFence
  }
  emit_padding()
  if fence_character == '`' && find_backtick_in_line(reader, pos + n) is Some(_) {
    emit.token(Backtick, len=n)
    return InlineBackticks(len=n)
  }
  reader.mark(reader.line_end)
  let info : StringView = reader.input[pos + n:reader.line_end]
  let mode = opening_fence_mode(
    reader.input,
    line_start,
    pos,
    n,
    fence_character,
    quoted,
  )
  emit.token(CodeFenceOpen(n, detach_lexeme(info)), len=reader.line_end - pos)
  emit_newline_if_present(emit, reader.line_end, break_end)
  Opened(mode)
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
/// Lex from `LineStart` as a single chunk: parse the line's prefix once through
/// `LineReader` (automatically recording `max_read`), then emit inline tokens
/// until `cur >= reader.max_read` (switching to resumable `Inline`) or until
/// line end (switching to `LineStart`).
fn lex_line_start_chunk(
  input : String,
  line_start : Int32,
  emit : @loom.LexEmitter[Token],
) -> MarkdownLexMode {
  let line_end = find_line_end(input, line_start)
  let break_end = line_end_including_break(input, line_end)
  let reader = LineReader::new(input, line_start, line_end)
  let mut cur = line_start
  let mut state = AtLineStart
  // Memoize the most recent failed thematic-break scan on this line so
  // repeated identical markers (e.g. 1024 `- ` markers) stay O(N).
  let mut non_tb_char : Char = '\u{0}'
  let mut non_tb_stop : Int32 = -1
  let check_tb = fn(pos : Int32) -> Bool {
    match reader.peek(pos) {
      Some(ch) if ch == non_tb_char && pos < non_tb_stop => {
        reader.mark(non_tb_stop)
        false
      }
      Some('-' | '_' | '*' as ch) => {
        let prev_max = reader.max_read
        reader.max_read = pos
        let is_tb = check_thematic_break(reader, pos)
        let extent = reader.max_read
        reader.mark(prev_max)
        if !is_tb {
          non_tb_char = ch
          non_tb_stop = extent
        }
        is_tb
      }
      _ => false
    }
  }
  while cur < line_end {
    let after_list = state is AfterListMarker
    let quoted = state is AfterBlockQuote
    let mut probe = cur
    if after_list {
      // Optional spaces/tabs before a nested block start are emitted as `Text`
      // only when a nested block start follows; otherwise they merge into the
      // following inline `Text` token.
      while reader.peek(probe) is Some(' ' | '\t') {
        probe += 1
      }
      if probe >= line_end {
        break
      }
    } else if reader.peek(cur) is Some(' ' | '\t') {
      let (indent_end, _) = leading_indent_end_offset_and_column(input, cur, 0)
      if indent_end >= line_end {
        reader.mark(line_end)
        emit.token(BlankLine, len=break_end - cur)
        return LineStart
      }
      ignore(reader.peek(indent_end))
      emit.token(
        Indentation(detach_lexeme(input[cur:indent_end])),
        len=indent_end - cur,
      )
      cur = indent_end
      continue
    }
    let emit_padding = fn() {
      if probe > cur {
        emit.token(Text(detach_lexeme(input[cur:probe])), len=probe - cur)
      }
    }
    match reader.peek(probe) {
      Some('-' | '_' | '*' | '+' as ch) => {
        if ch != '+' && check_tb(probe) {
          if after_list {
            break
          }
          emit.token(ThematicBreak, len=line_end - probe)
          if break_end > line_end {
            emit.token(BlankLine, len=break_end - line_end)
          }
          return LineStart
        }
        if ch == '_' {
          break
        }
        match reader.peek(probe + 1) {
          Some(' ' | '\t') => {
            emit_padding()
            emit.token(ListMarker, len=2)
            cur = probe + 2
            state = AfterListMarker
            continue
          }
          None => {
            emit_padding()
            emit.token(ListMarker, len=1)
            cur = line_end
            state = AfterListMarker
            break
          }
          Some(_) => break
        }
      }
      Some(ch) if is_decimal_digit(ch) => {
        let mut digits = 1
        while digits < 9 {
          match reader.peek(probe + digits) {
            Some(d) if is_decimal_digit(d) => digits += 1
            _ => break
          }
        }
        let delim_pos = probe + digits
        guard reader.peek(delim_pos) is Some('.' | ')') else { break }
        match reader.peek(delim_pos + 1) {
          Some(' ' | '\t') =>
            match
              ordered_list_marker_from_text(
                input[probe:delim_pos + 1].to_owned(),
              ) {
              Some(marker) => {
                let marker_len = digits + 2
                emit_padding()
                emit.token(OrderedListMarker(marker), len=marker_len)
                cur = probe + marker_len
                state = AfterListMarker
                continue
              }
              None => break
            }
          None if !after_list =>
            match
              ordered_list_marker_from_text(
                input[probe:delim_pos + 1].to_owned(),
              ) {
              Some(marker) => {
                emit_padding()
                emit.token(OrderedListMarker(marker), len=digits + 1)
                cur = line_end
                state = AfterListMarker
                break
              }
              None => break
            }
          _ => break
        }
      }
      Some('#') => {
        let n = reader.count_char(probe, '#', limit=6)
        match reader.peek(probe + n) {
          Some(' ' | '\t') => {
            emit_padding()
            emit.token(HeadingMarker(n), len=n + 1)
            cur = probe + n + 1
          }
          None => {
            emit_padding()
            emit.token(HeadingMarker(n), len=n)
            cur = line_end
          }
          Some(_) => ()
        }
        break
      }
      Some('>') => {
        let len = if reader.peek(probe + 1) is Some(' ' | '\t') { 2 } else { 1 }
        emit_padding()
        emit.token(BlockQuoteMarker, len~)
        cur = probe + len
        state = AfterBlockQuote
        continue
      }
      Some('`' | '~' as fence) =>
        match
          try_emit_code_fence_line(
            reader, line_start, probe, break_end, fence, quoted, emit_padding, emit,
          ) {
          Opened(mode) => return mode
          InlineBackticks(len~) => {
            cur = probe + len
            break
          }
          NotAFence => break
        }
      Some('<') =>
        match classify_html_block_opening_at(reader, probe) {
          Some(Type6) if after_list => {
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
          Some(kind) if !after_list =>
            return emit_html_block_open_line(
              input,
              probe,
              line_end,
              break_end,
              kind,
              emit,
              defer_type6_body=quoted,
            )
          _ => break
        }
      _ => break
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
  // Emit inline tokens until we have passed `reader.max_read`, so the
  // subsequent `Inline` step boundary is guaranteed not to have been read by
  // any prefix decision.
  while cur < line_end && (cur < reader.max_read || cur == line_start) {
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
