///|
let empty_list_levels : ReadOnlyArray[ListContextLevel] = []

///|
let empty_list_indents : ReadOnlyArray[ListIndent] = []

///|
let empty_quote_indents : ReadOnlyArray[Int32] = []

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
  list_indents : ReadOnlyArray[ListIndent],
  marker_indent : Int32,
) -> Int32 {
  let mut owned = 0
  for entry in list_indents {
    if entry.required <= marker_indent && marker_indent < entry.required + 4 {
      owned = entry.required
    }
  }
  owned
}

///|
/// Whether a standalone `-` (with optional trailing spaces) at `marker_indent`
/// acts as a Setext heading underline for the innermost open paragraph in
/// `prev_list_indents` (CommonMark 4.3: cannot be lazy, must sit within 0..3
/// columns of the owning item's content column).
fn is_setext_underline_for_prev(
  prev_list_indents : ReadOnlyArray[ListIndent],
  marker_indent : Int32,
) -> Bool {
  if prev_list_indents.is_empty() {
    return false
  }
  let last = prev_list_indents[prev_list_indents.length() - 1]
  last.state is OpenParagraph &&
  last.required <= marker_indent &&
  marker_indent < last.required + 4
}

///|
/// On a blank line, empty list items close (CommonMark 5.2: a list item can
/// begin with at most one blank line), while non-empty list items persist and
/// close any open paragraph (`OpenParagraph` -> `Block`).
fn filter_list_indents_for_blank(
  list_indents : ReadOnlyArray[ListIndent],
) -> ReadOnlyArray[ListIndent] {
  let mut unchanged = true
  for entry in list_indents {
    if !(entry.state is Block) {
      unchanged = false
      break
    }
  }
  if unchanged {
    return list_indents
  }
  let kept : Array[ListIndent] = []
  for entry in list_indents {
    if !(entry.state is Empty) {
      kept.push({ required: entry.required, state: Block, })
    }
  }
  if kept.is_empty() {
    empty_list_indents
  } else {
    ReadOnlyArray::from_array(kept)
  }
}

///|
/// On a non-blank line with leading `indent`, any list item with
/// `required <= indent` receives content; deeper items survive only as lazy
/// paragraph continuations when `is_paragraph` is true and the item already
/// has an `OpenParagraph`. Only the innermost surviving item enters/stays in
/// `OpenParagraph` when `is_paragraph` is true; outer items become `Block`.
fn filter_list_indents_for_content(
  list_indents : ReadOnlyArray[ListIndent],
  indent : Int32,
  is_paragraph~ : Bool,
) -> ReadOnlyArray[ListIndent] {
  let mut last_kept = -1
  let mut kept_count = 0
  for i = 0; i < list_indents.length(); i = i + 1 {
    let entry = list_indents[i]
    if entry.required <= indent ||
      (is_paragraph && entry.state is OpenParagraph) {
      last_kept = i
      kept_count += 1
    }
  }
  if kept_count == 0 {
    return empty_list_indents
  }
  if kept_count == list_indents.length() {
    let mut unchanged = true
    for i = 0; i < list_indents.length(); i = i + 1 {
      let expected : ListItemState = if is_paragraph && i == last_kept {
        OpenParagraph
      } else {
        Block
      }
      if list_indents[i].state != expected {
        unchanged = false
        break
      }
    }
    if unchanged {
      return list_indents
    }
  }
  let kept : Array[ListIndent] = []
  for i = 0; i < list_indents.length(); i = i + 1 {
    let entry = list_indents[i]
    if entry.required <= indent ||
      (is_paragraph && entry.state is OpenParagraph) {
      let state : ListItemState = if is_paragraph && i == last_kept {
        OpenParagraph
      } else {
        Block
      }
      kept.push({ required: entry.required, state, })
    }
  }
  ReadOnlyArray::from_array(kept)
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
/// Update `outer_levels` across a verbatim/raw block line (`HtmlBlockRaw`,
/// `HtmlBlockUntil`, `CodeBlock`, `QuotedCodeBlock`) where list ownership
/// cannot continue lazily. Returns `outer_levels` unchanged (0 allocations)
/// whenever all outer levels still hold.
fn prune_outer_levels_for_raw_line(
  cur : @loom.LexCursor,
  outer_levels : ReadOnlyArray[ListContextLevel],
) -> ReadOnlyArray[ListContextLevel] {
  if outer_levels.is_empty() {
    return empty_list_levels
  }
  let mut pos : Int32 = 0
  let mut col : Int32 = 0
  let mut content_col : Int32 = 0
  let mut updated : Array[ListContextLevel]? = None
  for d = 0; d < outer_levels.length(); d = d + 1 {
    let (non_ws, indent_col) = cursor_leading_indent(cur, pos, col)
    let indent = indent_col - content_col
    let prev_level = outer_levels[d]
    let at_eol = is_eol(cur.at(non_ws))
    let next_indents = if at_eol {
      filter_list_indents_for_blank(prev_level.list_indents)
    } else {
      filter_list_indents_for_content(
        prev_level.list_indents,
        indent,
        is_paragraph=false,
      )
    }
    let can_descend = !at_eol &&
      d + 1 < outer_levels.length() &&
      cur.at(non_ws) == '>' &&
      indent >= outer_levels[d + 1].quote_indent &&
      indent <= outer_levels[d + 1].quote_indent + 3
    let level_changed = next_indents != prev_level.list_indents
    let stops_early = !can_descend && d + 1 < outer_levels.length()
    if level_changed || stops_early {
      match updated {
        None => {
          let arr : Array[ListContextLevel] = []
          for j = 0; j < d; j = j + 1 {
            arr.push(outer_levels[j])
          }
          arr.push({
            quote_indent: prev_level.quote_indent,
            list_indents: next_indents,
          })
          updated = Some(arr)
        }
        Some(arr) =>
          arr.push({
            quote_indent: prev_level.quote_indent,
            list_indents: next_indents,
          })
      }
    } else if updated is Some(arr) {
      arr.push(prev_level)
    }
    if !can_descend {
      break
    }
    pos = non_ws + 1
    let after_gt_col = indent_col + 1
    content_col = after_gt_col
    col = after_gt_col
    let pad = cur.at(pos)
    if pad == ' ' {
      pos += 1
      content_col += 1
      col += 1
    } else if pad == '\t' {
      pos += 1
      content_col += 1
      col = @line_metrics.next_tab_stop(after_gt_col)
    }
  }
  match updated {
    None => outer_levels
    Some(arr) => trim_list_levels(arr)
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
  mut indent_at_depth : Int32
  mut any_list_on_line : Bool
  mut has_pending_list : Bool
  mut first_marker_at_depth : Bool
  mut pending_is_hyphen : Bool
  mut pending_marker_indent : Int32
  mut pending_marker_end_col : Int32
  mut owned_indent : Int32
  mut quote_indents : Array[Int32]?
  mut depth_list_indents : Array[ListIndent]?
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
    indent_at_depth: 0,
    any_list_on_line: false,
    has_pending_list: false,
    first_marker_at_depth: false,
    pending_is_hyphen: false,
    pending_marker_indent: 0,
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
  marker_indent : Int32,
  marker_end_col : Int32,
  is_hyphen~ : Bool = false,
) -> Unit {
  match self.depth_list_indents {
    Some(arr) if !arr.is_empty() => {
      // A nested list marker on the same line closes any open paragraph on
      // outer markers at this depth.
      self.first_marker_at_depth = false
      for i = 0; i < arr.length(); i = i + 1 {
        if arr[i].state is OpenParagraph {
          arr[i] = { required: arr[i].required, state: Block, }
        }
      }
    }
    _ => {
      self.first_marker_at_depth = true
      if marker_indent > 0 &&
        self.matching_old &&
        self.depth < self.prev_levels.length() {
        for entry in self.prev_levels[self.depth].list_indents {
          if entry.required <= marker_indent {
            let kept : ListIndent = { required: entry.required, state: Block, }
            match self.depth_list_indents {
              Some(arr) => arr.push(kept)
              None => self.depth_list_indents = Some([kept])
            }
          }
        }
      }
    }
  }
  self.pending_is_hyphen = is_hyphen
  self.pending_marker_indent = marker_indent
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
  self.has_pending_list = false
  if at_eol &&
    self.pending_is_hyphen &&
    self.first_marker_at_depth &&
    self.matching_old &&
    self.depth < self.prev_levels.length() &&
    is_setext_underline_for_prev(
      self.prev_levels[self.depth].list_indents,
      self.pending_marker_indent,
    ) {
    // Standalone `-` inside an open paragraph's indentation band is a Setext
    // heading underline, not a nested list item. Inherited outer items are
    // already stored as `Block` in `depth_list_indents`.
    self.owned_indent = 0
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
  let entry : ListIndent = {
    required,
    state: if at_eol {
      Empty
    } else {
      OpenParagraph
    },
  }
  match self.depth_list_indents {
    Some(arr) => arr.push(entry)
    None => self.depth_list_indents = Some([entry])
  }
  self.owned_indent = required
  self.any_list_on_line = true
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
      for i = 0; i < arr.length(); i = i + 1 {
        if arr[i].state is OpenParagraph {
          arr[i] = { required: arr[i].required, state: Block, }
        }
      }
      let out = ReadOnlyArray::from_array(arr)
      arr.clear()
      out
    }
    _ =>
      if marker_indent > 0 &&
        self.matching_old &&
        self.depth < self.prev_levels.length() {
        filter_list_indents_for_content(
          self.prev_levels[self.depth].list_indents,
          marker_indent,
          is_paragraph=false,
        )
      } else {
        empty_list_indents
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
  self.indent_at_depth = 0
}

///|
fn LineListTracker::quote_indents_array(
  self : LineListTracker,
) -> ReadOnlyArray[Int32] {
  match self.quote_indents {
    Some(arr) => ReadOnlyArray::from_array(arr)
    None => empty_quote_indents
  }
}

///|
fn LineListTracker::finalize_next_levels(
  self : LineListTracker,
  is_blank_at_depth : Bool,
  is_paragraph~ : Bool = false,
) -> ReadOnlyArray[ListContextLevel] {
  if !self.any_list_on_line && self.prev_levels.is_empty() {
    return empty_list_levels
  }
  let last_list_indents = match self.depth_list_indents {
    Some(arr) if !arr.is_empty() => {
      if !is_paragraph {
        for i = 0; i < arr.length(); i = i + 1 {
          if arr[i].state is OpenParagraph {
            arr[i] = { required: arr[i].required, state: Block, }
          }
        }
      }
      ReadOnlyArray::from_array(arr)
    }
    _ =>
      if self.matching_old && self.depth < self.prev_levels.length() {
        if is_blank_at_depth {
          filter_list_indents_for_blank(
            self.prev_levels[self.depth].list_indents,
          )
        } else if self.indent_at_depth > 0 {
          filter_list_indents_for_content(
            self.prev_levels[self.depth].list_indents,
            self.indent_at_depth,
            is_paragraph~,
          )
        } else {
          empty_list_indents
        }
      } else {
        empty_list_indents
      }
  }
  match self.committed_levels {
    Some(arr) => {
      arr.push({
        quote_indent: self.current_quote_indent,
        list_indents: last_list_indents,
      })
      trim_list_levels(arr)
    }
    None =>
      if last_list_indents.is_empty() {
        empty_list_levels
      } else if self.prev_levels.length() == 1 &&
        last_list_indents == self.prev_levels[0].list_indents {
        self.prev_levels
      } else {
        ReadOnlyArray::from_array([
          {
            quote_indent: self.current_quote_indent,
            list_indents: last_list_indents,
          },
        ])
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
