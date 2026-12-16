///|
priv struct SourceListMarkerFacts {
  content_indent : Int32
  content_start : Int32
}

///|
fn previous_source_line_start(input : String, line_start : Int32) -> Int32? {
  guard line_start > 0 else { return None }
  let break_start = if line_start >= 2 &&
    input.unsafe_get(line_start - 2) == '\r' &&
    input.unsafe_get(line_start - 1) == '\n' {
    line_start - 2
  } else {
    line_start - 1
  }
  if break_start == 0 {
    Some(0)
  } else {
    Some(@line_metrics.line_start_offset_before(input, break_start))
  }
}

///|
fn source_line_list_marker_facts(
  input : String,
  line_start : Int32,
  line_end : Int32,
  start_column~ : Int32 = 0,
) -> SourceListMarkerFacts? {
  let (marker_start, marker_indent) = @line_metrics.leading_indent_end_offset_and_column(
    input, line_start, start_column,
  )
  guard marker_start < line_end else { return None }
  let marker_cu = input.unsafe_get(marker_start)
  let marker_end = match marker_cu {
    '-' | '*' | '+' =>
      if marker_start + 1 >= line_end ||
        input.unsafe_get(marker_start + 1) is (' ' | '\t') {
        marker_start + 1
      } else {
        return None
      }
    '0'..<='9' => {
      let digits = @line_metrics.count_ordered_marker_digits(
        input, marker_start,
      )
      guard digits > 0 && marker_start + digits < line_end else { return None }
      let delimiter_end = marker_start + digits + 1
      match input.unsafe_get(marker_start + digits) {
        '.' | ')' => {
          guard delimiter_end >= line_end ||
            input.unsafe_get(delimiter_end) is (' ' | '\t') else {
            return None
          }
          delimiter_end
        }
        _ => return None
      }
    }
    _ => return None
  }
  let marker_end_column = marker_indent + marker_end - marker_start
  let (content_start, content_column) = @line_metrics.leading_indent_end_offset_and_column(
    input, marker_end, marker_end_column,
  )
  let padding = content_column - marker_end_column
  let content_indent = if padding == 0 || padding > 4 {
    marker_end_column + 1
  } else {
    content_column
  }
  Some(SourceListMarkerFacts::{ content_indent, content_start, })
}

///|
pub fn quote_marker_count(prefix : StringView) -> Int32 {
  let mut depth = 0
  for offset = 0; offset < prefix.length(); offset = offset + 1 {
    if prefix.unsafe_get(offset) == '>' {
      depth += 1
    }
  }
  depth
}

///|
/// Recover the owning item when a quote opens on a later list-content line.
/// Stop at an enclosing-quote exit or unindented content, not at a blank line.
fn source_quote_marker_list_indent(
  input : String,
  line_start : Int32,
  outer_indents : Array[Int32],
  marker_indent : Int32,
) -> Int32 {
  let mut line = line_start
  while previous_source_line_start(input, line) is Some(previous) {
    line = previous
    guard quoted_code_prefix_end(input, line, outer_indents) is Some(start) else {
      return 0
    }
    let line_end = @line_metrics.line_end_offset(input, start)
    if @line_metrics.line_is_blank(input, start, line_end) {
      continue
    }
    let start_column = @line_metrics.visual_column_at_offset(input, start)
    let content_column = if start > line && input.unsafe_get(start - 1) == '\t' {
      @line_metrics.visual_column_at_offset(input, start - 1) + 1
    } else {
      start_column
    }
    let mut cursor = start
    let mut column = start_column
    let mut owned_indent = 0
    let mut has_list = false
    while source_line_list_marker_facts(
            input,
            cursor,
            line_end,
            start_column=column,
          )
          is Some(facts) {
      has_list = true
      let required = facts.content_indent - content_column
      if required <= marker_indent && marker_indent < required + 4 {
        owned_indent = required
      }
      cursor = facts.content_start
      column = facts.content_indent
    }
    if has_list {
      return owned_indent
    }
    let (_, indent_column) = @line_metrics.leading_indent_end_offset_and_column(
      input, start, start_column,
    )
    if indent_column == content_column {
      return 0
    }
  }
  0
}

///|
/// Required list indentation before each physical quote marker. Recorded once
/// into `QuotedCodeBlock` when opening the fence; quote-local optional
/// indentation remains a 0..3 band.
fn source_fence_quote_indents(
  input : String,
  line_start : Int32,
  fence_start : Int32,
) -> Array[Int32] {
  let indents : Array[Int32] = []
  let mut cursor = line_start
  let mut owned_indent = 0
  let mut column = 0
  let mut content_column = 0
  while cursor < fence_start {
    let (marker, marker_column) = @line_metrics.leading_indent_end_offset_and_column(
      input, cursor, column,
    )
    let indent = marker_column - content_column
    if marker < fence_start && input.unsafe_get(marker) == '>' {
      indents.push(
        if owned_indent > 0 {
          owned_indent
        } else if indent > 0 {
          source_quote_marker_list_indent(input, line_start, indents, indent)
        } else {
          0
        },
      )
      cursor = marker + 1
      column = marker_column + 1
      content_column = column
      if cursor < input.length() {
        match input.unsafe_get(cursor) {
          ' ' => {
            cursor += 1
            content_column += 1
            column += 1
          }
          '\t' => {
            cursor += 1
            content_column += 1
            column = @line_metrics.next_tab_stop(column)
          }
          _ => ()
        }
      }
      owned_indent = 0
    } else {
      match
        source_line_list_marker_facts(
          input,
          cursor,
          fence_start,
          start_column=column,
        ) {
        Some(facts) => {
          owned_indent = facts.content_indent - content_column
          cursor = facts.content_start
          column = facts.content_indent
        }
        None => break
      }
    }
  }
  if indents.is_empty() {
    abort("QuotedCodeBlock requires at least one '>' prefix")
  }
  indents
}

///|
/// End of an exact physical quote prefix; following markers are code content.
fn quoted_code_prefix_end(
  input : String,
  start : Int32,
  quote_indents : Array[Int32],
) -> Int32? {
  let mut end = start
  let mut column = 0
  let mut content_column = 0
  for required_indent in quote_indents {
    let (marker, marker_column) = @line_metrics.leading_indent_end_offset_and_column(
      input, end, column,
    )
    let indent = marker_column - content_column
    guard indent >= required_indent &&
      indent <= required_indent + 3 &&
      marker < input.length() &&
      input.unsafe_get(marker) == '>' else {
      return None
    }
    end = marker + 1
    column = marker_column + 1
    content_column = column
    if end < input.length() {
      match input.unsafe_get(end) {
        ' ' => {
          end += 1
          content_column += 1
          column += 1
        }
        '\t' => {
          end += 1
          content_column += 1
          column = @line_metrics.next_tab_stop(column)
        }
        _ => ()
      }
    }
  }
  Some(end)
}

///|
/// The closing fence may be preceded by up to three literal spaces, or by
/// the opening indentation when that indentation is deeper.
fn code_block_max_leading_spaces(opening_indent : Int32) -> Int32 {
  if opening_indent >= 4 {
    opening_indent
  } else {
    3
  }
}
