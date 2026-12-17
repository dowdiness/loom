///|
fn code_block_markdown(info : String, value : String) -> String {
  let mut max_run = 0
  let mut cur_run = 0
  for i = 0; i < value.length(); i = i + 1 {
    match value.code_unit_at(i).to_char() {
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
  fence + info + "\n" + value + "\n" + fence
}

///|
fn inline_code_markdown(value : String) -> String {
  let mut longest_run = 0
  let mut run = 0
  let mut has_non_space = false
  for ch in value {
    match ch {
      '`' => {
        run = run + 1
        if run > longest_run {
          longest_run = run
        }
        has_non_space = true
      }
      ' ' => run = 0
      _ => {
        run = 0
        has_non_space = true
      }
    }
  }
  let delimiter = "`".repeat(longest_run + 1)
  let boundary_spaces = value.has_prefix(" ") &&
    value.has_suffix(" ") &&
    has_non_space
  let padding = if value.has_prefix("`") ||
    value.has_suffix("`") ||
    boundary_spaces {
    " "
  } else {
    ""
  }
  delimiter + padding + value + padding + delimiter
}

///|
fn markdown_link_title_suffix(title : String?) -> String {
  match title {
    Some(title) => {
      let buf = StringBuilder::StringBuilder()
      buf.write_string(" \"")
      for ch in title {
        if ch == '\\' || ch == '"' {
          buf.write_char('\\')
        }
        buf.write_char(ch)
      }
      buf.write_char('"')
      buf.to_string()
    }
    None => ""
  }
}

///|
fn indent_canonical_block(text : String, indent : String) -> String {
  text.split("\n").map(line => indent + line.to_owned()).join("\n")
}

///|
fn boundary_preserving_list_marker(
  previous_marker : @token.UnorderedListMarker,
  surface_marker : @token.UnorderedListMarker?,
) -> @token.UnorderedListMarker {
  match surface_marker {
    Some(marker) if marker != previous_marker => marker
    _ =>
      match previous_marker {
        Dash => Plus
        Star | Plus => Dash
      }
  }
}
