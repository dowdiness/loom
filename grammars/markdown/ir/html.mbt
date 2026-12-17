///|
fn write_html_escaped_text(buf : StringBuilder, value : String) -> Unit {
  for ch in value {
    match ch {
      '&' => buf <+ "&amp;"
      '<' => buf <+ "&lt;"
      '>' => buf <+ "&gt;"
      '"' => buf <+ "&quot;"
      _ => buf.write_char(ch)
    }
  }
}

///|
fn markdown_ir_html_href_hex_digit(value : Int32) -> Char {
  if value < 10 {
    (value + 48).unsafe_to_char()
  } else {
    (value - 10 + 65).unsafe_to_char()
  }
}

///|
fn markdown_ir_html_write_percent_encoded_byte(
  buf : StringBuilder,
  value : Int32,
) -> Unit {
  buf.write_char('%')
  buf.write_char(markdown_ir_html_href_hex_digit(value >> 4))
  buf.write_char(markdown_ir_html_href_hex_digit(value & 0x0F))
}

///|
fn write_html_escaped_href(buf : StringBuilder, value : String) -> Unit {
  for ch in value {
    let codepoint = ch.to_int()
    match ch {
      '&' => buf <+ "&amp;"
      '\'' => buf <+ "&#x27;"
      'A'..<='Z'
      | 'a'..<='z'
      | '0'..<='9'
      | '-'
      | '.'
      | '_'
      | '~'
      | ':'
      | '/'
      | '?'
      | '#'
      | '@'
      | '!'
      | '$'
      | '*'
      | '+'
      | ','
      | ';'
      | '='
      | '('
      | ')'
      | '%' => buf.write_char(ch)
      _ if codepoint <= 0x7F =>
        markdown_ir_html_write_percent_encoded_byte(buf, codepoint)
      _ if codepoint <= 0x7FF => {
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0xC0 | (codepoint >> 6),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | (codepoint & 0x3F),
        )
      }
      _ if codepoint <= 0xFFFF => {
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0xE0 | (codepoint >> 12),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | ((codepoint >> 6) & 0x3F),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | (codepoint & 0x3F),
        )
      }
      _ => {
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0xF0 | (codepoint >> 18),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | ((codepoint >> 12) & 0x3F),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | ((codepoint >> 6) & 0x3F),
        )
        markdown_ir_html_write_percent_encoded_byte(
          buf,
          0x80 | (codepoint & 0x3F),
        )
      }
    }
  }
}

///|
#derive(Eq, Debug)
pub(all) enum RawHtmlPolicy {
  Escape
  Omit
  Reject
  Passthrough
}

///|
#derive(Eq, Debug)
pub enum RawHtmlSurface {
  RawHtmlBlock
  RawHtmlInline
}

///|
#non_exhaustive
#derive(Eq, Debug)
pub suberror HtmlRenderError {
  RawHtmlRejected(RawHtmlSurface, Origin)
}

///|
fn write_valid_raw_html(
  buf : StringBuilder,
  value : String,
  origin : Origin,
  surface : RawHtmlSurface,
  policy : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  match policy {
    Escape => write_html_escaped_text(buf, value)
    Omit => ()
    Reject => raise RawHtmlRejected(surface, origin)
    Passthrough => buf.write_string(value)
  }
}

///|
fn write_markdown_ir_nodes_html(
  buf : StringBuilder,
  children : ReadOnlyArray[Node],
  parent_list_spread~ : Bool,
  raw_html_policy~ : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  for child in children {
    write_markdown_ir_html(buf, child, parent_list_spread, raw_html_policy~)
  }
}

///|
fn write_markdown_ir_children_html(
  buf : StringBuilder,
  children : ReadOnlyArray[Node],
  raw_html_policy~ : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  write_markdown_ir_nodes_html(
    buf,
    children,
    parent_list_spread=false,
    raw_html_policy~,
  )
}

///|
fn markdown_ir_list_item_has_block_content(ir : Node) -> Bool {
  match ir.node {
    Paragraph(children, _) => children.length() > 0
    _ => true
  }
}

///|
fn write_markdown_ir_list_item_child_html(
  buf : StringBuilder,
  child : Node,
  render_paragraphs~ : Bool,
  raw_html_policy~ : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  match child.node {
    Paragraph(children, _) if !render_paragraphs || children.length() == 0 =>
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
    _ => write_markdown_ir_html(buf, child, false, raw_html_policy~)
  }
}

///|
fn markdown_ir_child_is_paragraph(ir : Node) -> Bool {
  ir.node is Paragraph(_, _)
}

///|
fn write_markdown_ir_list_item_children_html(
  buf : StringBuilder,
  children : ReadOnlyArray[Node],
  render_paragraphs~ : Bool,
  raw_html_policy~ : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  let mut previous_unwrapped_paragraph = false
  for child in children {
    let current_is_paragraph = markdown_ir_child_is_paragraph(child)
    if !render_paragraphs &&
      previous_unwrapped_paragraph &&
      !current_is_paragraph {
      buf <+ "\n"
    }
    write_markdown_ir_list_item_child_html(
      buf,
      child,
      render_paragraphs~,
      raw_html_policy~,
    )
    previous_unwrapped_paragraph = !render_paragraphs && current_is_paragraph
  }
}

///|
fn write_markdown_ir_html(
  buf : StringBuilder,
  ir : Node,
  parent_list_spread : Bool,
  raw_html_policy~ : RawHtmlPolicy,
) -> Unit raise HtmlRenderError {
  match ir.node {
    Document(children) =>
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
    Heading(depth, children, _) => {
      buf <+ "<h\{depth}>"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</h\{depth}>\n"
    }
    Paragraph(children, _) => {
      buf <+ "<p>"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</p>\n"
    }
    BlockQuote(children) => {
      buf <+ "<blockquote>\n"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</blockquote>\n"
    }
    UnorderedList(children, spread, _) => {
      buf <+ "<ul>\n"
      write_markdown_ir_nodes_html(
        buf,
        children,
        parent_list_spread=spread,
        raw_html_policy~,
      )
      buf <+ "</ul>\n"
    }
    OrderedList(children, spread, marker) => {
      match marker {
        Some(marker) if marker.start() != 1 =>
          buf <+ "<ol start=\"\{marker.start()}\">\n"
        _ => buf <+ "<ol>\n"
      }
      write_markdown_ir_nodes_html(
        buf,
        children,
        parent_list_spread=spread,
        raw_html_policy~,
      )
      buf <+ "</ol>\n"
    }
    ListItem(children, spread, _, _, task)
    | OrderedListItem(children, spread, _, _, task) => {
      let render_paragraphs = parent_list_spread || spread
      let has_block_content = children
        .iter()
        .any(markdown_ir_list_item_has_block_content)
      if render_paragraphs && has_block_content {
        buf <+ "<li>\n"
      } else {
        buf <+ "<li>"
      }
      match task {
        Some(task) =>
          if task.checked {
            buf <+ "<input type=\"checkbox\" disabled=\"\" checked=\"\" /> "
          } else {
            buf <+ "<input type=\"checkbox\" disabled=\"\" /> "
          }
        None => ()
      }
      write_markdown_ir_list_item_children_html(
        buf,
        children,
        render_paragraphs~,
        raw_html_policy~,
      )
      buf <+ "</li>\n"
    }
    CodeBlock(info, value, _) => {
      buf <+ "<pre><code"
      if info.length() > 0 {
        buf <+ " class=\"language-"
        write_html_escaped_text(buf, info)
        buf <+ "\""
      }
      buf <+ ">"
      if value.length() > 0 {
        write_html_escaped_text(buf, value)
        buf <+ "\n"
      }
      buf <+ "</code></pre>\n"
    }
    HtmlBlock(value, _) =>
      write_valid_raw_html(buf, value, ir.origin, RawHtmlBlock, raw_html_policy)
    ThematicBreak => buf <+ "<hr />\n"
    Text(value) | Raw(value, _) => write_html_escaped_text(buf, value)
    ReferenceLinkOpener => buf <+ "["
    SoftBreak(_) => buf <+ "\n"
    HardBreak(_, _) => buf <+ "<br />\n"
    Bold(children, _) => {
      buf <+ "<strong>"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</strong>"
    }
    Italic(children, _) => {
      buf <+ "<em>"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</em>"
    }
    InlineCode(value, _) => {
      buf <+ "<code>"
      write_html_escaped_text(buf, value)
      buf <+ "</code>"
    }
    Link(children, destination, title, _) => {
      buf <+ "<a href=\""
      write_html_escaped_href(buf, destination)
      buf <+ "\""
      if title is Some(title) {
        buf <+ " title=\""
        write_html_escaped_text(buf, title)
        buf <+ "\""
      }
      buf <+ ">"
      write_markdown_ir_children_html(buf, children, raw_html_policy~)
      buf <+ "</a>"
    }
    Image(children, destination, title, _) => {
      buf <+ "<img src=\""
      write_html_escaped_href(buf, destination)
      buf <+ "\" alt=\""
      write_html_escaped_text(buf, markdown_ir_plain_text(children))
      buf <+ "\""
      if title is Some(title) {
        buf <+ " title=\""
        write_html_escaped_text(buf, title)
        buf <+ "\""
      }
      buf <+ " />"
    }
    Autolink(_, display, destination, _, _) => {
      buf <+ "<a href=\""
      write_html_escaped_text(buf, destination)
      buf <+ "\">"
      write_html_escaped_text(buf, display)
      buf <+ "</a>"
    }
    InlineHtml(value, _) =>
      write_valid_raw_html(
        buf,
        value,
        ir.origin,
        RawHtmlInline,
        raw_html_policy,
      )
    Unsupported(message) => {
      buf <+ "<!-- unsupported MarkdownIR: "
      write_html_escaped_text(buf, message)
      buf <+ " -->"
    }
    Recovered(value, _) => write_html_escaped_text(buf, value)
  }
}

///|
/// CommonMark-style HTML rendering adapter for MarkdownIR with an explicit raw
/// HTML policy.
///
/// Unsupported IR renders as an escaped comment; recovered nodes carry exact
/// source and render as plain escaped text. Raises `HtmlRenderError` when
/// `raw_html_policy` is `Reject` and the document contains raw HTML.
pub fn to_html_checked(
  ir : Node,
  raw_html_policy : RawHtmlPolicy,
) -> String raise HtmlRenderError {
  let buf = StringBuilder()
  write_markdown_ir_html(buf, ir, false, raw_html_policy~)
  buf.to_string()
}

///|
/// Render MarkdownIR to CommonMark HTML with safe raw HTML escaping by default.
pub fn to_html(ir : Node) -> String {
  to_html_checked(ir, Escape) catch {
    _ => abort("Escape raw HTML policy cannot reject valid HTML")
  }
}

///|
pub extend HtmlRenderError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend HtmlRenderError with Eq::{equal, not_equal}

///|
pub extend RawHtmlPolicy with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RawHtmlPolicy with Eq::{equal, not_equal}

///|
pub extend RawHtmlSurface with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend RawHtmlSurface with Eq::{equal, not_equal}
