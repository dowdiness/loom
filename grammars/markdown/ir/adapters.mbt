///|
fn origin_json(origin : Origin) -> Json {
  { "start": origin.start, "end": origin.end }
}

///|
fn diagnostics_json(
  diagnostics : ReadOnlyArray[@diagnostic.Diagnostic],
) -> Json {
  Json::array(
    Array::from_iter(
      diagnostics.iter().map(diagnostic => Json::string(diagnostic.format())),
    ),
  )
}

///|
fn unist_point_json(point : @diagnostic.LineCol, offset : Int32) -> Json {
  { "line": point.line + 1, "column": point.column + 1, "offset": offset }
}

///|
fn unist_position_json(
  origin : Origin,
  line_index : @diagnostic.LineIndex,
) -> Json {
  let range = line_index.line_range(origin.start, origin.end)
  {
    "start": unist_point_json(range.start, origin.start),
    "end": unist_point_json(range.end, origin.end),
  }
}

///|
priv struct MdastPositionContext {
  line_index : @diagnostic.LineIndex
  source : String
}

///|
fn origin_without_trailing_line_endings(
  origin : Origin,
  source : String,
) -> Origin {
  let mut trimmed_end = origin.end
  while trimmed_end > origin.start {
    let text = source_slice_between(source, origin.start, trimmed_end)
    if text.has_suffix("\r\n") {
      trimmed_end = trimmed_end - 2
    } else if text.has_suffix("\r") || text.has_suffix("\n") {
      trimmed_end = trimmed_end - 1
    } else {
      break
    }
  }
  Origin(start=origin.start, end=trimmed_end)
}

///|
fn code_fence_close_marker_end(
  origin : Origin,
  source : String,
) -> Int32? {
  match
    @line_metrics.code_fence_close_line_start(
      source,
      origin.start,
      origin.end,
    ) {
    Some(line_start) =>
      Some(
        @line_metrics.line_end_offset(source, line_start, limit=origin.end),
      )
    None => None
  }
}

///|
fn code_block_mdast_position_origin(
  origin : Origin,
  source : String,
) -> Origin {
  match code_fence_close_marker_end(origin, source) {
    Some(end) => Origin(start=origin.start, end~)
    None => origin
  }
}

///|
fn mdast_position_origin(
  ir : Node,
  context : MdastPositionContext,
) -> Origin {
  match ir.node {
    Heading(_, _, _)
    | Paragraph(_, _)
    | BlockQuote(_)
    | UnorderedList(_, _, _)
    | OrderedList(_, _, _)
    | ListItem(_, _, _, _, _)
    | OrderedListItem(_, _, _, _, _) =>
      origin_without_trailing_line_endings(ir.origin(), context.source)
    CodeBlock(_, _, _) =>
      code_block_mdast_position_origin(ir.origin(), context.source)
    ThematicBreak =>
      origin_without_trailing_line_endings(ir.origin(), context.source)
    _ => ir.origin()
  }
}

///|
fn mdast_json_with_position(
  json : Json,
  origin : Origin,
  context : MdastPositionContext?,
) -> Json {
  guard context is Some(position_context) else { return json }
  match json {
    Object(fields) => {
      fields.set(
        "position",
        unist_position_json(origin, position_context.line_index),
      )
      Json::object(fields)
    }
    _ => json
  }
}

///|
fn mdast_json_with_optional_spread(json : Json, spread : Bool) -> Json {
  guard spread else { return json }
  match json {
    Object(fields) => {
      fields.set("spread", true)
      Json::object(fields)
    }
    _ => json
  }
}

///|
fn mdast_json_with_optional_checked(
  json : Json,
  task : Task?,
) -> Json {
  guard task is Some(task) else { return json }
  match json {
    Object(fields) => {
      fields.set("checked", Json::boolean(task.checked))
      Json::object(fields)
    }
    _ => json
  }
}

///|
fn mdast_json_with_optional_ordered_start(
  json : Json,
  marker : @token.OrderedListMarker?,
) -> Json {
  guard marker is Some(marker) && marker.start() != 1 else { return json }
  match json {
    Object(fields) => {
      fields.set("start", Json::number(marker.start().to_double()))
      Json::object(fields)
    }
    _ => json
  }
}

///|
fn mdast_children_json(
  children : ReadOnlyArray[Node],
  context : MdastPositionContext?,
) -> Array[Json] {
  match context {
    Some(_) =>
      Array::from_iter(
        children.iter().map(child => markdown_ir_to_mdast_json(child, context)),
      )
    None => {
      let json_children : Array[Json] = []
      let pending_text = StringBuilder()
      fn flush_text() -> Unit {
        let text = pending_text.to_string()
        if text.length() > 0 {
          json_children.push({ "type": "text", "value": text })
          pending_text.reset()
        }
      }
      for child in children {
        match child.node {
          Text(value) => pending_text.write_string(value)
          SoftBreak(_) => pending_text.write_char('\n')
          HardBreak(_, _) => {
            flush_text()
            json_children.push(markdown_ir_to_mdast_json(child, None))
          }
          _ => {
            flush_text()
            json_children.push(markdown_ir_to_mdast_json(child, None))
          }
        }
      }
      flush_text()
      json_children
    }
  }
}

///|
fn markdown_ir_to_mdast_json(
  ir : Node,
  context : MdastPositionContext?,
) -> Json {
  let json : Json = match ir.node {
    Document(children) =>
      { "type": "root", "children": mdast_children_json(children, context) }
    Heading(depth, children, _) =>
      {
        "type": "heading",
        "depth": depth,
        "children": mdast_children_json(children, context),
      }
    Paragraph(children, _) =>
      {
        "type": "paragraph",
        "children": mdast_children_json(children, context),
      }
    BlockQuote(children) =>
      {
        "type": "blockquote",
        "children": mdast_children_json(children, context),
      }
    UnorderedList(children, spread, _) =>
      mdast_json_with_optional_spread(
        {
          "type": "list",
          "ordered": false,
          "children": mdast_children_json(children, context),
        },
        spread,
      )
    OrderedList(children, spread, marker) =>
      mdast_json_with_optional_spread(
        mdast_json_with_optional_ordered_start(
          {
            "type": "list",
            "ordered": true,
            "children": mdast_children_json(children, context),
          },
          marker,
        ),
        spread,
      )
    ListItem(children, spread, _, _, task)
    | OrderedListItem(children, spread, _, _, task) =>
      mdast_json_with_optional_checked(
        mdast_json_with_optional_spread(
          {
            "type": "listItem",
            "children": mdast_children_json(children, context),
          },
          spread,
        ),
        task,
      )
    CodeBlock(info, value, _) =>
      if info.length() > 0 {
        { "type": "code", "lang": info, "value": value }
      } else {
        { "type": "code", "value": value }
      }
    HtmlBlock(value, _) => { "type": "html", "value": value }
    ThematicBreak => { "type": "thematicBreak" }
    Text(value) => { "type": "text", "value": value }
    SoftBreak(_) => { "type": "text", "value": "\n" }
    HardBreak(_, _) => { "type": "break" }
    Bold(children, _) =>
      { "type": "strong", "children": mdast_children_json(children, context) }
    Italic(children, _) =>
      { "type": "emphasis", "children": mdast_children_json(children, context) }
    InlineCode(value, _) => { "type": "inlineCode", "value": value }
    Link(children, destination, title, _) =>
      match title {
        Some(title) =>
          {
            "type": "link",
            "url": destination,
            "title": title,
            "children": mdast_children_json(children, context),
          }
        None =>
          {
            "type": "link",
            "url": destination,
            "children": mdast_children_json(children, context),
          }
      }
    Image(children, destination, title, _) =>
      match title {
        Some(title) =>
          {
            "type": "image",
            "url": destination,
            "title": title,
            "alt": markdown_ir_plain_text(children),
          }
        None =>
          {
            "type": "image",
            "url": destination,
            "alt": markdown_ir_plain_text(children),
          }
      }
    Autolink(_, display, destination, display_origin, _) =>
      {
        "type": "link",
        "url": destination,
        "children": [
          mdast_json_with_position(
            { "type": "text", "value": display },
            display_origin.unwrap_or(ir.origin()),
            context,
          ),
        ],
      }
    InlineHtml(value, _) => { "type": "html", "value": value }
    Unsupported(message) => { "type": "mdastUnsupported", "value": message }
    Raw(value, diagnostics) =>
      {
        "type": "mdastRaw",
        "value": value,
        "origin": origin_json(ir.origin()),
        "diagnostics": diagnostics_json(diagnostics),
      }
    Recovered(value, diagnostics) =>
      {
        "type": "mdastRecovered",
        "value": value,
        "origin": origin_json(ir.origin()),
        "diagnostics": diagnostics_json(diagnostics),
      }
  }
  mdast_json_with_position(
    json,
    match context {
      Some(position_context) => mdast_position_origin(ir, position_context)
      None => ir.origin()
    },
    context,
  )
}

///|
/// Export MarkdownIR to mdast-shaped JSON, optionally including unist `position`
/// objects derived from `source`.
pub fn to_mdast_json(ir : Node, source? : String) -> Json {
  match source {
    Some(source) => {
      guard ir.origin().end <= source.length() else {
        abort("MarkdownIR position export source does not cover IR origin")
      }
      markdown_ir_to_mdast_json(
        ir,
        Some({ line_index: @diagnostic.LineIndex(source), source, }),
      )
    }
    None => markdown_ir_to_mdast_json(ir, None)
  }
}
