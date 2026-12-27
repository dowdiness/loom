///|
fn is_decimal_digit_cu(cu : Int32) -> Bool {
  cu >= '0' && cu <= '9'
}

///|
fn is_ascii_letter_cu(cu : Int32) -> Bool {
  (cu >= 'A' && cu <= 'Z') || (cu >= 'a' && cu <= 'z')
}

///|
fn is_html_name_cu(cu : Int32) -> Bool {
  is_ascii_letter_cu(cu) || is_decimal_digit_cu(cu) || cu == '-'
}

///|
fn is_space_or_tab(cu : Int32) -> Bool {
  cu == ' ' || cu == '\t'
}

///|
fn is_eol(cu : Int32) -> Bool {
  cu < 0 || cu == '\r' || cu == '\n'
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
fn cursor_detach_text(
  cur : @loom.LexCursor,
  start : Int32,
  end : Int32,
) -> String {
  detach_owned_lexeme(cur.text(start, end))
}

///|
fn cursor_line_end(cur : @loom.LexCursor, start : Int32) -> Int32 {
  let mut i = start
  while !is_eol(cur.at(i)) {
    i += 1
  }
  i
}

///|
fn cursor_break_end(cur : @loom.LexCursor, line_end : Int32) -> Int32 {
  let cu = cur.at(line_end)
  if cu == '\r' {
    if cur.at(line_end + 1) == '\n' {
      line_end + 2
    } else {
      line_end + 1
    }
  } else if cu == '\n' {
    line_end + 1
  } else {
    line_end
  }
}

///|
fn cursor_count_cu(
  cur : @loom.LexCursor,
  pos : Int32,
  target : Int32,
  limit~ : Int32 = 0,
) -> Int32 {
  let mut n = 0
  while limit == 0 || n < limit {
    if cur.at(pos + n) == target {
      n += 1
    } else {
      break
    }
  }
  n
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
fn line_is_complete_type7_html_tag(line : StringView) -> Bool {
  match @inline_angle.classify_inline_html_at(line, 0) {
    Some({ kind: InlineHtmlAngle, end, }) => line[end:].trim().is_empty()
    _ => false
  }
}

///|
pub(all) enum HtmlBlockKind {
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
  line =~ re"(?i:</(?:script|pre|style|textarea)>)"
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
pub fn HtmlBlockKind::interrupts_paragraph(self : HtmlBlockKind) -> Bool {
  match self {
    Type7 => false
    Type1(_) | Until(_) | Type6 => true
  }
}

///|
/// Classify an HTML block opening at `pos` through `cur`, recording every
/// character inspected automatically in `cur.max_read()`.
fn classify_html_block_opening_at(
  cur : @loom.LexCursor,
  pos : Int32,
) -> (HtmlBlockKind, Int32, String?)? {
  guard cur.at(pos) == '<' else { return None }
  let second = cur.at(pos + 1)
  if second == '!' {
    if cur.range_equals(pos, pos + 4, "<!--") {
      let line_end = cursor_line_end(cur, pos + 4)
      return Some((Until("-->"), line_end, None))
    }
    if cur.range_equals(pos, pos + 9, "<![CDATA[") {
      let line_end = cursor_line_end(cur, pos + 9)
      return Some((Until("]]>"), line_end, None))
    }
    if is_ascii_letter_cu(cur.at(pos + 2)) {
      let line_end = cursor_line_end(cur, pos + 3)
      return Some((Until(">"), line_end, None))
    }
    return None
  }
  if second == '?' {
    let line_end = cursor_line_end(cur, pos + 2)
    return Some((Until("?>"), line_end, None))
  }
  let is_close = cur.at(pos + 1) == '/'
  let name_start = if is_close { pos + 2 } else { pos + 1 }
  guard is_ascii_letter_cu(cur.at(name_start)) else { return None }
  let mut tag_end = name_start + 1
  let follow = while true {
    let cu = cur.at(tag_end)
    if is_html_name_cu(cu) {
      tag_end += 1
    } else {
      break cu
    }
  } nobreak {
    -1
  }
  let valid_follow = is_eol(follow) ||
    is_space_or_tab(follow) ||
    follow == '/' ||
    follow == '>'
  guard valid_follow else { return None }
  let tag = cur.text(name_start, tag_end)
  if !is_close && is_type1_tag_name(tag) {
    let line_end = cursor_line_end(cur, tag_end)
    return Some((Type1("</" + tag.to_lower() + ">"), line_end, None))
  }
  if is_type6_tag_name(tag) {
    let line_end = cursor_line_end(cur, tag_end)
    return Some((Type6, line_end, None))
  }
  let line_end = cursor_line_end(cur, tag_end)
  let line = cur.text(pos, line_end)
  if line_is_complete_type7_html_tag(line[:]) {
    Some((Type7, line_end, Some(line)))
  } else {
    None
  }
}

///|
pub fn classify_html_block_opening(line : StringView) -> HtmlBlockKind? {
  let trimmed = line.trim_start()
  let cur = @loom.LexCursor(trimmed.to_owned())
  match classify_html_block_opening_at(cur, 0) {
    Some((kind, _, _)) => Some(kind)
    None => None
  }
}

///|
/// Check whether `cur` has a thematic break starting at `pos`.
/// Returns `(true, line_end)` if valid, or `(false, stop_pos)` where
/// `stop_pos` is the furthest offset inspected.
fn check_thematic_break(cur : @loom.LexCursor, pos : Int32) -> (Bool, Int32) {
  let marker = cur.at(pos)
  guard marker == '-' || marker == '_' || marker == '*' else {
    return (false, pos + 1)
  }
  let mut count = 1
  let mut i = pos + 1
  while true {
    let cu = cur.at(i)
    if is_eol(cu) {
      return (count >= 3, i)
    }
    if cu == marker {
      count += 1
      i += 1
    } else if is_space_or_tab(cu) {
      i += 1
    } else {
      let step = cur.next_cu_len(i)
      return (false, i + step)
    }
  }
  (false, i)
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
  emit : @loom.LexEmitter[@token.Token],
  line_end : Int32,
  break_end : Int32,
) -> Unit {
  if break_end > line_end {
    emit.token(Newline, len=break_end - line_end)
  }
}

///|
fn emit_html_block_open_line(
  cur : @loom.LexCursor,
  pos : Int32,
  line_end : Int32,
  cached_line : String?,
  kind : HtmlBlockKind,
  emit : @loom.LexEmitter[@token.Token],
  defer_type6_body~ : Bool = false,
) -> MarkdownLexMode {
  let break_end = cursor_break_end(cur, line_end)
  let line = match cached_line {
    Some(s) => s
    None => cur.text(pos, line_end)
  }
  emit.token(HtmlBlockOpen(detach_owned_lexeme(line)), len=line_end - pos)
  emit_newline_if_present(emit, line_end, break_end)
  html_block_next_line_mode(line[:], kind, defer_type6_body)
}

///|
/// Scan from `start` to EOL looking for a backtick.
/// Returns `Some(offset)` on the first backtick, or `None` alongside `line_end`.
fn find_backtick_or_line_end(
  cur : @loom.LexCursor,
  start : Int32,
) -> (Bool, Int32) {
  let mut i = start
  while true {
    let cu = cur.at(i)
    if is_eol(cu) {
      return (false, i)
    }
    if cu == '`' {
      return (true, i)
    }
    i += cur.next_cu_len(i)
  }
  (false, i)
}

///|
priv enum FenceAttempt {
  Opened(MarkdownLexMode)
  InlineBackticks(len~ : Int32)
  NotAFence
}

///|
#locals(emit_padding)
fn try_emit_code_fence_line(
  cur : @loom.LexCursor,
  pos : Int32,
  opening_indent : Int32,
  fence_character : Char,
  quoted : Bool,
  quote_indents : Array[Int32],
  outer_levels : ReadOnlyArray[ListContextLevel],
  emit_padding : () -> Unit,
  emit : @loom.LexEmitter[@token.Token],
) -> FenceAttempt {
  let target = fence_character.to_int()
  let n = cursor_count_cu(cur, pos, target)
  if n < 3 {
    return NotAFence
  }
  emit_padding()
  let line_end = if fence_character == '`' {
    let (has_backtick, end_pos) = find_backtick_or_line_end(cur, pos + n)
    if has_backtick {
      emit.token(Backtick, len=n)
      return InlineBackticks(len=n)
    }
    end_pos
  } else {
    cursor_line_end(cur, pos + n)
  }
  let break_end = cursor_break_end(cur, line_end)
  let mode : MarkdownLexMode = if quoted {
    QuotedCodeBlock(
      fence_len=n,
      fence_char=fence_character,
      opening_indent~,
      quote_indents=ReadOnlyArray::from_array(quote_indents),
      outer_levels~,
    )
  } else {
    CodeBlock(
      fence_len=n,
      fence_char=fence_character,
      opening_indent~,
      outer_levels~,
    )
  }
  emit.token(
    CodeFenceOpen(n, cursor_detach_text(cur, pos + n, line_end)),
    len=line_end - pos,
  )
  emit_newline_if_present(emit, line_end, break_end)
  Opened(mode)
}

///|
fn is_inline_special_cu(cu : Int32) -> Bool {
  match cu {
    '*' | '_' | '`' | '[' | ']' | '(' | ')' | '<' | '>' | '\r' | '\n' | '\\' =>
      true
    _ => false
  }
}

///|
/// Emit one pure inline token at `pos` (strictly before a line break / EOF)
/// and return the next offset.
fn emit_inline_token(
  cur : @loom.LexCursor,
  pos : Int32,
  emit : @loom.LexEmitter[@token.Token],
) -> Int32 {
  let cu = cur.at(pos)
  match cu {
    '*' => {
      emit.token(Star, len=1)
      pos + 1
    }
    '_' => {
      emit.token(Underscore, len=1)
      pos + 1
    }
    '`' => {
      let n = cursor_count_cu(cur, pos, '`')
      emit.token(Backtick, len=n)
      pos + n
    }
    '[' => {
      emit.token(LeftBracket, len=1)
      pos + 1
    }
    ']' => {
      emit.token(RightBracket, len=1)
      pos + 1
    }
    '(' => {
      emit.token(LeftParen, len=1)
      pos + 1
    }
    ')' => {
      emit.token(RightParen, len=1)
      pos + 1
    }
    '<' => {
      emit.token(Text("<"), len=1)
      pos + 1
    }
    '>' => {
      emit.token(Text(">"), len=1)
      pos + 1
    }
    _ => {
      // Matches `^(?:(?:[^*_`\[\]()<>\r\n\\]|\\[^`>\r\n])+\\?|\\)`
      let mut i = pos
      while true {
        let c = cur.at(i)
        if c < 0 {
          break
        }
        if c == '\\' {
          let next = cur.at(i + 1)
          if next < 0 ||
            next == '`' ||
            next == '>' ||
            next == '\r' ||
            next == '\n' {
            i += 1
            break
          }
          i += 1 + cur.next_cu_len(i + 1)
        } else if is_inline_special_cu(c) {
          break
        } else {
          i += cur.next_cu_len(i)
        }
      }
      if i == pos {
        i = pos + cur.next_cu_len(pos)
      }
      emit.token(Text(cursor_detach_text(cur, pos, i)), len=i - pos)
      i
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
/// Lex from `LineStart` / `LineStartInList` as a single chunk: parse the line's
/// prefix once through `LexCursor` (automatically recording `max_read`), then
/// emit inline tokens until `pos >= cur.max_read()` (switching to resumable
/// `Inline` / `InlineInList`) or until line end.
fn lex_line_start_chunk(
  cur : @loom.LexCursor,
  prev_levels : ReadOnlyArray[ListContextLevel],
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  let mut pos : Int32 = 0
  let mut col : Int32 = 0
  let mut quote_content_col : Int32 = 0
  let mut state = AtLineStart
  // Forward quote/list context tracking (replaces backward source walking).
  let mut depth : Int32 = 0
  let mut matching_old = !prev_levels.is_empty()
  let mut current_quote_indent : Int32 = 0
  let mut had_indent_at_depth = false
  let mut any_list_on_line = false
  let mut has_pending_list = false
  let mut pending_marker_end_col : Int32 = 0
  let mut owned_indent : Int32 = 0
  let quote_indents : Array[Int32] = []
  let depth_list_indents : Array[Int32] = []
  let committed_levels : Array[ListContextLevel] = []

  // Memoize the most recent failed thematic-break scan on this line so
  // repeated identical markers (e.g. 1024 `- ` markers) stay O(N).
  let mut non_tb_cu : Int32 = 0
  let mut non_tb_stop : Int32 = -1
  fn check_tb(p : Int32) -> (Bool, Int32) {
    let cu = cur.at(p)
    if cu == non_tb_cu && p < non_tb_stop {
      return (false, non_tb_stop)
    }
    if cu == '-' || cu == '_' || cu == '*' {
      let (is_tb, stop_pos) = check_thematic_break(cur, p)
      if !is_tb {
        non_tb_cu = cu
        non_tb_stop = stop_pos
      }
      (is_tb, stop_pos)
    } else {
      (false, p)
    }
  }

  fn finalize_pending_list(content_col : Int32, at_eol : Bool) -> Unit {
    if has_pending_list {
      let content_indent = if at_eol {
        pending_marker_end_col + 1
      } else {
        let padding = content_col - pending_marker_end_col
        if padding == 0 || padding > 4 {
          pending_marker_end_col + 1
        } else {
          content_col
        }
      }
      let required = content_indent - quote_content_col
      depth_list_indents.push(required)
      owned_indent = required
      any_list_on_line = true
      has_pending_list = false
    }
  }

  fn finalize_next_levels(
    is_blank_at_depth : Bool,
  ) -> ReadOnlyArray[ListContextLevel] {
    if !any_list_on_line && prev_levels.is_empty() {
      return empty_list_levels
    }
    if !any_list_on_line &&
      matching_old &&
      (is_blank_at_depth || had_indent_at_depth) &&
      depth + 1 == prev_levels.length() {
      return prev_levels
    }
    let last_list_indents = if !depth_list_indents.is_empty() {
      ReadOnlyArray::from_array(depth_list_indents)
    } else if (is_blank_at_depth || had_indent_at_depth) &&
      matching_old &&
      depth < prev_levels.length() {
      prev_levels[depth].list_indents
    } else {
      empty_indents
    }
    committed_levels.push({
      quote_indent: current_quote_indent,
      list_indents: last_list_indents,
    })
    trim_list_levels(committed_levels)
  }

  while !is_eol(cur.at(pos)) {
    let after_list = state is AfterListMarker
    let quoted = state is AfterBlockQuote
    let mut probe = pos
    let mut probe_col = col
    let next_cu = if after_list {
      // Optional spaces/tabs before a nested block start are emitted as `Text`
      // only when a nested block start follows; otherwise they merge into the
      // following inline `Text` token.
      let (p_end, p_col) = cursor_leading_indent(cur, probe, probe_col)
      probe = p_end
      probe_col = p_col
      let ch = cur.at(probe)
      let at_eol = is_eol(ch)
      finalize_pending_list(probe_col, at_eol)
      if at_eol {
        break
      }
      ch
    } else {
      let cu = cur.at(pos)
      if is_space_or_tab(cu) {
        let (indent_end, indent_col) = cursor_leading_indent(cur, pos, col)
        let after_indent_cu = cur.at(indent_end)
        if is_eol(after_indent_cu) {
          let break_end = cursor_break_end(cur, indent_end)
          emit.token(BlankLine, len=break_end - pos)
          return line_start_mode(finalize_next_levels(true))
        }
        emit.token(
          Indentation(cursor_detach_text(cur, pos, indent_end)),
          len=indent_end - pos,
        )
        pos = indent_end
        col = indent_col
        had_indent_at_depth = col > quote_content_col
        continue
      }
      cu
    }
    fn emit_padding() -> Unit {
      if probe > pos {
        emit.token(Text(cursor_detach_text(cur, pos, probe)), len=probe - pos)
      }
    }
    match next_cu {
      '-' | '_' | '*' | '+' => {
        if next_cu != '+' {
          let (is_tb, tb_line_end) = check_tb(probe)
          if is_tb {
            if after_list {
              break
            }
            let break_end = cursor_break_end(cur, tb_line_end)
            emit.token(ThematicBreak, len=tb_line_end - probe)
            if break_end > tb_line_end {
              emit.token(BlankLine, len=break_end - tb_line_end)
            }
            return line_start_mode(finalize_next_levels(false))
          }
        }
        if next_cu == '_' {
          break
        }
        let after_marker = cur.at(probe + 1)
        if is_space_or_tab(after_marker) {
          emit_padding()
          emit.token(ListMarker, len=2)
          pending_marker_end_col = probe_col + 1
          has_pending_list = true
          col = if after_marker == '\t' {
            @line_metrics.next_tab_stop(pending_marker_end_col)
          } else {
            pending_marker_end_col + 1
          }
          pos = probe + 2
          state = AfterListMarker
          continue
        } else if is_eol(after_marker) {
          emit_padding()
          emit.token(ListMarker, len=1)
          pending_marker_end_col = probe_col + 1
          has_pending_list = true
          finalize_pending_list(pending_marker_end_col, true)
          col = pending_marker_end_col
          pos = probe + 1
          state = AfterListMarker
          break
        } else {
          break
        }
      }
      cu if is_decimal_digit_cu(cu) => {
        let mut digits = 1
        while digits < 9 && is_decimal_digit_cu(cur.at(probe + digits)) {
          digits += 1
        }
        let delim_pos = probe + digits
        let delim_cu = cur.at(delim_pos)
        guard delim_cu == '.' || delim_cu == ')' else { break }
        let after_delim = cur.at(delim_pos + 1)
        if is_space_or_tab(after_delim) {
          match
            @token.OrderedListMarker::from_text(cur.text(probe, delim_pos + 1)) {
            Some(marker) => {
              let marker_len = digits + 2
              emit_padding()
              emit.token(OrderedListMarker(marker), len=marker_len)
              pending_marker_end_col = probe_col + digits + 1
              has_pending_list = true
              col = if after_delim == '\t' {
                @line_metrics.next_tab_stop(pending_marker_end_col)
              } else {
                pending_marker_end_col + 1
              }
              pos = probe + marker_len
              state = AfterListMarker
              continue
            }
            None => break
          }
        } else if is_eol(after_delim) && !after_list {
          match
            @token.OrderedListMarker::from_text(cur.text(probe, delim_pos + 1)) {
            Some(marker) => {
              emit_padding()
              emit.token(OrderedListMarker(marker), len=digits + 1)
              pending_marker_end_col = probe_col + digits + 1
              has_pending_list = true
              finalize_pending_list(pending_marker_end_col, true)
              col = pending_marker_end_col
              pos = delim_pos + 1
              state = AfterListMarker
              break
            }
            None => break
          }
        } else {
          break
        }
      }
      '#' => {
        let n = cursor_count_cu(cur, probe, '#', limit=6)
        let after_hash = cur.at(probe + n)
        if is_space_or_tab(after_hash) {
          emit_padding()
          emit.token(HeadingMarker(n), len=n + 1)
          pos = probe + n + 1
        } else if is_eol(after_hash) {
          emit_padding()
          emit.token(HeadingMarker(n), len=n)
          pos = probe + n
        }
        break
      }
      '>' => {
        let marker_indent = probe_col - quote_content_col
        let req = if owned_indent > 0 {
          owned_indent
        } else if marker_indent > 0 &&
          matching_old &&
          depth < prev_levels.length() {
          find_owned_list_indent(prev_levels[depth].list_indents, marker_indent)
        } else {
          0
        }
        // Commit the current depth's list context before entering depth + 1.
        let level_lists = if !depth_list_indents.is_empty() {
          ReadOnlyArray::from_array(depth_list_indents)
        } else if marker_indent > 0 &&
          matching_old &&
          depth < prev_levels.length() {
          prev_levels[depth].list_indents
        } else {
          empty_indents
        }
        committed_levels.push({
          quote_indent: current_quote_indent,
          list_indents: level_lists,
        })
        depth_list_indents.clear()
        quote_indents.push(req)
        matching_old = matching_old &&
          depth + 1 < prev_levels.length() &&
          marker_indent >= prev_levels[depth + 1].quote_indent &&
          marker_indent <= prev_levels[depth + 1].quote_indent + 3
        current_quote_indent = req
        depth += 1
        owned_indent = 0
        had_indent_at_depth = false

        let pad = cur.at(probe + 1)
        let len = if is_space_or_tab(pad) { 2 } else { 1 }
        emit_padding()
        emit.token(BlockQuoteMarker, len~)
        let after_gt_col = probe_col + 1
        quote_content_col = after_gt_col
        col = after_gt_col
        if pad == ' ' {
          quote_content_col += 1
          col += 1
        } else if pad == '\t' {
          quote_content_col += 1
          col = @line_metrics.next_tab_stop(after_gt_col)
        }
        pos = probe + len
        state = AfterBlockQuote
        continue
      }
      '`' | '~' => {
        let fence = if next_cu == '`' { '`' } else { '~' }
        match
          try_emit_code_fence_line(
            cur,
            probe,
            probe_col,
            fence,
            quoted,
            quote_indents,
            finalize_next_levels(false),
            emit_padding,
            emit,
          ) {
          Opened(mode) => return mode
          InlineBackticks(len~) => {
            pos = probe + len
            break
          }
          NotAFence => break
        }
      }
      '<' =>
        match classify_html_block_opening_at(cur, probe) {
          Some((Type6 | Type7 as kind, line_end, cached_line)) if after_list => {
            emit_padding()
            return emit_html_block_open_line(
              cur,
              probe,
              line_end,
              cached_line,
              kind,
              emit,
              defer_type6_body=true,
            )
          }
          Some((kind, line_end, cached_line)) if !after_list =>
            return emit_html_block_open_line(
              cur,
              probe,
              line_end,
              cached_line,
              kind,
              emit,
              defer_type6_body=quoted,
            )
          _ => break
        }
      _ => break
    }
  }
  // Empty line or trailing empty after BlockQuoteMarker / ListMarker.
  if is_eol(cur.at(pos)) {
    let break_end = cursor_break_end(cur, pos)
    if break_end > pos {
      match state {
        AtLineStart | AfterBlockQuote =>
          emit.token(BlankLine, len=break_end - pos)
        AfterListMarker => emit.token(Newline, len=break_end - pos)
      }
    }
    return line_start_mode(
      finalize_next_levels(state is (AtLineStart | AfterBlockQuote)),
    )
  }
  let next_levels = finalize_next_levels(false)
  // Emit inline tokens until we have passed `cur.max_read()`, so the
  // subsequent `Inline` step boundary is guaranteed not to have been read by
  // any prefix decision.
  while (pos + 1 < cur.max_read() || pos == 0) && !is_eol(cur.at(pos)) {
    pos = emit_inline_token(cur, pos, emit)
  }
  if !is_eol(cur.at(pos)) {
    inline_mode(next_levels)
  } else {
    let break_end = cursor_break_end(cur, pos)
    emit_newline_if_present(emit, pos, break_end)
    line_start_mode(next_levels)
  }
}

///|
fn lex_inline_chunk(
  cur : @loom.LexCursor,
  mode : MarkdownLexMode,
  levels : ReadOnlyArray[ListContextLevel],
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  let cu = cur.at(0)
  if cu == '\r' {
    let len = if cur.at(1) == '\n' { 2 } else { 1 }
    emit.token(Newline, len~)
    line_start_mode(levels)
  } else if cu == '\n' {
    emit.token(Newline, len=1)
    line_start_mode(levels)
  } else {
    ignore(emit_inline_token(cur, 0, emit))
    mode
  }
}

///|
fn code_fence_close_end(
  cur : @loom.LexCursor,
  fence_start : Int32,
  fence_len : Int32,
  fence_character : Char,
) -> Int32? {
  let target = fence_character.to_int()
  let n = cursor_count_cu(cur, fence_start, target)
  if n < fence_len {
    return None
  }
  let mut after = fence_start + n
  while true {
    let cu = cur.at(after)
    if is_eol(cu) {
      break
    } else if is_space_or_tab(cu) {
      after += 1
    } else {
      return None
    }
  }
  Some(cursor_break_end(cur, after))
}

///|
fn lex_code_block_body_line(
  cur : @loom.LexCursor,
  pos : Int32,
  fence_len : Int32,
  fence_character : Char,
  opening_indent : Int32,
  outer_levels : ReadOnlyArray[ListContextLevel],
  mode : MarkdownLexMode,
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  let max_leading_spaces = code_block_max_leading_spaces(opening_indent)
  let mut fence_start = pos
  let mut leading_spaces = 0
  while leading_spaces < max_leading_spaces && cur.at(fence_start) == ' ' {
    fence_start += 1
    leading_spaces += 1
  }
  let target = fence_character.to_int()
  if cur.at(fence_start) == target {
    match code_fence_close_end(cur, fence_start, fence_len, fence_character) {
      Some(fence_end) => {
        emit.token(CodeFenceClose, len=fence_end - pos)
        return if pos > 0 || leading_spaces > 0 {
          line_start_mode(outer_levels)
        } else {
          LineStart
        }
      }
      None => ()
    }
  }
  let line_end = cursor_line_end(cur, fence_start)
  let break_end = cursor_break_end(cur, line_end)
  if line_end > pos {
    emit.token(
      CodeText(cursor_detach_text(cur, pos, line_end)),
      len=line_end - pos,
    )
  }
  emit_newline_if_present(emit, line_end, break_end)
  mode
}

///|
fn lex_quoted_code_block_chunk(
  cur : @loom.LexCursor,
  fence_len : Int32,
  fence_character : Char,
  opening_indent : Int32,
  mode : MarkdownLexMode,
  quote_indents : ReadOnlyArray[Int32],
  outer_levels : ReadOnlyArray[ListContextLevel],
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  match quoted_code_prefix_end(cur, quote_indents) {
    None => lex_line_start_chunk(cur, outer_levels, emit)
    Some(prefix_end) => {
      // One token per marker, as on any other line: a marker may belong to
      // another container than the one before it.
      let mut pos = 0
      while pos < prefix_end {
        let (marker, _) = cursor_leading_indent(cur, pos, 0)
        if marker > pos {
          emit.token(
            Indentation(cursor_detach_text(cur, pos, marker)),
            len=marker - pos,
          )
        }
        let padded = marker + 1 < prefix_end &&
          is_space_or_tab(cur.at(marker + 1))
        let len = if padded { 2 } else { 1 }
        emit.token(BlockQuoteMarker, len~)
        pos = marker + len
      }
      lex_code_block_body_line(
        cur, pos, fence_len, fence_character, opening_indent, outer_levels, mode,
        emit,
      )
    }
  }
}

///|
fn lex_html_block_raw_chunk(
  cur : @loom.LexCursor,
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  let (non_ws, _) = cursor_leading_indent(cur, 0, 0)
  if is_eol(cur.at(non_ws)) {
    let break_end = cursor_break_end(cur, non_ws)
    if break_end > 0 {
      emit.token(BlankLine, len=break_end)
    }
    LineStart
  } else {
    let line_end = cursor_line_end(cur, non_ws)
    let break_end = cursor_break_end(cur, line_end)
    emit.token(HtmlText(cursor_detach_text(cur, 0, line_end)), len=line_end)
    emit_newline_if_present(emit, line_end, break_end)
    HtmlBlockRaw
  }
}

///|
fn lex_html_block_until_chunk(
  cur : @loom.LexCursor,
  delimiter : String,
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  let line_end = cursor_line_end(cur, 0)
  let break_end = cursor_break_end(cur, line_end)
  let closes = if line_end > 0 {
    let line = cur.text(0, line_end)
    let c = html_block_until_line_ends(line[:], delimiter)
    emit.token(HtmlText(detach_owned_lexeme(line)), len=line_end)
    c
  } else {
    false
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
  cur : @loom.LexCursor,
  mode : MarkdownLexMode,
  emit : @loom.LexEmitter[@token.Token],
) -> MarkdownLexMode {
  if cur.is_eof(0) {
    return mode
  }
  match mode {
    LineStart => lex_line_start_chunk(cur, empty_list_levels, emit)
    LineStartInList(levels) => lex_line_start_chunk(cur, levels, emit)
    Inline => lex_inline_chunk(cur, mode, empty_list_levels, emit)
    InlineInList(levels) => lex_inline_chunk(cur, mode, levels, emit)
    CodeBlock(fence_len~, fence_char~, opening_indent~, outer_levels~) =>
      lex_code_block_body_line(
        cur, 0, fence_len, fence_char, opening_indent, outer_levels, mode, emit,
      )
    QuotedCodeBlock(
      fence_len~,
      fence_char~,
      opening_indent~,
      quote_indents~,
      outer_levels~,
    ) =>
      lex_quoted_code_block_chunk(
        cur, fence_len, fence_char, opening_indent, mode, quote_indents, outer_levels,
        emit,
      )
    HtmlBlockRaw => lex_html_block_raw_chunk(cur, emit)
    HtmlBlockUntil(delimiter) =>
      lex_html_block_until_chunk(cur, delimiter, emit)
  }
}

///|
pub fn new() -> @loom.Lexer[@token.Token] {
  @loom.Lexer::Stateful(
    @loom.StatefulLexer::chunked(
      initial_mode=MarkdownLexMode::LineStart,
      step=lex_chunk,
      can_resume=fn(_) { true },
    ),
  )
}

///|
/// Tokenize a full Markdown source string.
pub fn tokenize(input : String) -> Array[@loom.TokenInfo[@token.Token]] {
  let result = new().lex(input, source_id=@diagnostic.SourceId("markdown"))
  let tokens = result.tokens().iter().collect()
  tokens.push(@loom.TokenInfo(@token.EOF, len=0))
  tokens
}
