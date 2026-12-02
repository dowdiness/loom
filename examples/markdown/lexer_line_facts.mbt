///|
fn line_start_offset(input : String, pos : Int32) -> Int32 {
  for i = pos - 1 {
    match char_at(input, i) {
      Some('\r') | Some('\n') => break i + 1
      None => break 0
      _ => continue i - 1
    }
  } nobreak {
    0
  }
}

///|
priv struct LineFacts {
  line_start : Int32
  line_end : Int32
  prefix : SameLineListPrefix
  anchor : LineAnchor
}

///|
priv enum SameLineListPrefix {
  NoListItemPrefix
  ListItemPrefix(end~ : Int32)
}

///|
priv enum LineAnchor {
  Unanchored
  AnchoredAt(Int32)
}

///|
priv enum NestedBlockStart {
  Bullet(len~ : Int32)
  Ordered(OrderedListMarker, len~ : Int32)
  Heading(level~ : Int32, len~ : Int32)
  BlockQuote(len~ : Int32)
  CodeFence(Char)
  HtmlBlockType6
}

///|
fn scan_line_facts(
  input : String,
  line_start : Int32,
  line_end : Int32,
) -> LineFacts {
  let mut cursor = line_start
  let mut list_marker_count = 0
  while cursor < line_end {
    while cursor < line_end {
      match char_at(input, cursor) {
        Some(' ') | Some('\t') => cursor += 1
        _ => break
      }
    }
    if cursor >= line_end {
      break
    }
    match char_at(input, cursor) {
      // The space after `>` is optional, so `>+` still opens a list.
      Some('>') => cursor += 1
      Some('-') | Some('*') | Some('+') =>
        match char_at(input, cursor + 1) {
          Some(' ') | Some('\t') => {
            cursor += 2
            list_marker_count += 1
          }
          _ => break
        }
      Some(ch) if is_decimal_digit(ch) => {
        let digits = count_ordered_marker_digits(input, cursor)
        match char_at(input, cursor + digits) {
          Some('.') | Some(')') =>
            match char_at(input, cursor + digits + 1) {
              Some(' ') | Some('\t') => {
                cursor += digits + 2
                list_marker_count += 1
              }
              _ => break
            }
          _ => break
        }
      }
      _ => break
    }
  }
  let line_is_thematic_break = if list_marker_count == 0 {
    false
  } else {
    let (start, _) = leading_indent_end_offset_and_column(input, line_start, 0)
    let content_start = match input.get_char(start) {
      Some('-') | Some('*') | Some('+') =>
        match input.get_char(start + 1) {
          Some(' ') | Some('\t') => Some(start + 2)
          _ => None
        }
      Some(ch) if is_decimal_digit(ch) =>
        match ordered_list_marker_at(input, start) {
          Some(_) => Some(start + count_ordered_marker_digits(input, start) + 2)
          None => None
        }
      _ => None
    }
    match content_start {
      Some(content_start) =>
        is_valid_thematic_break_markers(input[content_start:line_end])
      None => false
    }
  }
  {
    line_start,
    line_end,
    prefix: if list_marker_count == 0 || line_is_thematic_break {
      NoListItemPrefix
    } else {
      ListItemPrefix(end=cursor)
    },
    anchor: line_anchor(input, cursor, line_end),
  }
}

///|
fn line_anchor(
  input : String,
  prefix_end : Int32,
  line_end : Int32,
) -> LineAnchor {
  guard prefix_end < line_end else { return Unanchored }
  match input.get_char(prefix_end) {
    Some('<' | '`' | '~') => Unanchored
    Some('-' | '*' | '+' | '_' | '#' | '0'..<='9') => {
      let mut pos = prefix_end + 1
      while pos < line_end {
        match input.get_char(pos) {
          Some(
            ' '
            | '\t'
            | '-'
            | '*'
            | '+'
            | '_'
            | '#'
            | '>'
            | '<'
            | '`'
            | '~'
            | '.'
            | ')'
            | '0'..<='9',
          ) => pos = @core.next_char_offset(input, pos)
          _ => return AnchoredAt(pos)
        }
      }
      Unanchored
    }
    _ => AnchoredAt(prefix_end)
  }
}

///|
priv struct LineFactsCache {
  mut source : String
  mut facts : LineFacts?
}

///|
fn LineFactsCache::LineFactsCache() -> LineFactsCache {
  { source: "", facts: None, }
}

///|
fn LineFactsCache::clear(self : LineFactsCache) -> Unit {
  self.facts = None
}

///|
fn LineFactsCache::facts_at(
  self : LineFactsCache,
  input : String,
  pos : Int32,
) -> LineFacts {
  match self.facts {
    Some(facts) if physical_equal(self.source, input) &&
      facts.line_start <= pos &&
      pos <= facts.line_end => facts
    _ => {
      let line_start = line_start_offset(input, pos)
      let line_end = find_line_end(input, pos)
      let facts = scan_line_facts(input, line_start, line_end)
      self.source = input
      self.facts = Some(facts)
      facts
    }
  }
}

///|
fn LineFacts::inline_mode_at(self : LineFacts, pos : Int32) -> MarkdownLexMode {
  match self.anchor {
    AnchoredAt(anchor) if pos > anchor => InlineAfterLineAnchor
    AnchoredAt(_) | Unanchored => Inline
  }
}

///|
fn LineFacts::nested_block_start(
  self : LineFacts,
  input : String,
  pos : Int32,
) -> NestedBlockStart? {
  match self.prefix {
    ListItemPrefix(end~) if pos <= end =>
      parse_nested_block_start(input, pos, self.line_end)
    ListItemPrefix(_) | NoListItemPrefix => None
  }
}

///|
fn parse_nested_block_start(
  input : String,
  pos : Int32,
  line_end : Int32,
) -> NestedBlockStart? {
  match input.get_char(pos) {
    Some('-' | '*' | '+') =>
      match input.get_char(pos + 1) {
        Some(' ' | '\t') if !is_valid_thematic_break_markers(
            input[pos:line_end],
          ) => Some(Bullet(len=2))
        // A lone marker at the line end is an empty nested item.
        Some('\r' | '\n') | None if !is_valid_thematic_break_markers(
            input[pos:line_end],
          ) => Some(Bullet(len=1))
        _ => None
      }
    Some(ch) if is_decimal_digit(ch) =>
      ordered_list_marker_at(input, pos).map(marker => {
        Ordered(marker, len=count_ordered_marker_digits(input, pos) + 2)
      })
    Some('#') => {
      let level = count_hashes(input, pos)
      match input.get_char(pos + level) {
        Some(' ' | '\t') => Some(Heading(level~, len=level + 1))
        Some('\r' | '\n') | None => Some(Heading(level~, len=level))
        _ => None
      }
    }
    Some('>') =>
      match input.get_char(pos + 1) {
        Some(' ' | '\t') => Some(BlockQuote(len=2))
        _ => Some(BlockQuote(len=1))
      }
    Some('`' | '~' as fence) if count_fence_characters(input, pos, fence) >= 3 =>
      Some(CodeFence(fence))
    Some('<') if classify_html_block_opening(input[pos:line_end]) is Some(Type6) =>
      Some(HtmlBlockType6)
    _ => None
  }
}
