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
    CodeBlock(value, kind, _) =>
      Some(SemanticCodeBlock(kind.info_or_empty(), value))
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
  let kind : CanonicalOpaqueKind = match ir.node {
    Raw(_, _) => Raw
    Recovered(_, _) => Recovered
    Unsupported(_) => Unsupported
    _ => {
      for child in ir.children() {
        if first_canonical_opaque(child) is Some(found) {
          return Some(found)
        }
      }
      return None
    }
  }
  Some((kind, Some(ir.origin)))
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
/// Search order of canonical spellings: least growth first, then the plainest
/// encoding, then the preferred marker.
#derive(Eq, Compare)
priv struct CanonicalCost {
  growth : Int32
  encoding_rank : Int32
  marker_rank : Int32
}

///|
impl Add for CanonicalCost with fn add(self, other) {
  {
    growth: self.growth + other.growth,
    encoding_rank: self.encoding_rank + other.encoding_rank,
    marker_rank: self.marker_rank + other.marker_rank,
  }
}

///|
/// One spelling of a choice site. Equal costs order by the spelling itself.
#derive(Eq, Compare)
priv struct CanonicalChoiceAlternative {
  cost : CanonicalCost
  value : String
}

///|
fn canonical_choice(
  value : String,
  growth~ : Int32 = 0,
  encoding_rank~ : Int32 = 0,
  marker_rank~ : Int32 = 0,
) -> CanonicalChoiceAlternative {
  { cost: { growth, encoding_rank, marker_rank, }, value, }
}

///|
fn canonical_write_numeric_reference(buf : StringBuilder, ch : Char) -> Unit {
  buf <+ "&#x\{ch.to_int().to_string(radix=16)};"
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
fn canonical_text_choices(value : String) -> Array[CanonicalChoiceAlternative] {
  let choices = [canonical_choice(value)]
  for
    rank, spelling in [
      canonical_backslash_text(value),
      canonical_reference_text(value),
    ] {
    if !choices.any(existing => existing.value == spelling) {
      choices.push(
        canonical_choice(
          spelling,
          growth=spelling.length() - value.length(),
          encoding_rank=rank + 1,
        ),
      )
    }
  }
  choices.sort()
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
      return
    }
    Bold(_, _) | Italic(_, _) => radices.push(2)
    Link(_, _, _, _) | Image(_, _, _, _) => ()
    _ => return
  }
  for child in ir.children() {
    collect_inline_choice_radices(child, radices)
  }
}

///|
fn collect_block_choice_containers(
  ir : Node,
  containers : Array[Array[Int32]],
  container_nodes : Array[Node],
) -> Unit {
  let radices : Array[Int32] = []
  match ir.node {
    Heading(_, _, _) | Paragraph(_, _) =>
      for child in ir.children() {
        collect_inline_choice_radices(child, radices)
      }
    Document(_)
    | BlockQuote(_)
    | UnorderedList(_, _, _)
    | OrderedList(_, _, _)
    | ListItem(_, _, _, _, _)
    | OrderedListItem(_, _, _, _, _) => {
      for child in ir.children() {
        collect_block_choice_containers(child, containers, container_nodes)
      }
      return
    }
    CodeBlock(_, _, _)
    | HtmlBlock(_, _)
    | ThematicBreak
    | Unsupported(_)
    | Raw(_, _)
    | Recovered(_, _) => return
    _ => collect_inline_choice_radices(ir, radices)
  }
  containers.push(radices)
  container_nodes.push(ir)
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
  let container_count = plan.containers.length().max(1)
  let scaled = limit => {
    canonical_limited_product(limit, container_count, 2147483646)
  }
  (
    scaled(limits.max_document_candidates_per_container),
    scaled(limits.max_document_expansions_per_container),
  )
}

///|
priv struct CanonicalAssignmentReader {
  assignment : Array[Int32]
  mut index : Int32
  mut cost : CanonicalCost
}

///|
fn CanonicalAssignmentReader::CanonicalAssignmentReader(
  assignment : Array[Int32],
) -> CanonicalAssignmentReader {
  {
    assignment,
    index: 0,
    cost: { growth: 0, encoding_rank: 0, marker_rank: 0, },
  }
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
    guard self.assignment.get(self.index) is Some(selected) else {
      abort("canonical assignment ended before rendering completed")
    }
    self.index += 1
    selected
  }
  guard choices.get(selected) is Some(choice) else {
    abort("canonical assignment choice is out of range")
  }
  self.cost = self.cost + choice.cost
  choice.value
}

///|
fn canonical_candidate_inline_text(
  children : ReadOnlyArray[Node],
  reader : CanonicalAssignmentReader,
) -> String {
  [
    for child in children => {
      canonical_candidate_format_with_list_marker(child, Dash, reader)
    }
  ].join("")
}

///|
/// Render consecutive blocks, alternating bullet markers so that adjacent
/// lists stay separate. `first_marker` is used until a list precedes another.
fn canonical_candidate_flow(
  children : ArrayView[Node],
  first_marker : @token.UnorderedListMarker,
  other_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> Array[String] {
  let mut previous : @token.UnorderedListMarker? = None
  [
    for child in children => {
      let marker = match (child.node, previous) {
        (UnorderedList(_, _, surface), Some(previous)) =>
          boundary_preserving_list_marker(previous, surface)
        (UnorderedList(_, _, _), None) => first_marker
        _ => other_marker
      }
      previous = if child.node is UnorderedList(_, _, _) {
        Some(marker)
      } else {
        None
      }
      canonical_candidate_format_with_list_marker(child, marker, reader)
    }
  ]
}

///|
fn canonical_candidate_list_item_flow(
  marker_text : String,
  children : ReadOnlyArray[Node],
  task : Task?,
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  let buf = StringBuilder()
  buf <+ "\{marker_text} "
  if task is Some(task) {
    buf.write_string(if task.checked { "[x] " } else { "[ ] " })
  }
  if children is [first, .. rest] {
    let first_text = canonical_candidate_format_with_list_marker(
      first, list_marker, reader,
    )
    if first.node is Paragraph(_, _) {
      buf.write_string(first_text)
    } else {
      buf.write_char('\n')
      buf.write_string(
        indent_canonical_block(first_text, " ".repeat(marker_text.length() + 1)),
      )
    }
    for
      block in canonical_candidate_flow(rest, list_marker, list_marker, reader) {
      buf <+ "\n\{indent_canonical_block(block, "  ")}"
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
  [
    for child in children => {
      canonical_candidate_format_with_list_marker(child, list_marker, reader)
    }
  ].join("\n")
}

///|
fn canonical_candidate_document_format(
  children : ReadOnlyArray[Node],
  reader : CanonicalAssignmentReader,
) -> String {
  canonical_candidate_flow(children[:], Dash, Dash, reader).join("\n\n")
}

///|
fn canonical_candidate_format_with_list_marker(
  ir : Node,
  list_marker : @token.UnorderedListMarker,
  reader : CanonicalAssignmentReader,
) -> String {
  let inline = children => canonical_candidate_inline_text(children, reader)
  let delimited = (delimiters, children) => {
    let delimiter = reader.choose(delimiters)
    "\{delimiter}\{inline(children)}\{delimiter}"
  }
  match ir.node {
    Document(children) => canonical_candidate_document_format(children, reader)
    Heading(depth, children, _) => "\{"#".repeat(depth)} \{inline(children)}"
    Paragraph(children, _) => inline(children)
    BlockQuote(children) =>
      indent_canonical_block(
        canonical_candidate_document_format(children, reader),
        "> ",
      )
    UnorderedList(children, _, _) | OrderedList(children, _, _) =>
      canonical_candidate_list_children(children, list_marker, reader)
    ListItem(children, _, _, _, task) =>
      canonical_candidate_list_item_flow(
        list_marker.text(),
        children,
        task,
        list_marker,
        reader,
      )
    OrderedListItem(children, _, _, marker, task) =>
      canonical_candidate_list_item_flow(
        marker.map_or("1.", marker => marker.text()),
        children,
        task,
        list_marker,
        reader,
      )
    CodeBlock(value, kind, _) =>
      code_block_markdown(kind.info_or_empty(), value)
    ThematicBreak => "---"
    Text(value) => reader.choose(canonical_text_choices(value))
    SoftBreak => "\n"
    HardBreak(surface) => hard_break_surface_text(surface)
    Bold(children, _) => delimited(canonical_bold_choices(), children)
    Italic(children, _) => delimited(canonical_italic_choices(), children)
    InlineCode(value, _) => inline_code_markdown(value)
    Link(children, destination, title, _) =>
      "[\{inline(children)}](\{destination}\{markdown_link_title_suffix(title)})"
    Image(children, destination, title, _) =>
      "![\{inline(children)}](\{destination}\{markdown_link_title_suffix(title)})"
    Autolink(_, display, _, _, _) => "<\{display}>"
    Unsupported(message) => "<!-- unsupported MarkdownIR: \{message} -->"
    HtmlBlock(value, _)
    | InlineHtml(value, _)
    | Raw(value, _)
    | Recovered(value, _) => value
  }
}

///|
/// A rendered document. Equal costs order by the Markdown itself.
#derive(Eq, Compare)
priv struct CanonicalCandidate {
  cost : CanonicalCost
  markdown : String
}

///|
#derive(Eq, Compare)
priv struct CanonicalSearchNode {
  candidate : CanonicalCandidate
  assignment : Array[Int32]
}

///|
fn canonical_render_search_node(
  ir : Node,
  plan : CanonicalChoicePlan,
  assignment : Array[Int32],
) -> CanonicalSearchNode {
  let reader = CanonicalAssignmentReader(assignment)
  let markdown = canonical_candidate_format_with_list_marker(ir, Dash, reader)
  guard reader.index == plan.radices.length() else {
    abort("canonical assignment was not consumed exactly")
  }
  { assignment, candidate: { markdown, cost: reader.cost, }, }
}

///|
fn canonical_project_assignment(
  assignment : Array[Int32],
  site_container_indices : Array[Int32],
  container_index : Int32,
) -> Array[Int32] {
  [
    for site_index, site_container_index in site_container_indices if site_container_index ==
    container_index => assignment[site_index]
  ]
}

///|
fn canonical_render_container_markdown(
  plan : CanonicalChoicePlan,
  container_index : Int32,
  projected_assignment : Array[Int32],
) -> String {
  let reader = CanonicalAssignmentReader(projected_assignment)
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
priv struct CanonicalBlockedSearch {
  candidate : CanonicalCandidate
  failure : CanonicalFormatFailure
}

///|
/// Keep the earliest candidate, in search order, that a limit cut off.
fn canonical_record_blocked(
  blocked : CanonicalBlockedSearch?,
  node : CanonicalSearchNode,
  limit~ : Int32,
) -> CanonicalBlockedSearch? {
  if blocked is Some(current) && node.candidate >= current.candidate {
    return blocked
  }
  Some({
    candidate: node.candidate,
    failure: SearchLimitExceeded(observed=limit + 1, limit~),
  })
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
fn canonical_search_next_layer(
  state : CanonicalSearchState,
  ir : Node,
) -> CanonicalSearchStep {
  let plan = state.plan
  let frontier = state.frontier.copy()
  let seen_assignments = state.seen_assignments.copy()
  let container_seen_markdown = state.container_seen_markdown.map(set => {
    set.copy()
  })
  let container_expanded_assignments = state.container_expanded_assignments.map(set => {
      set.copy()
    },
  )
  let seen_markdown = state.seen_markdown.copy()
  let mut expansions = state.expansions
  let mut blocked = state.blocked
  let snapshot = () => {
    ..state,
    frontier,
    seen_assignments,
    container_seen_markdown,
    container_expanded_assignments,
    seen_markdown,
    expansions,
    blocked,
  }
  // The cheapest node sorts last so that it can be popped.
  let sort_frontier = () => {
    frontier.sort_by((left, right) => Compare::compare(right, left))
  }
  while true {
    sort_frontier()
    guard frontier.last() is Some(first) else {
      return match blocked {
        Some(blocked) => ExpansionLimited(snapshot(), blocked.failure)
        None => Exhausted(snapshot())
      }
    }
    if blocked is Some(entry) && entry.candidate < first.candidate {
      return ExpansionLimited(snapshot(), entry.failure)
    }
    let layer_cost = first.candidate.cost
    let layer : Array[CanonicalCandidate] = []
    while frontier.last() is Some(node) && node.candidate.cost == layer_cost {
      ignore(frontier.pop())
      layer.push(node.candidate)
      let container_allowed = Array::make(plan.containers.length(), true)
      for site_index, radix in plan.radices {
        let next_value = node.assignment[site_index] + 1
        if next_value >= radix {
          continue
        }
        let container_index = plan.site_container_indices[site_index]
        let project = assignment => {
          canonical_project_assignment(
            assignment,
            plan.site_container_indices,
            container_index,
          )
        }
        if container_allowed[container_index] {
          let expanded = container_expanded_assignments[container_index]
          let projection = project(node.assignment)
          if !expanded.contains(projection) {
            if expanded.length() >= state.max_container_expansions {
              container_allowed[container_index] = false
            } else {
              expanded.push(projection)
            }
          }
        }
        let next_assignment = node.assignment.copy()
        next_assignment[site_index] = next_value
        if seen_assignments.contains(next_assignment) {
          continue
        }
        let next_node = canonical_render_search_node(ir, plan, next_assignment)
        if !container_allowed[container_index] {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            limit=state.max_container_expansions,
          )
          continue
        }
        let container_markdown = canonical_render_container_markdown(
          plan,
          container_index,
          project(next_assignment),
        )
        let container_seen = container_seen_markdown[container_index]
        let container_candidate_is_new = !container_seen.contains(
          container_markdown,
        )
        if container_candidate_is_new &&
          container_seen.length() >= state.max_container_candidates {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            limit=state.max_container_candidates,
          )
          continue
        }
        if expansions >= state.document_expansion_limit {
          blocked = canonical_record_blocked(
            blocked,
            next_node,
            limit=state.document_expansion_limit,
          )
          continue
        }
        if container_candidate_is_new {
          container_seen.push(container_markdown)
        }
        seen_assignments.push(next_assignment)
        frontier.push(next_node)
        expansions += 1
      }
      sort_frontier()
    }
    layer.sort()
    let unique : Array[CanonicalCandidate] = []
    for candidate in layer {
      let is_before_blocked = blocked.map_or(true, entry => {
        candidate < entry.candidate ||
        candidate.markdown == entry.candidate.markdown
      })
      if is_before_blocked && !seen_markdown.contains(candidate.markdown) {
        seen_markdown.push(candidate.markdown)
        unique.push(candidate)
      }
    }
    if unique.length() > 0 {
      return CandidateLayer(snapshot(), unique)
    }
    if blocked is Some(entry) && entry.candidate.cost <= layer_cost {
      return ExpansionLimited(snapshot(), entry.failure)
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
