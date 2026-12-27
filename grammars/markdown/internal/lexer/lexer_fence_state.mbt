///|
let empty_list_levels : ReadOnlyArray[ListContextLevel] = []

///|
let empty_indents : ReadOnlyArray[Int32] = []

///|
fn line_start_mode(levels : ReadOnlyArray[ListContextLevel]) -> MarkdownLexMode {
  if levels.is_empty() {
    LineStart
  } else {
    LineStartInList(levels)
  }
}

///|
fn inline_mode(levels : ReadOnlyArray[ListContextLevel]) -> MarkdownLexMode {
  if levels.is_empty() {
    Inline
  } else {
    InlineInList(levels)
  }
}

///|
fn find_owned_list_indent(
  list_indents : ReadOnlyArray[Int32],
  marker_indent : Int32,
) -> Int32 {
  let mut owned = 0
  for required in list_indents {
    if required <= marker_indent && marker_indent < required + 4 {
      owned = required
    }
  }
  owned
}

///|
fn trim_list_levels(
  levels : Array[ListContextLevel],
) -> ReadOnlyArray[ListContextLevel] {
  while !levels.is_empty() &&
        levels[levels.length() - 1].list_indents.is_empty() {
    ignore(levels.pop())
  }
  if levels.is_empty() {
    empty_list_levels
  } else {
    ReadOnlyArray::from_array(levels)
  }
}

///|
/// Forward quote/list indentation context tracker for a single `LineStart` chunk.
/// Internal arrays are allocated lazily so ordinary lines without list or
/// blockquote markers perform zero heap allocations.
priv struct LineListTracker {
  prev_levels : ReadOnlyArray[ListContextLevel]
  mut depth : Int32
  mut matching_old : Bool
  mut current_quote_indent : Int32
  mut had_indent_at_depth : Bool
  mut any_list_on_line : Bool
  mut has_pending_list : Bool
  mut pending_marker_end_col : Int32
  mut owned_indent : Int32
  mut quote_indents : Array[Int32]?
  mut depth_list_indents : Array[Int32]?
  mut committed_levels : Array[ListContextLevel]?
}

///|
fn LineListTracker::LineListTracker(
  prev_levels : ReadOnlyArray[ListContextLevel],
) -> LineListTracker {
  {
    prev_levels,
    depth: 0,
    matching_old: !prev_levels.is_empty(),
    current_quote_indent: 0,
    had_indent_at_depth: false,
    any_list_on_line: false,
    has_pending_list: false,
    pending_marker_end_col: 0,
    owned_indent: 0,
    quote_indents: None,
    depth_list_indents: None,
    committed_levels: None,
  }
}

///|
fn LineListTracker::start_list_marker(
  self : LineListTracker,
  marker_end_col : Int32,
) -> Unit {
  self.pending_marker_end_col = marker_end_col
  self.has_pending_list = true
}

///|
fn LineListTracker::finalize_pending_list(
  self : LineListTracker,
  content_col : Int32,
  quote_content_col : Int32,
  at_eol : Bool,
) -> Unit {
  if !self.has_pending_list {
    return
  }
  let content_indent = if at_eol {
    self.pending_marker_end_col + 1
  } else {
    let padding = content_col - self.pending_marker_end_col
    if padding == 0 || padding > 4 {
      self.pending_marker_end_col + 1
    } else {
      content_col
    }
  }
  let required = content_indent - quote_content_col
  match self.depth_list_indents {
    Some(arr) => arr.push(required)
    None => self.depth_list_indents = Some([required])
  }
  self.owned_indent = required
  self.any_list_on_line = true
  self.has_pending_list = false
}

///|
fn LineListTracker::enter_quote(
  self : LineListTracker,
  marker_indent : Int32,
) -> Unit {
  let req = if self.owned_indent > 0 {
    self.owned_indent
  } else if marker_indent > 0 &&
    self.matching_old &&
    self.depth < self.prev_levels.length() {
    find_owned_list_indent(
      self.prev_levels[self.depth].list_indents,
      marker_indent,
    )
  } else {
    0
  }
  let level_lists = match self.depth_list_indents {
    Some(arr) if !arr.is_empty() => {
      let out = ReadOnlyArray::from_array(arr)
      arr.clear()
      out
    }
    _ =>
      if marker_indent > 0 &&
        self.matching_old &&
        self.depth < self.prev_levels.length() {
        self.prev_levels[self.depth].list_indents
      } else {
        empty_indents
      }
  }
  let level : ListContextLevel = {
    quote_indent: self.current_quote_indent,
    list_indents: level_lists,
  }
  match self.committed_levels {
    Some(arr) => arr.push(level)
    None => self.committed_levels = Some([level])
  }
  match self.quote_indents {
    Some(arr) => arr.push(req)
    None => self.quote_indents = Some([req])
  }
  self.matching_old = self.matching_old &&
    self.depth + 1 < self.prev_levels.length() &&
    marker_indent >= self.prev_levels[self.depth + 1].quote_indent &&
    marker_indent <= self.prev_levels[self.depth + 1].quote_indent + 3
  self.current_quote_indent = req
  self.depth += 1
  self.owned_indent = 0
  self.had_indent_at_depth = false
}

///|
fn LineListTracker::quote_indents_array(
  self : LineListTracker,
) -> ReadOnlyArray[Int32] {
  match self.quote_indents {
    Some(arr) => ReadOnlyArray::from_array(arr)
    None => empty_indents
  }
}

///|
fn LineListTracker::finalize_next_levels(
  self : LineListTracker,
  is_blank_at_depth : Bool,
) -> ReadOnlyArray[ListContextLevel] {
  if !self.any_list_on_line && self.prev_levels.is_empty() {
    return empty_list_levels
  }
  if !self.any_list_on_line &&
    self.matching_old &&
    (is_blank_at_depth || self.had_indent_at_depth) &&
    self.depth + 1 == self.prev_levels.length() {
    return self.prev_levels
  }
  let last_list_indents = match self.depth_list_indents {
    Some(arr) if !arr.is_empty() => ReadOnlyArray::from_array(arr)
    _ =>
      if (is_blank_at_depth || self.had_indent_at_depth) &&
        self.matching_old &&
        self.depth < self.prev_levels.length() {
        self.prev_levels[self.depth].list_indents
      } else {
        empty_indents
      }
  }
  let last : ListContextLevel = {
    quote_indent: self.current_quote_indent,
    list_indents: last_list_indents,
  }
  match self.committed_levels {
    Some(arr) => {
      arr.push(last)
      trim_list_levels(arr)
    }
    None =>
      if last_list_indents.is_empty() {
        empty_list_levels
      } else {
        ReadOnlyArray::from_array([last])
      }
  }
}

///|
fn cursor_leading_indent(
  cur : @loom.LexCursor,
  pos : Int32,
  start_col : Int32,
) -> (Int32, Int32) {
  let mut i = pos
  let mut col = start_col
  while true {
    let cu = cur.at(i)
    if cu == ' ' {
      i += 1
      col += 1
    } else if cu == '\t' {
      i += 1
      col = @line_metrics.next_tab_stop(col)
    } else {
      break
    }
  }
  (i, col)
}

///|
/// End of an exact physical quote prefix relative to `cur`'s base; following
/// markers are code content.
fn quoted_code_prefix_end(
  cur : @loom.LexCursor,
  quote_indents : ReadOnlyArray[Int32],
) -> Int32? {
  let mut end = 0
  let mut column = 0
  let mut content_column = 0
  for required_indent in quote_indents {
    let (marker, marker_column) = cursor_leading_indent(cur, end, column)
    let indent = marker_column - content_column
    guard indent >= required_indent &&
      indent <= required_indent + 3 &&
      cur.at(marker) == '>' else {
      return None
    }
    end = marker + 1
    column = marker_column + 1
    content_column = column
    let pad = cur.at(end)
    if pad == ' ' {
      end += 1
      content_column += 1
      column += 1
    } else if pad == '\t' {
      end += 1
      content_column += 1
      column = @line_metrics.next_tab_stop(column)
    }
  }
  Some(end)
}

///|
/// The closing fence may be preceded by up to three literal spaces, or by
/// the opening indentation when that indentation is deeper.
fn code_block_max_leading_spaces(opening_indent : Int32) -> Int32 {
  if opening_indent > 3 {
    opening_indent
  } else {
    3
  }
}
