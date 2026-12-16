///|
fn line_end_offset(source : String, start : Int32, limit : Int32) -> Int32 {
  let mut pos = start
  while pos < limit {
    match char_at(source, pos) {
      Some('\r') | Some('\n') | None => break
      _ => pos = next_char_offset(source, pos)
    }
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
fn code_fence_marker_start(
  source : String,
  line_start : Int32,
  end : Int32,
) -> Int32 {
  let mut marker_start = line_start
  let mut indentation = 0
  while marker_start < end &&
        indentation < 3 &&
        char_at(source, marker_start) is Some(' ') {
    marker_start = marker_start + 1
    indentation = indentation + 1
  }
  marker_start
}

///|
fn code_fence_close_line_start(
  origin : MarkdownIROrigin,
  source : String,
) -> Int32? {
  let fence_character = match char_at(source, origin.start()) {
    Some('`') => '`'
    Some('~') => '~'
    _ => return None
  }
  let fence_len = count_fence_characters(
    source,
    origin.start(),
    fence_character,
  )
  guard fence_len >= 3 else { return None }
  let open_line_end = line_end_offset(source, origin.start(), origin.end())
  let mut line_start = next_line_start(source, open_line_end, origin.end())
  while line_start < origin.end() {
    let marker_start = code_fence_marker_start(source, line_start, origin.end())
    let fence_width = count_fence_characters(
      source, marker_start, fence_character,
    )
    let marker_end = marker_start + fence_width
    if fence_width >= fence_len {
      let line_end = line_end_offset(source, marker_end, origin.end())
      let mut is_close = true
      let mut pos = marker_end
      while pos < line_end {
        match char_at(source, pos) {
          Some(' ') | Some('\t') => pos = next_char_offset(source, pos)
          _ => {
            is_close = false
            break
          }
        }
      }
      if is_close {
        return Some(line_start)
      }
    }
    let line_end = line_end_offset(source, line_start, origin.end())
    line_start = next_line_start(source, line_end, origin.end())
  }
  None
}
