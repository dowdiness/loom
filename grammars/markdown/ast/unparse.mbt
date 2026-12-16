///|
/// Serialize inline AST back to Markdown source text.
/// Uses a shared StringBuilder to avoid intermediate string allocations
/// at each nesting level (bold inside link, etc.).
fn inline_text_to(inlines : ReadOnlyArray[Inline], buf : StringBuilder) -> Unit {
  for item in inlines {
    match item {
      Text(s) => buf.write_string(s)
      Bold(children) => {
        buf.write_string("**")
        inline_text_to(children, buf)
        buf.write_string("**")
      }
      Italic(children) => {
        buf.write_string("*")
        inline_text_to(children, buf)
        buf.write_string("*")
      }
      InlineCode(s) => {
        buf.write_string("`")
        buf.write_string(s)
        buf.write_string("`")
      }
      Link(children, url) => {
        buf.write_string("[")
        inline_text_to(children, buf)
        buf.write_string("](")
        buf.write_string(url)
        buf.write_string(")")
      }
      Error(msg) => buf.write_string("<error: " + msg + ">")
    }
  }
}

///|
fn inline_text(inlines : ReadOnlyArray[Inline]) -> String {
  let buf = StringBuilder()
  inline_text_to(inlines, buf)
  buf.to_string()
}

///|
fn ordered_marker_text(
  marker : @token.OrderedListMarker?,
  fallback_start : Int32,
  fallback_delimiter : @token.OrderedListDelimiter,
) -> String {
  match marker {
    Some(marker) => marker.text()
    None => fallback_start.to_string() + fallback_delimiter.text()
  }
}

///|
pub fn Block::unparse(self : Block) -> String {
  match self {
    Document(blocks) => {
      // Separate blocks with blank lines so paragraphs don't merge
      let parts = blocks.map(b => b.unparse())
      parts.join("\n\n")
    }
    Heading(n, inlines) => "#".repeat(n) + " " + inline_text(inlines)
    Paragraph(inlines) => inline_text(inlines)
    UnorderedList(items) => items.map(item => item.unparse()).join("\n")
    OrderedList(items, marker) => {
      let start = match marker {
        Some(marker) => marker.start()
        None => 1
      }
      let delimiter = match marker {
        Some(marker) => marker.delimiter()
        None => Period
      }
      items
      .mapi((index, item) => {
        match item {
          OrderedListItem(inlines, item_marker) =>
            ordered_marker_text(item_marker, start + index, delimiter) +
            " " +
            inline_text(inlines)
          _ => item.unparse()
        }
      })
      .join("\n")
    }
    UnorderedListItem(inlines) => "- " + inline_text(inlines)
    OrderedListItem(inlines, marker) =>
      ordered_marker_text(marker, 1, Period) + " " + inline_text(inlines)
    CodeBlock(info, code) => {
      // Compute fence width: must be longer than any backtick run in code
      let mut max_run = 0
      let mut cur_run = 0
      for i = 0; i < code.length(); i = i + 1 {
        match code.code_unit_at(i).to_char() {
          Some('`') => {
            cur_run = cur_run + 1
            if cur_run > max_run {
              max_run = cur_run
            }
          }
          _ => cur_run = 0
        }
      }
      let fence_width = if max_run >= 3 { max_run + 1 } else { 3 }
      let fence = "`".repeat(fence_width)
      fence + info + "\n" + code + "\n" + fence
    }
    HtmlBlock(s) => s
    Error(msg) => "<error: " + msg + ">"
  }
}

///|
pub fn Inline::unparse(self : Inline) -> String {
  inline_text([self])
}
