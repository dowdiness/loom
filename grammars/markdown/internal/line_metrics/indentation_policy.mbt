///|
/// CommonMark indentation helpers. Tabs advance to the next 4-column stop
/// before block-start and container-relative indentation rules are applied.
const COMMONMARK_TAB_STOP = 4

///|
pub fn next_tab_stop(col : Int32) -> Int32 {
  (col / COMMONMARK_TAB_STOP + 1) * COMMONMARK_TAB_STOP
}

///|
/// Count visual indentation columns with CommonMark 4-column tab stops.
pub fn count_indent_columns(
  input : String,
  start : Int32,
  end : Int32,
) -> Int32 {
  input[start:end].fold(init=0, (col, ch) => {
    match ch {
      ' ' => col + 1
      '\t' => next_tab_stop(col)
      _ => col + 1
    }
  })
}

///|
pub fn leading_indent_end_offset_and_column(
  text : String,
  pos : Int32,
  start_col : Int32,
) -> (Int32, Int32) {
  let len = text.length()
  for i = pos, col = start_col; i < len; {
    match text.unsafe_get(i) {
      ' ' => continue i + 1, col + 1
      '\t' => continue i + 1, next_tab_stop(col)
      _ => break (i, col)
    }
  } nobreak {
    (i, col)
  }
}

///|
pub fn leading_indent_columns_from(
  text : StringView,
  start_col : Int32,
) -> Int32 {
  for ch in text; col = start_col {
    match ch {
      ' ' => continue col + 1
      '\t' => continue next_tab_stop(col)
      _ => break col - start_col
    }
  } nobreak {
    col - start_col
  }
}

///|
/// Count visual columns of leading whitespace using CommonMark 4-column tab
/// stops. Stops at the first non-space, non-tab character.
pub fn count_leading_indent(text : StringView) -> Int32 {
  leading_indent_columns_from(text, 0)
}

///|
pub fn marker_start_after_optional_indent(text : String, pos : Int32) -> Int32? {
  let (offset, _) = leading_indent_end_offset_and_column(text, pos, 0)
  Some(offset)
}

///|
pub fn marker_indent_columns_after_optional_indent(
  text : String,
  pos : Int32,
) -> Int32? {
  let (_, col) = leading_indent_end_offset_and_column(text, pos, 0)
  Some(col)
}

///|
pub fn list_marker_body_end_offset(text : String, ordered~ : Bool) -> Int32? {
  guard marker_start_after_optional_indent(text, 0) is Some(start) else {
    return None
  }
  if ordered {
    let digits = count_ordered_marker_digits(text, start)
    guard digits > 0 else { return None }
    Some(start + digits + 1)
  } else {
    Some(start + 1)
  }
}

///|
pub fn block_quote_marker_gt_offset(text : String) -> Int32? {
  let len = text.length()
  for i = 0; i < len; {
    if text.unsafe_get(i) == '>' {
      break Some(i)
    }
    continue i + 1
  } nobreak {
    None
  }
}

///|
pub fn line_start_offset_before(source : String, offset : Int32) -> Int32 {
  for i = offset - 1 {
    guard i >= 0 else { break 0 }
    match source.unsafe_get(i) {
      '\n' | '\r' => break i + 1
      _ => continue i - 1
    }
  }
}

///|
pub fn visual_column_at_offset(source : String, offset : Int32) -> Int32 {
  count_indent_columns(source, line_start_offset_before(source, offset), offset)
}

///|
pub fn strip_visual_columns(
  text : String,
  start_col : Int32,
  columns : Int32,
) -> String {
  let buf = StringBuilder()
  let target = start_col + columns
  let mut col = start_col
  // Mutable stripping state is intentional: tabs can overshoot the target
  // column, leaving residual spaces before copying the remainder verbatim.
  let mut stripping = true
  for ch in text {
    let next_col = match ch {
      '\t' => next_tab_stop(col)
      _ => col + 1
    }
    if stripping && col < target {
      match ch {
        ' ' => ()
        '\t' =>
          if next_col > target {
            buf.write_string(" ".repeat(next_col - target))
            stripping = false
          }
        _ => {
          buf.write_char(ch)
          stripping = false
        }
      }
    } else {
      buf.write_char(ch)
      stripping = false
    }
    col = next_col
  }
  buf.to_string()
}
