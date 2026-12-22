///|
pub fn line_is_blank(input : String, pos : Int32, line_end : Int32) -> Bool {
  input[pos:line_end].is_blank()
}

///|
pub fn count_fence_characters(
  input : String,
  pos : Int32,
  fence_character : Char,
) -> Int32 {
  let len = input.length()
  let target = fence_character.to_int().to_uint16()
  let mut n = 0
  while pos + n < len && input.unsafe_get(pos + n) == target {
    n = n + 1
  }
  n
}

///|
pub fn count_ordered_marker_digits(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let mut n = 0
  while pos + n < len && n < 9 {
    let cu = text.unsafe_get(pos + n)
    if cu >= '0' && cu <= '9' {
      n = n + 1
    } else {
      break
    }
  }
  n
}

///|
pub fn line_end_offset(source : String, start : Int32, limit? : Int32) -> Int32 {
  let bound = match limit {
    Some(l) if l < source.length() => l
    _ => source.length()
  }
  let mut pos = start
  while pos < bound {
    let u = source.unsafe_get(pos)
    if u == '\r' || u == '\n' {
      break
    }
    pos = pos + 1
  }
  pos
}

///|
fn next_line_start(source : String, line_end : Int32, limit : Int32) -> Int32 {
  if line_end >= 0 && line_end < limit && limit <= source.length() {
    match source.unsafe_view(start=line_end, end=source.length()) {
      ['\r', '\n', .. rest] => rest.start_offset()
      ['\r', .. rest] | ['\n', .. rest] => rest.start_offset()
      _ => limit
    }
  } else {
    limit
  }
}

///|
pub fn code_fence_marker_start(
  source : String,
  line_start : Int32,
  end : Int32,
) -> Int32 {
  let bound = if end < source.length() { end } else { source.length() }
  let mut marker_start = line_start
  let mut indentation = 0
  while marker_start < bound &&
        indentation < 3 &&
        source.unsafe_get(marker_start) == ' ' {
    marker_start = marker_start + 1
    indentation = indentation + 1
  }
  marker_start
}

///|
pub fn code_fence_close_line_start(
  source : String,
  start : Int32,
  end : Int32,
) -> Int32? {
  guard start >= 0 && start < source.length() else { return None }
  let fence_character = match source.unsafe_get(start) {
    '`' => '`'
    '~' => '~'
    _ => return None
  }
  let fence_len = count_fence_characters(source, start, fence_character)
  guard fence_len >= 3 else { return None }
  let open_line_end = line_end_offset(source, start, limit=end)
  let mut line_start = next_line_start(source, open_line_end, end)
  while line_start < end {
    let marker_start = code_fence_marker_start(source, line_start, end)
    let fence_width = count_fence_characters(
      source, marker_start, fence_character,
    )
    let marker_end = marker_start + fence_width
    if fence_width >= fence_len {
      let line_end = line_end_offset(source, marker_end, limit=end)
      let mut is_close = true
      let mut pos = marker_end
      while pos < line_end {
        let u = source.unsafe_get(pos)
        if u == ' ' || u == '\t' {
          pos = pos + 1
        } else {
          is_close = false
          break
        }
      }
      if is_close {
        return Some(line_start)
      }
    }
    let line_end = line_end_offset(source, line_start, limit=end)
    line_start = next_line_start(source, line_end, end)
  }
  None
}

///|
/// Skip literal space characters only; CommonMark tabs expand to four-column
/// indentation and are not interchangeable with optional 0–3 space prefixes in
/// the setext/ATX source-slice helpers that use this.
pub fn skip_leading_spaces(text : String, pos : Int32) -> Int32 {
  let len = text.length()
  let mut i = pos
  while i < len && text.unsafe_get(i) == ' ' {
    i = i + 1
  }
  i
}

///|
fn parse_marker_line(
  text : StringView,
  is_marker : (Char) -> Bool,
  min_count~ : Int32,
  allow_internal_whitespace~ : Bool,
) -> (Char, Int32)? {
  let (marker, count, valid) = for
    ch in text
    marker = (None : Char?),
    count = 0,
    valid = true,
    indent = 0,
    trailing_whitespace = false {
    if !valid {
      continue marker, count, valid, indent, trailing_whitespace
    }
    match ch {
      ' ' | '\t' =>
        if count > 0 {
          continue marker, count, true, 0, true
        } else if ch == ' ' && indent < 3 {
          continue marker, count, true, indent + 1, false
        } else {
          continue marker, count, false, indent, trailing_whitespace
        }
      marker_ch if is_marker(marker_ch) =>
        if trailing_whitespace && !allow_internal_whitespace {
          continue marker, count, false, 0, trailing_whitespace
        } else {
          match marker {
            Some(existing) if existing != marker_ch =>
              continue marker, count, false, 0, false
            _ => continue Some(marker_ch), count + 1, true, 0, false
          }
        }
      _ => continue marker, count, false, indent, trailing_whitespace
    }
  } nobreak {
    (marker, count, valid)
  }
  guard valid && count >= min_count else { return None }
  marker.map(marker => (marker, count))
}

///|
pub fn is_valid_thematic_break_markers(text : StringView) -> Bool {
  parse_marker_line(
    text,
    marker => {
      match marker {
        '-' | '_' | '*' => true
        _ => false
      }
    },
    min_count=3,
    allow_internal_whitespace=true,
  )
  is Some(_)
}

///|
pub fn parse_setext_underline_depth(text : StringView) -> Int32? {
  match
    parse_marker_line(
      text,
      marker => {
        match marker {
          '=' | '-' => true
          _ => false
        }
      },
      min_count=1,
      allow_internal_whitespace=false,
    ) {
    Some(('=', _)) => Some(1)
    Some(('-', _)) => Some(2)
    _ => None
  }
}

///|
/// Advance by one Unicode scalar value (1 or 2 UTF-16 code units).
pub fn next_char_offset(source : String, pos : Int32) -> Int32 {
  match source.get_char(pos) {
    Some(ch) => pos + ch.utf16_len()
    None => pos
  }
}

///|
/// Count consecutive '#' starting at pos (up to 6).
pub fn count_hashes(input : String, pos : Int32) -> Int32 {
  let len = input.length()
  let mut n = 0
  while pos + n < len && n < 6 && input.unsafe_get(pos + n) == '#' {
    n = n + 1
  }
  n
}

///|
/// True when the character at `pos` is preceded by an odd-length contiguous
/// backslash run (CommonMark §6.5: only odd runs escape the following char).
pub fn preceded_by_odd_backslashes(input : String, pos : Int32) -> Bool {
  for i = pos - 1, count = 0; i >= 0; {
    if input.unsafe_get(i) == '\\' {
      continue i - 1, count + 1
    }
    break count % 2 == 1
  } nobreak {
    count % 2 == 1
  }
}

///|
/// True when the line at `pos` starts with a block quote marker (`>`) after
/// at most 3 columns of leading indentation.
pub fn line_starts_with_block_quote_marker(input : String, pos : Int32) -> Bool {
  let line_end = line_end_offset(input, pos)
  let (start, col) = leading_indent_end_offset_and_column(input, pos, 0)
  start < line_end && col <= 3 && input.unsafe_get(start) == '>'
}

///|
/// Count the number of `>` block quote markers in a prefix slice.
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
/// True when `text` ends with an odd-length contiguous run of backslashes.
pub fn text_ends_with_odd_backslashes(text : StringView) -> Bool {
  let mut count = 0
  for ch in text {
    if ch == '\\' {
      count = count + 1
    } else {
      count = 0
    }
  }
  count % 2 == 1
}

///|
/// True when `text` contains any character other than space or tab.
pub fn has_non_blank_inline_content(text : String) -> Bool {
  !text.trim(chars=" \t").is_empty()
}
