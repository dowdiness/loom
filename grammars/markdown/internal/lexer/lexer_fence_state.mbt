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
