///|
/// Opaque MarkdownIR kinds that the checked canonical formatter cannot prove
/// semantically round-trippable.
#derive(Eq, Debug)
pub enum CanonicalOpaqueKind {
  Raw
  Recovered
  Unsupported
}

///|
/// Structured failure returned by checked canonical MarkdownIR formatting.
#non_exhaustive
#derive(Eq, Debug)
pub suberror CanonicalFormatFailure {
  ExpectedDocument
  OpaqueNode(CanonicalOpaqueKind, Origin?)
  Unrepresentable
  SearchLimitExceeded(observed~ : Int32, limit~ : Int32)
}

///|
#derive(Eq, Debug)
priv enum CanonicalSemantic {
  SemanticDocument(Array[CanonicalSemantic])
  SemanticHeading(Int32, Array[CanonicalSemantic])
  SemanticParagraph(Array[CanonicalSemantic])
  SemanticBlockQuote(Array[CanonicalSemantic])
  SemanticUnorderedList(Array[CanonicalSemantic], Bool)
  SemanticOrderedList(Array[CanonicalSemantic], Bool, Int32)
  SemanticListItem(Array[CanonicalSemantic], Bool, Bool?)
  SemanticOrderedListItem(Array[CanonicalSemantic], Bool, Bool?)
  SemanticCodeBlock(String, String)
  SemanticHtmlBlock(String)
  SemanticThematicBreak
  SemanticText(String)
  SemanticBold(Array[CanonicalSemantic])
  SemanticItalic(Array[CanonicalSemantic])
  SemanticInlineCode(String)
  SemanticLink(Array[CanonicalSemantic], String, String?)
  SemanticImage(Array[CanonicalSemantic], String, String?)
  SemanticAutolink(AutolinkKind, String, String)
  SemanticInlineHtml(String)
  SemanticSoftBreak
  SemanticHardBreak
}

///|
fn canonical_semantic_children(
  children : ReadOnlyArray[Node],
) -> Array[CanonicalSemantic]? {
  let result : Array[CanonicalSemantic] = []
  let text_buf = StringBuilder::StringBuilder()
  let mut has_text = false
  for child in children {
    match child.node {
      Text(value) => {
        text_buf.write_string(value)
        has_text = true
      }
      _ => {
        if has_text {
          result.push(SemanticText(text_buf.to_string()))
          text_buf.reset()
          has_text = false
        }
        match canonical_semantic(child) {
          Some(semantic) => result.push(semantic)
          None => return None
        }
      }
    }
  }
  if has_text {
    result.push(SemanticText(text_buf.to_string()))
  }
  Some(result)
}

///|
fn canonical_semantic(ir : Node) -> CanonicalSemantic? {
  match ir.node {
    Document(children) =>
      canonical_semantic_children(children).map(c => SemanticDocument(c))
    Heading(depth, children, _) =>
      canonical_semantic_children(children).map(c => SemanticHeading(depth, c))
    Paragraph(children, _) =>
      canonical_semantic_children(children).map(c => SemanticParagraph(c))
    BlockQuote(children) =>
      canonical_semantic_children(children).map(c => SemanticBlockQuote(c))
    UnorderedList(children, spread, _) =>
      canonical_semantic_children(children).map(c => {
        SemanticUnorderedList(c, spread)
      })
    OrderedList(children, spread, marker) => {
      let start = marker.map_or(1, marker => marker.start())
      canonical_semantic_children(children).map(c => {
        SemanticOrderedList(c, spread, start)
      })
    }
    ListItem(children, spread, _, _, task) =>
      canonical_semantic_children(children).map(c => {
        SemanticListItem(c, spread, task.map(task => task.checked))
      })
    OrderedListItem(children, spread, _, _, task) =>
      canonical_semantic_children(children).map(c => {
        SemanticOrderedListItem(c, spread, task.map(task => task.checked))
      })
    CodeBlock(value, kind, _) => {
      let info = match kind {
        Indented => ""
        Fenced(info~, ..) => info
      }
      Some(SemanticCodeBlock(info, value))
    }
    HtmlBlock(value, _) => Some(SemanticHtmlBlock(value))
    ThematicBreak => Some(SemanticThematicBreak)
    Text(value) => Some(SemanticText(value))
    Bold(children, _) =>
      canonical_semantic_children(children).map(c => SemanticBold(c))
    Italic(children, _) =>
      canonical_semantic_children(children).map(c => SemanticItalic(c))
    InlineCode(value, _) => Some(SemanticInlineCode(value))
    Link(children, destination, title, _) =>
      canonical_semantic_children(children).map(c => {
        SemanticLink(c, destination, title)
      })
    Image(children, destination, title, _) =>
      canonical_semantic_children(children).map(c => {
        SemanticImage(c, destination, title)
      })
    Autolink(kind, display, destination, _, _) =>
      Some(SemanticAutolink(kind, display, destination))
    InlineHtml(value, _) => Some(SemanticInlineHtml(value))
    SoftBreak => Some(SemanticSoftBreak)
    HardBreak(_) => Some(SemanticHardBreak)
    Unsupported(_) | Raw(_, _) | Recovered(_, _) => None
  }
}

///|
fn first_canonical_opaque(ir : Node) -> (CanonicalOpaqueKind, Origin?)? {
  match ir.node {
    Raw(_, _) => return Some((CanonicalOpaqueKind::Raw, Some(ir.origin)))
    Recovered(_, _) =>
      return Some((CanonicalOpaqueKind::Recovered, Some(ir.origin)))
    Unsupported(_) =>
      return Some((CanonicalOpaqueKind::Unsupported, Some(ir.origin)))
    _ => ()
  }
  match ir.node {
    Document(children)
    | Heading(_, children, _)
    | Paragraph(children, _)
    | BlockQuote(children)
    | UnorderedList(children, _, _)
    | OrderedList(children, _, _)
    | ListItem(children, _, _, _, _)
    | OrderedListItem(children, _, _, _, _)
    | Bold(children, _)
    | Italic(children, _)
    | Link(children, _, _, _)
    | Image(children, _, _, _) =>
      for child in children {
        match first_canonical_opaque(child) {
          Some(found) => return Some(found)
          None => ()
        }
      }
    CodeBlock(_, _, _)
    | HtmlBlock(_, _)
    | ThematicBreak
    | Text(_)
    | InlineCode(_, _)
    | Autolink(_, _, _, _, _)
    | InlineHtml(_, _)
    | SoftBreak
    | HardBreak(_)
    | Unsupported(_)
    | Raw(_, _)
    | Recovered(_, _) => ()
  }
  None
}

///|
#valtype
priv struct CanonicalFormatLimits {
  max_container_candidates : Int32
  max_container_expansions : Int32
  max_document_candidates_per_container : Int32
  max_document_expansions_per_container : Int32
}

///|
const MARKDOWN_CANONICAL_CONTAINER_CANDIDATE_LIMIT = 256

///|
const MARKDOWN_CANONICAL_CONTAINER_EXPANSION_LIMIT = 512

///|
const MARKDOWN_CANONICAL_DOCUMENT_CANDIDATES_PER_CONTAINER = 256

///|
const MARKDOWN_CANONICAL_DOCUMENT_EXPANSIONS_PER_CONTAINER = 512

///|
fn canonical_default_limits() -> CanonicalFormatLimits {
  canonical_limits(
    max_container_candidates=MARKDOWN_CANONICAL_CONTAINER_CANDIDATE_LIMIT,
    max_container_expansions=MARKDOWN_CANONICAL_CONTAINER_EXPANSION_LIMIT,
    max_document_candidates_per_container=MARKDOWN_CANONICAL_DOCUMENT_CANDIDATES_PER_CONTAINER,
    max_document_expansions_per_container=MARKDOWN_CANONICAL_DOCUMENT_EXPANSIONS_PER_CONTAINER,
  )
}

///|
fn canonical_limits(
  max_container_candidates~ : Int32,
  max_container_expansions~ : Int32,
  max_document_candidates_per_container~ : Int32,
  max_document_expansions_per_container~ : Int32,
) -> CanonicalFormatLimits {
  guard max_container_candidates > 0 &&
    max_container_expansions > 0 &&
    max_document_candidates_per_container > 0 &&
    max_document_expansions_per_container > 0 else {
    abort("canonical formatting limits must be positive")
  }
  {
    max_container_candidates,
    max_container_expansions,
    max_document_candidates_per_container,
    max_document_expansions_per_container,
  }
}

///|
priv struct CanonicalChoiceAlternative {
  value : String
  growth : Int32
  encoding_rank : Int32
  marker_rank : Int32
}

///|
fn canonical_choice(
  value : String,
  growth~ : Int32 = 0,
  encoding_rank~ : Int32 = 0,
  marker_rank~ : Int32 = 0,
) -> CanonicalChoiceAlternative {
  { value, growth, encoding_rank, marker_rank, }
}

///|
fn canonical_append_choice(
  choices : Array[CanonicalChoiceAlternative],
  choice : CanonicalChoiceAlternative,
) -> Unit {
  if !choices.any(existing => existing.value == choice.value) {
    choices.push(choice)
  }
}

///|
fn canonical_hex_digit(value : Int32) -> Char {
  match value {
    0 => '0'
    1 => '1'
    2 => '2'
    3 => '3'
    4 => '4'
    5 => '5'
    6 => '6'
    7 => '7'
    8 => '8'
    9 => '9'
    10 => 'a'
    11 => 'b'
    12 => 'c'
    13 => 'd'
    14 => 'e'
    15 => 'f'
    _ => abort("hex digit out of range")
  }
}

///|
fn canonical_write_numeric_reference(buf : StringBuilder, ch : Char) -> Unit {
  let code = ch.to_int()
  buf.write_string("&#x")
  if code >= 16 {
    buf.write_char(canonical_hex_digit(code / 16))
  }
  buf.write_char(canonical_hex_digit(code % 16))
  buf.write_char(';')
}

///|
fn canonical_backslash_text(value : String) -> String {
  let buf = StringBuilder::StringBuilder()
  for ch in value {
    if ch.is_ascii_punctuation() {
      buf.write_char('\\')
    }
    buf.write_char(ch)
  }
  buf.to_string()
}

///|
fn canonical_reference_sensitive(ch : Char) -> Bool {
  match ch {
    '*' | '_' | '`' | '[' | ']' | '(' | ')' | '!' | '\\' | '&' | '<' | '>' =>
      true
    _ => false
  }
}

///|
fn canonical_reference_text(value : String) -> String {
  let buf = StringBuilder::StringBuilder()
  for ch in value {
    if canonical_reference_sensitive(ch) {
      canonical_write_numeric_reference(buf, ch)
    } else {
      buf.write_char(ch)
    }
  }
  buf.to_string()
}

///|
fn canonical_compare_choice(
  left : CanonicalChoiceAlternative,
  right : CanonicalChoiceAlternative,
) -> Int32 {
  let growth = left.growth.compare(right.growth)
  if growth != 0 {
    return growth
  }
  let encoding = left.encoding_rank.compare(right.encoding_rank)
  if encoding != 0 {
    return encoding
  }
  let marker = left.marker_rank.compare(right.marker_rank)
  if marker != 0 {
    return marker
  }
  String::compare(left.value, right.value)
}

///|
fn canonical_text_choices(value : String) -> Array[CanonicalChoiceAlternative] {
  let choices = [canonical_choice(value)]
  let escaped = canonical_backslash_text(value)
  canonical_append_choice(
    choices,
    canonical_choice(
      escaped,
      growth=escaped.length() - value.length(),
      encoding_rank=1,
    ),
  )
  let referenced = canonical_reference_text(value)
  canonical_append_choice(
    choices,
    canonical_choice(
      referenced,
      growth=referenced.length() - value.length(),
      encoding_rank=2,
    ),
  )
  choices.sort_by(canonical_compare_choice)
  choices
}

///|
fn canonical_italic_choices() -> Array[CanonicalChoiceAlternative] {
  [canonical_choice("*"), canonical_choice("_", marker_rank=1)]
}

///|
fn canonical_bold_choices() -> Array[CanonicalChoiceAlternative] {
  [canonical_choice("**"), canonical_choice("__", marker_rank=1)]
}

///|
priv struct CanonicalChoicePlan {
  containers : Array[Array[Int32]]
  container_nodes : Array[Node]
  radices : Array[Int32]
  site_container_indices : Array[Int32]
}

///|
fn collect_inline_choice_radices(ir : Node, radices : Array[Int32]) -> Unit {
  match ir.node {
    Text(value) => {
      let count = canonical_text_choices(value).length()
      if count > 1 {
        radices.push(count)
      }
    }
    Bold(children, _) => {
      radices.push(2)
      for child in children {
        collect_inline_choice_radices(child, radices)
      }
    }
    Italic(children, _) => {
      radices.push(2)
      for child in children {
        collect_inline_choice_radices(child, radices)
      }
    }
    Link(children, _, _, _) =>
      for child in children {
        collect_inline_choice_radices(child, radices)
      }
    Image(children, _, _, _) =>
      for child in children {
        collect_inline_choice_radices(child, radices)
      }
    InlineCode(_, _)
    | Autolink(_, _, _, _, _)
    | InlineHtml(_, _)
    | SoftBreak
    | HardBreak(_) => ()
    Document(_)
    | Heading(_, _, _)
    | Paragraph(_, _)
    | BlockQuote(_)
    | UnorderedList(_, _, _)
    | OrderedList(_, _, _)
    | ListItem(_, _, _, _, _)
    | OrderedListItem(_, _, _, _, _)
    | CodeBlock(_, _, _)
    | HtmlBlock(_, _)
    | ThematicBreak
    | Unsupported(_)
    | Raw(_, _)
    | Recovered(_, _) => ()
  }
}

///|
fn collect_block_choice_containers(
  ir : Node,
  containers : Array[Array[Int32]],
  container_nodes : Array[Node],
) -> Unit {
  match ir.node {
    Heading(_, children, _) | Paragraph(children, _) => {
      let radices : Array[Int32] = []
      for child in children {
        collect_inline_choice_radices(child, radices)
      }
      containers.push(radices)
      container_nodes.push(ir)
    }
    Document(children)
    | BlockQuote(children)
    | UnorderedList(children, _, _)
    | OrderedList(children, _, _)
    | ListItem(children, _, _, _, _)
    | OrderedListItem(children, _, _, _, _) =>
      for child in children {
        collect_block_choice_containers(child, containers, container_nodes)
      }
    Text(_)
    | Bold(_, _)
    | Italic(_, _)
    | InlineCode(_, _)
    | Link(_, _, _, _)
    | Image(_, _, _, _)
    | Autolink(_, _, _, _, _)
    | InlineHtml(_, _)
    | SoftBreak
    | HardBreak(_) => {
      let radices : Array[Int32] = []
      collect_inline_choice_radices(ir, radices)
      containers.push(radices)
      container_nodes.push(ir)
    }
    CodeBlock(_, _, _)
    | HtmlBlock(_, _)
    | ThematicBreak
    | Unsupported(_)
    | Raw(_, _)
    | Recovered(_, _) => ()
  }
}

///|
fn canonical_choice_plan(ir : Node) -> CanonicalChoicePlan {
  let containers : Array[Array[Int32]] = []
  let container_nodes : Array[Node] = []
  collect_block_choice_containers(ir, containers, container_nodes)
  let radices : Array[Int32] = []
  let site_container_indices : Array[Int32] = []
  for container_index, container in containers {
    for radix in container {
      radices.push(radix)
      site_container_indices.push(container_index)
    }
  }
  { containers, container_nodes, radices, site_container_indices, }
}

///|
fn canonical_limited_product(
  left : Int32,
  right : Int32,
  limit : Int32,
) -> Int32 {
  if left > limit / right {
    limit + 1
  } else {
    left * right
  }
}

///|
fn canonical_document_search_limits(
  plan : CanonicalChoicePlan,
  limits : CanonicalFormatLimits,
) -> (Int32, Int32) {
  let container_count = if plan.containers.length() > 0 {
    plan.containers.length()
  } else {
    1
  }
  let document_candidate_limit = canonical_limited_product(
    limits.max_document_candidates_per_container,
    container_count,
    2147483646,
  )
  let document_expansion_limit = canonical_limited_product(
    limits.max_document_expansions_per_container,
    container_count,
    2147483646,
  )
  (document_candidate_limit, document_expansion_limit)
}

///|
priv struct CanonicalAssignmentReader {
  assignment : Array[Int32]
  mut index : Int32
  mut growth : Int32
  mut encoding_rank : Int32
  mut marker_rank : Int32
}

///|
fn CanonicalAssignmentReader::CanonicalAssignmentReader(
  assignment : Array[Int32],
) -> CanonicalAssignmentReader {
  { assignment, index: 0, growth: 0, encoding_rank: 0, marker_rank: 0, }
}

///|
fn CanonicalAssignmentReader::choose(
  self : CanonicalAssignmentReader,
  choices : Array[CanonicalChoiceAlternative],
) -> String {
  guard choices.length() > 0 else {
    abort("canonical choice list must not be empty")
  }
  let selected = if choices.length() == 1 {
    0
  } else {
    let selected = match self.assignment.get(self.index) {
      Some(selected) => selected
      None => abort("canonical assignment ended before rendering completed")
    }
    self.index = self.index + 1
    selected
  }
  guard selected >= 0 && selected < choices.length() else {
    abort("canonical assignment choice is out of range")
  }
  let choice = choices[selected]
  self.growth = self.growth + choice.growth
  self.encoding_rank = self.encoding_rank + choice.encoding_rank
  self.marker_rank = self.marker_rank + choice.marker_rank
  choice.value
}

///|
fn canonical_candidate_inline_text(
  children : ReadOnlyArray[Node],
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder::StringBuilder()
  for child in children {
    buf.write_string(
      canonical_candidate_format_with_list_marker(child, Dash, reader),
    )
  }
  buf.to_string()
}

///|
fn canonical_candidate_nested_flow_child(
  child : Node,
  list_marker : @token.UnorderedListMarker,
  previous_nested_marker : @token.UnorderedListMarker?,
  reader : CanonicalAssignmentReader,
) -> (String, @token.UnorderedListMarker?) {
  let (marker, next_previous) = match child.node {
    UnorderedList(_, _, surface_marker) => {
      let marker = match previous_nested_marker {
        Some(previous_marker) =>
          boundary_preserving_list_marker(previous_marker, surface_marker)
        None => list_marker
      }
      (marker, Some(marker))
    }
    _ => (list_marker, None)
  }
  let buf = StringBuilder::StringBuilder()
  buf.write_char('\n')
  buf.write_string(
    indent_canonical_block(
      canonical_candidate_format_with_list_marker(child, marker, reader),
      "  ",
    ),
  )
  (buf.to_string(), next_previous)
}

///|
fn canonical_candidate_nested_flow_children(
  children : ArrayView[Node],
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder::StringBuilder()
  let mut previous_nested_marker : @token.UnorderedListMarker? = None
  for child in children {
    let (rendered, next_previous) = canonical_candidate_nested_flow_child(
      child, list_marker, previous_nested_marker, reader,
    )
    buf.write_string(rendered)
    previous_nested_marker = next_previous
  }
  buf.to_string()
}

///|
fn canonical_candidate_list_item_flow(
  marker_text : String,
  children : ReadOnlyArray[Node],
  task : Task?,
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder::StringBuilder()
  buf.write_string(marker_text)
  buf.write_char(' ')
  match task {
    Some(task) => buf.write_string(if task.checked { "[x] " } else { "[ ] " })
    None => ()
  }
  match children {
    [] => ()
    [first, .. rest] => {
      buf.write_string(
        canonical_candidate_format_with_list_marker(first, list_marker, reader),
      )
      buf.write_string(
        canonical_candidate_nested_flow_children(rest, list_marker, reader),
      )
    }
  }
  buf.to_string()
}

///|
fn canonical_candidate_list_children(
  children : ReadOnlyArray[Node],
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder::StringBuilder()
  for index, child in children {
    if index > 0 {
      buf.write_char('\n')
    }
    buf.write_string(
      canonical_candidate_format_with_list_marker(child, list_marker, reader),
    )
  }
  buf.to_string()
}

///|
fn canonical_candidate_document_format(
  children : ReadOnlyArray[Node],
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder::StringBuilder()
  let mut previous_list_marker : @token.UnorderedListMarker? = None
  for index, child in children {
    if index > 0 {
      buf.write_string("\n\n")
    }
    match child.node {
      UnorderedList(_, _, surface_marker) => {
        let marker = match previous_list_marker {
          Some(previous_marker) =>
            boundary_preserving_list_marker(previous_marker, surface_marker)
          None => Dash
        }
        buf.write_string(
          canonical_candidate_format_with_list_marker(child, marker, reader),
        )
        previous_list_marker = Some(marker)
      }
      OrderedList(_, _, _) => {
        buf.write_string(
          canonical_candidate_format_with_list_marker(child, Dash, reader),
        )
        previous_list_marker = None
      }
      _ => {
        buf.write_string(
          canonical_candidate_format_with_list_marker(child, Dash, reader),
        )
        previous_list_marker = None
      }
    }
  }
  buf.to_string()
}

///|
fn canonical_candidate_format_with_list_marker(
  ir : Node,
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  match ir.node {
    Document(children) => canonical_candidate_document_format(children, reader)
    Heading(depth, children, _) => {
      let buf = StringBuilder::StringBuilder()
      buf.write_string("#".repeat(depth))
      buf.write_char(' ')
      buf.write_string(canonical_candidate_inline_text(children, reader))
      buf.to_string()
    }
    Paragraph(children, _) => canonical_candidate_inline_text(children, reader)
    BlockQuote(children) =>
      indent_canonical_block(
        canonical_candidate_document_format(children, reader),
        "> ",
      )
    UnorderedList(children, _, _) =>
      canonical_candidate_list_children(children, list_marker, reader)
    OrderedList(children, _, _) =>
      canonical_candidate_list_children(children, list_marker, reader)
    ListItem(children, _, _, _, task) =>
      canonical_candidate_list_item_flow(
        list_marker.text(),
        children,
        task,
        list_marker,
        reader,
      )
    OrderedListItem(children, _, _, marker, task) => {
      let marker_text = match marker {
        Some(marker) => marker.text()
        None => "1."
      }
      canonical_candidate_list_item_flow(
        marker_text, children, task, list_marker, reader,
      )
    }
    CodeBlock(value, kind, _) => {
      let info = match kind {
        Indented => ""
        Fenced(info~, ..) => info
      }
      code_block_markdown(info, value)
    }
    HtmlBlock(value, _) => value
    ThematicBreak => "---"
    Text(value) => reader.choose(canonical_text_choices(value))
    SoftBreak => "\n"
    HardBreak(surface) => hard_break_surface_text(surface)
    Bold(children, _) => {
      let delimiter = reader.choose(canonical_bold_choices())
      let buf = StringBuilder::StringBuilder()
      buf.write_string(delimiter)
      buf.write_string(canonical_candidate_inline_text(children, reader))
      buf.write_string(delimiter)
      buf.to_string()
    }
    Italic(children, _) => {
      let delimiter = reader.choose(canonical_italic_choices())
      let buf = StringBuilder::StringBuilder()
      buf.write_string(delimiter)
      buf.write_string(canonical_candidate_inline_text(children, reader))
      buf.write_string(delimiter)
      buf.to_string()
    }
    InlineCode(value, _) => inline_code_markdown(value)
    Link(children, destination, title, _) => {
      let buf = StringBuilder::StringBuilder()
      buf.write_char('[')
      buf.write_string(canonical_candidate_inline_text(children, reader))
      buf.write_string("](")
      buf.write_string(destination)
      buf.write_string(markdown_link_title_suffix(title))
      buf.write_char(')')
      buf.to_string()
    }
    Image(children, destination, title, _) => {
      let buf = StringBuilder::StringBuilder()
      buf.write_string("![")
      buf.write_string(canonical_candidate_inline_text(children, reader))
      buf.write_string("](")
      buf.write_string(destination)
      buf.write_string(markdown_link_title_suffix(title))
      buf.write_char(')')
      buf.to_string()
    }
    Autolink(_, display, _, _, _) => "<" + display + ">"
    InlineHtml(value, _) => value
    Unsupported(message) => {
      let buf = StringBuilder::StringBuilder()
      buf.write_string("<!-- unsupported MarkdownIR: ")
      buf.write_string(message)
      buf.write_string(" -->")
      buf.to_string()
    }
    Raw(value, _) => value
    Recovered(value, _) => value
  }
}

///|
priv struct CanonicalCandidate {
  markdown : String
  growth : Int32
  encoding_rank : Int32
  marker_rank : Int32
}

///|
fn canonical_compare_candidate(
  left : CanonicalCandidate,
  right : CanonicalCandidate,
) -> Int32 {
  let growth = left.growth.compare(right.growth)
  if growth != 0 {
    return growth
  }
  let encoding = left.encoding_rank.compare(right.encoding_rank)
  if encoding != 0 {
    return encoding
  }
  let marker = left.marker_rank.compare(right.marker_rank)
  if marker != 0 {
    return marker
  }
  String::compare(left.markdown, right.markdown)
}

///|
#derive(Eq)
priv struct CanonicalPrimary {
  growth : Int32
  encoding_rank : Int32
  marker_rank : Int32
}

///|
fn CanonicalCandidate::primary(self : CanonicalCandidate) -> CanonicalPrimary {
  {
    growth: self.growth,
    encoding_rank: self.encoding_rank,
    marker_rank: self.marker_rank,
  }
}

///|
fn canonical_compare_primary(
  left : CanonicalPrimary,
  right : CanonicalPrimary,
) -> Int32 {
  let growth = left.growth.compare(right.growth)
  if growth != 0 {
    return growth
  }
  let encoding = left.encoding_rank.compare(right.encoding_rank)
  if encoding != 0 {
    return encoding
  }
  left.marker_rank.compare(right.marker_rank)
}

///|
fn canonical_compare_assignment(
  left : Array[Int32],
  right : Array[Int32],
) -> Int32 {
  let common = left.length().min(right.length())
  for index = 0; index < common; index = index + 1 {
    let compared = left[index].compare(right[index])
    if compared != 0 {
      return compared
    }
  }
  left.length().compare(right.length())
}

///|
priv struct CanonicalSearchNode {
  assignment : Array[Int32]
  candidate : CanonicalCandidate
}

///|
fn canonical_compare_search_node(
  left : CanonicalSearchNode,
  right : CanonicalSearchNode,
) -> Int32 {
  let candidate = canonical_compare_candidate(left.candidate, right.candidate)
  if candidate != 0 {
    return candidate
  }
  canonical_compare_assignment(left.assignment, right.assignment)
}

///|
fn canonical_frontier_last_has_primary(
  frontier : Array[CanonicalSearchNode],
  primary : CanonicalPrimary,
) -> Bool {
  match frontier.last() {
    Some(node) => node.candidate.primary() == primary
    None => false
  }
}

///|
fn canonical_render_search_node(
  ir : Node,
  plan : CanonicalChoicePlan,
  assignment : Array[Int32],
) -> CanonicalSearchNode {
  let reader = CanonicalAssignmentReader::CanonicalAssignmentReader(assignment)
  let markdown = canonical_candidate_format_with_list_marker(ir, Dash, reader)
  guard reader.index == plan.radices.length() else {
    abort("canonical assignment was not consumed exactly")
  }
  {
    assignment,
    candidate: {
      markdown,
      growth: reader.growth,
      encoding_rank: reader.encoding_rank,
      marker_rank: reader.marker_rank,
    },
  }
}

///|
fn canonical_assignment_seen(
  assignments : Array[Array[Int32]],
  assignment : Array[Int32],
) -> Bool {
  assignments.any(existing => existing == assignment)
}

///|
fn canonical_project_assignment(
  assignment : Array[Int32],
  site_container_indices : Array[Int32],
  container_index : Int32,
) -> Array[Int32] {
  let projected : Array[Int32] = []
  for site_index, site_container_index in site_container_indices {
    if site_container_index == container_index {
      projected.push(assignment[site_index])
    }
  }
  projected
}

///|
fn canonical_render_container_markdown(
  plan : CanonicalChoicePlan,
  container_index : Int32,
  projected_assignment : Array[Int32],
) -> String {
  let reader = CanonicalAssignmentReader::CanonicalAssignmentReader(
    projected_assignment,
  )
  let markdown = canonical_candidate_format_with_list_marker(
    plan.container_nodes[container_index],
    Dash,
    reader,
  )
  guard reader.index == plan.containers[container_index].length() else {
    abort("canonical container assignment was not consumed exactly")
  }
  markdown
}

///|
fn canonical_copy_assignment_sets(
  sets : Array[Array[Array[Int32]]],
) -> Array[Array[Array[Int32]]] {
  sets.map(set => set.copy())
}

///|
fn canonical_copy_string_sets(
  sets : Array[Array[String]],
) -> Array[Array[String]] {
  sets.map(set => set.copy())
}

///|
priv struct CanonicalBlockedSearch {
  candidate : CanonicalCandidate
  failure : CanonicalFormatFailure
}

///|
fn canonical_record_blocked(
  blocked : CanonicalBlockedSearch?,
  node : CanonicalSearchNode,
  failure : CanonicalFormatFailure,
) -> CanonicalBlockedSearch? {
  let next = { candidate: node.candidate, failure, }
  match blocked {
    None => Some(next)
    Some(current) =>
      if canonical_compare_candidate(next.candidate, current.candidate) < 0 {
        Some(next)
      } else {
        blocked
      }
  }
}

///|
priv struct CanonicalSearchState {
  plan : CanonicalChoicePlan
  frontier : Array[CanonicalSearchNode]
  seen_assignments : Array[Array[Int32]]
  container_seen_markdown : Array[Array[String]]
  container_expanded_assignments : Array[Array[Array[Int32]]]
  seen_markdown : Array[String]
  expansions : Int32
  document_expansion_limit : Int32
  max_container_candidates : Int32
  max_container_expansions : Int32
  blocked : CanonicalBlockedSearch?
}

///|
priv enum CanonicalSearchStep {
  CandidateLayer(CanonicalSearchState, Array[CanonicalCandidate])
  Exhausted(CanonicalSearchState)
  ExpansionLimited(CanonicalSearchState, CanonicalFormatFailure)
}

///|
fn canonical_search_start(
  ir : Node,
  limits : CanonicalFormatLimits,
) -> CanonicalSearchState {
  let plan = canonical_choice_plan(ir)
  let (_, document_expansion_limit) = canonical_document_search_limits(
    plan, limits,
  )
  let assignment = Array::make(plan.radices.length(), 0)
  let root = canonical_render_search_node(ir, plan, assignment)
  let container_seen_markdown : Array[Array[String]] = []
  let container_expanded_assignments : Array[Array[Array[Int32]]] = []
  for container_index, container in plan.containers {
    let seen : Array[String] = []
    if container.length() > 0 {
      let projected = canonical_project_assignment(
        assignment,
        plan.site_container_indices,
        container_index,
      )
      seen.push(
        canonical_render_container_markdown(plan, container_index, projected),
      )
    }
    container_seen_markdown.push(seen)
    container_expanded_assignments.push([])
  }
  {
    plan,
    frontier: [root],
    seen_assignments: [assignment],
    container_seen_markdown,
    container_expanded_assignments,
    seen_markdown: [],
    expansions: 1,
    document_expansion_limit,
    max_container_candidates: limits.max_container_candidates,
    max_container_expansions: limits.max_container_expansions,
    blocked: None,
  }
}

///|
fn canonical_search_state(
  base : CanonicalSearchState,
  frontier : Array[CanonicalSearchNode],
  seen_assignments : Array[Array[Int32]],
  container_seen_markdown : Array[Array[String]],
  container_expanded_assignments : Array[Array[Array[Int32]]],
  seen_markdown : Array[String],
  expansions : Int32,
  blocked : CanonicalBlockedSearch?,
) -> CanonicalSearchState {
  {
    plan: base.plan,
    frontier,
    seen_assignments,
    container_seen_markdown,
    container_expanded_assignments,
    seen_markdown,
    expansions,
    document_expansion_limit: base.document_expansion_limit,
    max_container_candidates: base.max_container_candidates,
    max_container_expansions: base.max_container_expansions,
    blocked,
  }
}

///|
fn canonical_search_next_layer(
  state : CanonicalSearchState,
  ir : Node,
) -> CanonicalSearchStep {
  let frontier = state.frontier.copy()
  let seen_assignments = state.seen_assignments.copy()
  let container_seen_markdown = canonical_copy_string_sets(
    state.container_seen_markdown,
  )
  let container_expanded_assignments = canonical_copy_assignment_sets(
    state.container_expanded_assignments,
  )
  let seen_markdown = state.seen_markdown.copy()
  let mut expansions = state.expansions
  let mut blocked = state.blocked
  while true {
    frontier.sort_by(fn(left, right) {
      canonical_compare_search_node(right, left)
    })
    let first = match frontier.last() {
      Some(first) => first
      None => {
        let done = canonical_search_state(
          state, frontier, seen_assignments, container_seen_markdown, container_expanded_assignments,
          seen_markdown, expansions, blocked,
        )
        return match blocked {
          Some(blocked) => ExpansionLimited(done, blocked.failure)
          None => Exhausted(done)
        }
      }
    }
    match blocked {
      Some(blocked_entry) if canonical_compare_candidate(
          blocked_entry.candidate,
          first.candidate,
        ) <
        0 => {
        let stopped = canonical_search_state(
          state,
          frontier,
          seen_assignments,
          container_seen_markdown,
          container_expanded_assignments,
          seen_markdown,
          expansions,
          Some(blocked_entry),
        )
        return ExpansionLimited(stopped, blocked_entry.failure)
      }
      _ => ()
    }
    let layer_primary = first.candidate.primary()
    let layer : Array[CanonicalCandidate] = []
    while canonical_frontier_last_has_primary(frontier, layer_primary) {
      let node = match frontier.pop() {
        Some(node) => node
        None => abort("canonical search frontier changed during layer closure")
      }
      layer.push(node.candidate)
      let container_allowed = Array::make(state.plan.containers.length(), true)
      for site_index, radix in state.plan.radices {
        let next_value = node.assignment[site_index] + 1
        if next_value >= radix {
          continue
        }
        let container_index = state.plan.site_container_indices[site_index]
        if container_allowed[container_index] {
          let projection = canonical_project_assignment(
            node.assignment,
            state.plan.site_container_indices,
            container_index,
          )
          if !canonical_assignment_seen(
              container_expanded_assignments[container_index],
              projection,
            ) {
            if container_expanded_assignments[container_index].length() >=
              state.max_container_expansions {
              container_allowed[container_index] = false
            } else {
              container_expanded_assignments[container_index].push(projection)
            }
          }
        }
        let next_assignment = node.assignment.copy()
        next_assignment[site_index] = next_value
        if canonical_assignment_seen(seen_assignments, next_assignment) {
          continue
        }
        let next_node = canonical_render_search_node(
          ir,
          state.plan,
          next_assignment,
        )
        if !container_allowed[container_index] {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            SearchLimitExceeded(
              observed=state.max_container_expansions + 1,
              limit=state.max_container_expansions,
            ),
          )
          continue
        }
        let next_projection = canonical_project_assignment(
          next_assignment,
          state.plan.site_container_indices,
          container_index,
        )
        let next_container_markdown = canonical_render_container_markdown(
          state.plan,
          container_index,
          next_projection,
        )
        let container_candidate_is_new = !container_seen_markdown[container_index].any(markdown => {
            markdown == next_container_markdown
          },
        )
        if container_candidate_is_new &&
          container_seen_markdown[container_index].length() >=
          state.max_container_candidates {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            SearchLimitExceeded(
              observed=state.max_container_candidates + 1,
              limit=state.max_container_candidates,
            ),
          )
          continue
        }
        if expansions >= state.document_expansion_limit {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            SearchLimitExceeded(
              observed=state.document_expansion_limit + 1,
              limit=state.document_expansion_limit,
            ),
          )
          continue
        }
        if container_candidate_is_new {
          container_seen_markdown[container_index].push(next_container_markdown)
        }
        seen_assignments.push(next_assignment)
        frontier.push(next_node)
        expansions = expansions + 1
      }
      frontier.sort_by(fn(left, right) {
        canonical_compare_search_node(right, left)
      })
    }
    layer.sort_by(canonical_compare_candidate)
    let unique : Array[CanonicalCandidate] = []
    for candidate in layer {
      let is_before_blocked = match blocked {
        Some(blocked_entry) => {
          let compared = canonical_compare_candidate(
            candidate,
            blocked_entry.candidate,
          )
          compared < 0 || candidate.markdown == blocked_entry.candidate.markdown
        }
        None => true
      }
      if is_before_blocked &&
        !seen_markdown.any(markdown => markdown == candidate.markdown) {
        seen_markdown.push(candidate.markdown)
        unique.push(candidate)
      }
    }
    let next = canonical_search_state(
      state, frontier, seen_assignments, container_seen_markdown, container_expanded_assignments,
      seen_markdown, expansions, blocked,
    )
    if unique.length() > 0 {
      return CandidateLayer(next, unique)
    }
    match blocked {
      Some(blocked_entry) if canonical_compare_primary(
          blocked_entry.candidate.primary(),
          layer_primary,
        ) <=
        0 => return ExpansionLimited(next, blocked_entry.failure)
      _ => ()
    }
  }
  abort("unreachable canonical search state")
}

///|
pub extend CanonicalFormatFailure with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CanonicalFormatFailure with Eq::{equal, not_equal}

///|
pub extend CanonicalOpaqueKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend CanonicalOpaqueKind with Eq::{equal, not_equal}
