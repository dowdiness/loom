///|
pub fn find_line_end(input : String, pos : Int32) -> Int32 {
  line_end_offset(input, pos, input.length())
}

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
pub fn line_end_offset(source : String, start : Int32, limit : Int32) -> Int32 {
  let bound = if limit < source.length() { limit } else { source.length() }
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
  let open_line_end = line_end_offset(source, start, end)
  let mut line_start = next_line_start(source, open_line_end, end)
  while line_start < end {
    let marker_start = code_fence_marker_start(source, line_start, end)
    let fence_width = count_fence_characters(
      source, marker_start, fence_character,
    )
    let marker_end = marker_start + fence_width
    if fence_width >= fence_len {
      let line_end = line_end_offset(source, marker_end, end)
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
    let line_end = line_end_offset(source, line_start, end)
    line_start = next_line_start(source, line_end, end)
  }
  None
}
