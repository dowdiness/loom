///|
/// Preserve-mode rewrite for unchanged IR.
///
/// This is intentionally source-slice based: the caller must pass the source
/// that produced the IR. MarkdownIR itself does not store trivia or token lists.
pub fn preserve_rewrite(ir : Node, source : String) -> String {
  source_slice(source, ir.origin())
}

///|
fn original_block_trailing_newline(source : String, origin : Origin) -> String {
  let text = source_slice(source, origin)
  if text.has_suffix("\r\n") {
    "\r\n"
  } else if text.has_suffix("\r") {
    "\r"
  } else if text.has_suffix("\n") {
    "\n"
  } else {
    ""
  }
}

///|
/// Copy a node's source, re-rendering only the child that holds the target.
/// `span` is the source range the children live in.
fn local_transform_children(
  children : ReadOnlyArray[Node],
  source : String,
  span : Origin,
  target_origin : Origin,
  replacement_text : String,
) -> String {
  let buf = StringBuilder()
  let end = for child in children; cursor = span.start {
    let origin = child.origin()
    buf.write_string(source_slice_between(source, cursor, origin.start))
    buf.write_string(
      if origin.contains(target_origin) {
        local_transform_render(child, source, target_origin, replacement_text)
      } else {
        source_slice(source, origin)
      },
    )
    continue origin.end
  } nobreak {
    cursor
  }
  buf.write_string(source_slice_between(source, end, span.end))
  buf.to_string()
}

///|
fn max_fence_run(value : String, fence_character : Char) -> Int32 {
  for ch in value; longest = 0, run = 0 {
    let run = if ch == fence_character { run + 1 } else { 0 }
    continue longest.max(run), run
  } nobreak {
    longest
  }
}

///|
fn code_block_fence_width(
  value : String,
  minimum_width : Int32,
  fence_character : Char,
) -> Int32 {
  minimum_width.max(max_fence_run(value, fence_character) + 1).max(3)
}

///|
fn local_code_block_suffix(
  source : String,
  origin : Origin,
  content_origin : Origin,
  fence_width : Int32,
  fence_character : Char,
) -> String {
  match
    @line_metrics.code_fence_close_line_start(source, origin.start, origin.end) {
    Some(close_start) => {
      let close_marker_start = @line_metrics.code_fence_marker_start(
        source,
        close_start,
        origin.end,
      )
      let close_width = @line_metrics.count_fence_characters(
        source, close_marker_start, fence_character,
      )
      if close_width < fence_width {
        source_slice_between(source, close_start, close_marker_start) +
        fence_character.to_string().repeat(fence_width) +
        source_slice_between(
          source,
          close_marker_start + close_width,
          origin.end,
        )
      } else {
        source_slice_between(source, close_start, origin.end)
      }
    }
    None => source_slice_between(source, content_origin.end, origin.end)
  }
}

///|
fn code_block_content_line_ending(
  source : String,
  origin : Origin,
  content_origin : Origin,
) -> String {
  let prefix = source_slice_between(source, origin.start, content_origin.start)
  if prefix.has_suffix("\r\n") {
    "\r\n"
  } else if prefix.has_suffix("\r") {
    "\r"
  } else {
    "\n"
  }
}

///|
fn local_code_block_markdown(
  source : String,
  origin : Origin,
  content_origin : Origin,
  value : String,
) -> String {
  let fence_character = match source.get_char(origin.start) {
    Some('~') => '~'
    _ => '`'
  }
  let original_width = @line_metrics.count_fence_characters(
    source,
    origin.start,
    fence_character,
  )
  let minimum_width = if original_width >= 3 { original_width } else { 3 }
  let fence_width = code_block_fence_width(
    value, minimum_width, fence_character,
  )
  let opening = fence_character.to_string().repeat(fence_width) +
    source_slice_between(
      source,
      origin.start + original_width,
      content_origin.start,
    )
  let suffix_prefix = match
    @line_metrics.code_fence_close_line_start(source, origin.start, origin.end) {
    Some(close_start) =>
      source_slice_between(source, content_origin.end, close_start)
    None => ""
  }
  let zero_content = content_origin.start == content_origin.end
  let content_line_ending = code_block_content_line_ending(
    source, origin, content_origin,
  )
  let opening_suffix = if zero_content &&
    value != "" &&
    !opening.has_suffix("\n") &&
    !opening.has_suffix("\r") {
    content_line_ending
  } else {
    ""
  }
  let suffix = local_code_block_suffix(
    source, origin, content_origin, fence_width, fence_character,
  )
  let replacement_ends_with_line_ending = value.has_suffix("\n") ||
    value.has_suffix("\r")
  let replacement_suffix = if value != "" &&
    suffix_prefix == "" &&
    (zero_content || (suffix == "" && replacement_ends_with_line_ending)) {
    content_line_ending
  } else {
    ""
  }
  opening + opening_suffix + value + replacement_suffix + suffix_prefix + suffix
}

///|
fn local_transform_render(
  ir : Node,
  source : String,
  target_origin : Origin,
  replacement_text : String,
) -> String {
  let origin = ir.origin()
  if origin == target_origin {
    return replacement_text
  }
  let replaces = attached => attached == Some(target_origin)
  let render_inline = (children : ReadOnlyArray[Node], content_origin : Origin?) => {
    if replaces(content_origin) {
      replacement_text
    } else if children is [first, ..] && children is [.., last] {
      local_transform_children(
        children,
        source,
        Origin(start=first.origin().start, end=last.origin().end),
        target_origin,
        replacement_text,
      )
    } else {
      ""
    }
  }
  let render_emphasis = (children, content_origin : Origin?, delimiter) => {
    let rendered = render_inline(children, content_origin)
    match content_origin {
      Some(content) =>
        source_slice_between(source, origin.start, content.start) +
        rendered +
        source_slice_between(source, content.end, origin.end)
      None => delimiter + rendered + delimiter
    }
  }
  let render_target = (children, destination, title, surface : LinkSurface) => {
    let destination = if replaces(surface.destination_origin) {
      replacement_text
    } else {
      destination
    }
    let title = if replaces(surface.title_origin) {
      Some(replacement_text)
    } else {
      title
    }
    "[\{render_inline(children, None)}](\{destination}\{markdown_link_title_suffix(title)})"
  }
  match ir.node {
    Document(children)
    | BlockQuote(children)
    | UnorderedList(children, _, _)
    | OrderedList(children, _, _)
    | ListItem(children, _, _, _, _)
    | OrderedListItem(children, _, _, _, _) =>
      local_transform_children(
        children, source, origin, target_origin, replacement_text,
      )
    Heading(depth, children, content_origin) =>
      "#".repeat(depth) +
      " " +
      render_inline(children, content_origin) +
      original_block_trailing_newline(source, origin)
    Paragraph(children, content_origin) =>
      render_inline(children, content_origin) +
      original_block_trailing_newline(source, origin)
    CodeBlock(_, _, content_origin) if replaces(content_origin) =>
      local_code_block_markdown(source, origin, target_origin, replacement_text)
    CodeBlock(_, _, _)
    | ThematicBreak
    | HtmlBlock(_, _)
    | Text(_)
    | InlineHtml(_, _)
    | Raw(_, _)
    | SoftBreak
    | HardBreak(_) => source_slice(source, origin)
    Bold(children, content_origin) =>
      render_emphasis(children, content_origin, "**")
    Italic(children, content_origin) =>
      render_emphasis(children, content_origin, "*")
    InlineCode(_, content_origin) if replaces(content_origin) =>
      if replacement_text == "" {
        ""
      } else {
        inline_code_markdown(replacement_text)
      }
    InlineCode(value, _) => inline_code_markdown(value)
    Link(children, destination, title, surface) =>
      render_target(children, destination, title, surface)
    Image(children, destination, title, surface) =>
      "!" + render_target(children, destination, title, surface)
    Autolink(_, display, destination, display_origin, destination_origin) => {
      let rendered = if replaces(display_origin) || replaces(destination_origin) {
        replacement_text
      } else if destination.has_prefix("mailto:") {
        display
      } else {
        destination
      }
      "<\{rendered}>"
    }
    // The caller only reaches this branch when target_origin is inside the
    // unsupported/recovered node's origin. Emit the replacement text rather
    // than a diagnostic comment so the edit is not silently lost.
    Unsupported(_) | Recovered(_, _) => replacement_text
  }
}

///|
/// Local-transform rewrite for IR text and span edits.
///
/// Unchanged document gaps and sibling nodes are copied from `source` by origin;
/// the block containing `target_origin` is re-rendered with `replacement_text`.
/// The target origin must come from the supplied IR (such as `origin`,
/// `content_origin`, or `destination_origin`).
pub fn local_transform_rewrite(
  ir : Node,
  source : String,
  target_origin~ : Origin,
  replacement_text~ : String,
) -> String {
  if ir.origin().contains(target_origin) {
    local_transform_render(ir, source, target_origin, replacement_text)
  } else {
    preserve_rewrite(ir, source)
  }
}
