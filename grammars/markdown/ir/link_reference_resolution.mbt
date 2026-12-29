///|
priv struct InlineLinkTarget {
  destination : String
  title : String?
  destination_start : Int32
  destination_end : Int32
  title_start : Int32?
  title_end : Int32?
}

///|
fn inline_link_target(
  destination : String,
  title : String?,
  destination_start : Int32,
  destination_end : Int32,
  title_start : Int32?,
  title_end : Int32?,
) -> InlineLinkTarget {
  {
    destination,
    title,
    destination_start,
    destination_end,
    title_start,
    title_end,
  }
}

///|
fn parse_inline_link_target(input : String) -> InlineLinkTarget? {
  guard @link_syntax.scan_inline_link_target(input) is Some(spans) else {
    return None
  }
  let destination = decode_markdown_inline_text(
    input[spans.destination_start:spans.destination_end].to_owned(),
  )
  let title = match (spans.title_start, spans.title_end) {
    (Some(ts), Some(te)) =>
      Some(decode_markdown_inline_text(input[ts:te].to_owned()))
    _ => None
  }
  Some(
    inline_link_target(
      destination,
      title,
      spans.destination_start,
      spans.destination_end,
      spans.title_start,
      spans.title_end,
    ),
  )
}

///|
fn is_shortcut_reference_open(child : Node, source : String) -> Bool {
  match child.node {
    Text("[") => source_slice_equals(source, child.origin(), "[")
    _ => false
  }
}

///|
fn is_shortcut_reference_close(child : Node, source : String) -> Bool {
  match child.node {
    Raw(value, _) | Recovered(value, _) => value == "]"
    Text("]") => source_slice_equals(source, child.origin(), "]")
    _ => false
  }
}

///|
priv struct ShortcutReferenceFrame {
  opener : Node
  children : Array[ShortcutReferenceChunk]
  /// Height of the tallest node among `children`.
  mut height : Int32
}

///|
fn ShortcutReferenceFrame::ShortcutReferenceFrame(
  opener : Node,
) -> ShortcutReferenceFrame {
  { opener, children: [], height: 0, }
}

///|
/// The parser limits how deep the syntax tree nests, but this pass pairs
/// brackets that are siblings there. Bounding every link it makes keeps the
/// whole tree within the parser's limit plus this one (#1093).
const MAX_RESOLVED_REFERENCE_HEIGHT : Int32 = 64

///|
fn node_height(node : Node) -> Int32 {
  1 +
  node
  .children()
  .iter()
  .fold(init=0, (height, child) => height.max(node_height(child)))
}

///|
priv enum ShortcutReferenceChunk {
  ShortcutReferenceAtom(Node)
  LiteralShortcutBracket(Node, Array[ShortcutReferenceChunk], Node)
}

///|
fn push_shortcut_reference_chunk(
  output : Array[ShortcutReferenceChunk],
  frames : Array[ShortcutReferenceFrame],
  chunk : ShortcutReferenceChunk,
  height : Int32,
) -> Unit {
  match frames.last() {
    Some(frame) => {
      frame.children.push(chunk)
      frame.height = frame.height.max(height)
    }
    None => output.push(chunk)
  }
}

///|
fn push_shortcut_reference_atom(
  output : Array[ShortcutReferenceChunk],
  frames : Array[ShortcutReferenceFrame],
  atom : Node,
) -> Unit {
  // Only a link needs the height, and none forms outside an open bracket.
  let height = if frames.is_empty() { 0 } else { node_height(atom) }
  push_shortcut_reference_chunk(
    output,
    frames,
    ShortcutReferenceAtom(atom),
    height,
  )
}

///|
fn flatten_shortcut_reference_chunks(
  chunks : Array[ShortcutReferenceChunk],
) -> Array[Node] {
  let flattened : Array[Node] = []
  let pending : Array[ShortcutReferenceChunk] = []
  for chunk in chunks.rev_iter() {
    pending.push(chunk)
  }
  while pending.pop() is Some(chunk) {
    match chunk {
      ShortcutReferenceAtom(atom) => flattened.push(atom)
      LiteralShortcutBracket(opener, children, closer) => {
        pending.push(ShortcutReferenceAtom(closer))
        for child in children.rev_iter() {
          pending.push(child)
        }
        pending.push(ShortcutReferenceAtom(opener))
      }
    }
  }
  flattened
}

///|
priv struct LiteralShortcutSuffixFrame {
  reference : ShortcutReferenceFrame
  closer : Node
  atoms : Array[Node]
  mut depth : Int32
}

///|
priv struct OrphanLiteralShortcutSuffixFrame {
  closer : Node
  atoms : Array[Node]
  mut depth : Int32
}

///|
priv struct FullReferenceSuffixFrame {
  label : ShortcutReferenceFrame
  label_closer : Node
  reference_opener : Node
  reference_children : Array[Node]
}

///|
fn emit_literal_shortcut_frame(
  output : Array[ShortcutReferenceChunk],
  frames : Array[ShortcutReferenceFrame],
  frame : ShortcutReferenceFrame,
  closer : Node,
) -> Unit {
  push_shortcut_reference_chunk(
    output,
    frames,
    LiteralShortcutBracket(
      Node::text("[", frame.opener.origin()),
      frame.children,
      Node::text("]", closer.origin()),
    ),
    frame.height,
  )
}

///|
const COMMONMARK_LINK_LABEL_MAX_CHARACTERS = 999

///|
/// CommonMark counts Unicode characters rather than UTF-8 bytes. Stop after
/// the first over-limit character so every lookup performs bounded work.
fn link_reference_label_is_within_limit(
  source : String,
  origin : Origin,
) -> Bool {
  let mut cursor = origin.start
  let mut character_count = 0
  while cursor < origin.end {
    if character_count == COMMONMARK_LINK_LABEL_MAX_CHARACTERS {
      return false
    }
    cursor = match @link_syntax.reference_line_ending_end(source, cursor) {
      Some(after_line_ending) if after_line_ending <= origin.end =>
        after_line_ending
      _ => @line_metrics.next_char_offset(source, cursor)
    }
    character_count = character_count + 1
  }
  true
}

///|
fn lookup_bounded_link_reference_definition(
  context : LoweringContext,
  label_origin : Origin,
) -> LinkReferenceDefinition? {
  match bounded_link_reference_label(context, label_origin) {
    Some(label) => (context.reference_definition_lookup)(label)
    None => None
  }
}

///|
/// The definition for the link that `self` would become, unless that link is
/// too high.
fn ShortcutReferenceFrame::lookup_definition(
  self : ShortcutReferenceFrame,
  context : LoweringContext,
  label_origin : Origin,
) -> LinkReferenceDefinition? {
  guard self.height < MAX_RESOLVED_REFERENCE_HEIGHT else { return None }
  lookup_bounded_link_reference_definition(context, label_origin)
}

///|
fn bounded_link_reference_label(
  context : LoweringContext,
  label_origin : Origin,
) -> String? {
  guard link_reference_label_is_within_limit(context.source, label_origin) else {
    return None
  }
  Some(
    normalize_link_reference_label(source_slice(context.source, label_origin)),
  )
}

///|
fn emit_resolved_shortcut_reference(
  output : Array[ShortcutReferenceChunk],
  frames : Array[ShortcutReferenceFrame],
  frame : ShortcutReferenceFrame,
  closer : Node,
  context : LoweringContext,
) -> Unit {
  let opener_origin = frame.opener.origin()
  let closer_origin = closer.origin()
  let label_origin = Origin(start=opener_origin.end, end=closer_origin.start)
  match frame.lookup_definition(context, label_origin) {
    Some(definition) =>
      push_shortcut_reference_atom(
        output,
        frames,
        Node::link_with_metadata(
          flatten_shortcut_reference_chunks(frame.children),
          definition.destination_value,
          definition.title_value,
          LinkReferenceForm::ShortcutReference,
          Origin(start=opener_origin.start, end=closer_origin.end),
          Some(label_origin),
          None,
          Some(definition.destination_value_origin),
          definition.title_value_origin,
        ),
      )
    None => emit_literal_shortcut_frame(output, frames, frame, closer)
  }
}

///|
fn literal_shortcut_suffix_atom(atom : Node) -> Node {
  match atom.node {
    Raw(value, _) | Recovered(value, _) => Node::text(value, atom.origin())
    _ => atom
  }
}

///|
priv enum ShortcutState {
  Idle
  Pending(ShortcutReferenceFrame, Node)
  OrphanClose(Node)
  LiteralSuffix(LiteralShortcutSuffixFrame)
  OrphanLiteralSuffix(OrphanLiteralShortcutSuffixFrame)
  FullReferenceSuffix(FullReferenceSuffixFrame)
}

///|
fn resolve_shortcut_references(
  children : Array[Node],
  context : LoweringContext,
) -> Array[Node] {
  let output : Array[ShortcutReferenceChunk] = []
  let frames : Array[ShortcutReferenceFrame] = []
  let mut state : ShortcutState = Idle
  fn consume_idle(child : Node) -> ShortcutState {
    if is_shortcut_reference_open(child, context.source) {
      frames.push(ShortcutReferenceFrame(child))
      Idle
    } else if is_shortcut_reference_close(child, context.source) {
      match frames.pop() {
        Some(frame) => Pending(frame, child)
        None => OrphanClose(child)
      }
    } else {
      push_shortcut_reference_atom(output, frames, child)
      Idle
    }
  }
  // Each structural bracket atom is consumed exactly once.  The parser has
  // already classified @syntax.LinkNode candidates, so this pass never reparses a
  // suffix or searches ahead for a closer.
  for child in children {
    state = match state {
      FullReferenceSuffix(suffix) =>
        if is_shortcut_reference_close(child, context.source) {
          let reference_origin = Origin(
            start=suffix.reference_opener.origin().end,
            end=child.origin().start,
          )
          match suffix.label.lookup_definition(context, reference_origin) {
            Some(definition) => {
              push_shortcut_reference_atom(
                output,
                frames,
                Node::link_with_metadata(
                  flatten_shortcut_reference_chunks(suffix.label.children),
                  definition.destination_value,
                  definition.title_value,
                  LinkReferenceForm::FullReference,
                  Origin(
                    start=suffix.label.opener.origin().start,
                    end=child.origin().end,
                  ),
                  Some(
                    Origin(
                      start=suffix.label.opener.origin().end,
                      end=suffix.label_closer.origin().start,
                    ),
                  ),
                  Some(reference_origin),
                  Some(definition.destination_value_origin),
                  definition.title_value_origin,
                ),
              )
              Idle
            }
            None => {
              emit_literal_shortcut_frame(
                output,
                frames,
                suffix.label,
                suffix.label_closer,
              )
              let literal_reference_children = [
                for atom in suffix.reference_children => {
                  ShortcutReferenceAtom(atom)
                }
              ]
              Pending(
                {
                  opener: suffix.reference_opener,
                  children: literal_reference_children,
                  height: suffix.reference_children
                  .iter()
                  .fold(init=0, (height, atom) => height.max(node_height(atom))),
                },
                child,
              )
            }
          }
        } else {
          suffix.reference_children.push(child)
          FullReferenceSuffix(suffix)
        }
      OrphanLiteralSuffix(suffix) => {
        suffix.atoms.push(child)
        match child.node {
          Raw("(", _) | Recovered("(", _) => suffix.depth = suffix.depth + 1
          Raw(")", _) | Recovered(")", _) => suffix.depth = suffix.depth - 1
          _ => ()
        }
        if suffix.depth == 0 {
          push_shortcut_reference_atom(
            output,
            frames,
            Node::text("]", suffix.closer.origin()),
          )
          for atom in suffix.atoms {
            push_shortcut_reference_atom(
              output,
              frames,
              literal_shortcut_suffix_atom(atom),
            )
          }
          Idle
        } else {
          OrphanLiteralSuffix(suffix)
        }
      }
      LiteralSuffix(suffix) => {
        suffix.atoms.push(child)
        match child.node {
          Raw("(", _) | Recovered("(", _) => suffix.depth = suffix.depth + 1
          Raw(")", _) | Recovered(")", _) => suffix.depth = suffix.depth - 1
          _ => ()
        }
        if suffix.depth == 0 {
          push_shortcut_reference_atom(
            output,
            frames,
            Node::text("[", suffix.reference.opener.origin()),
          )
          for
            atom in flatten_shortcut_reference_chunks(suffix.reference.children) {
            push_shortcut_reference_atom(
              output,
              frames,
              literal_shortcut_suffix_atom(atom),
            )
          }
          push_shortcut_reference_atom(
            output,
            frames,
            Node::text("]", suffix.closer.origin()),
          )
          for atom in suffix.atoms {
            push_shortcut_reference_atom(
              output,
              frames,
              literal_shortcut_suffix_atom(atom),
            )
          }
          Idle
        } else {
          LiteralSuffix(suffix)
        }
      }
      OrphanClose(closer) if (
          child.node is Raw("(", _) || child.node is Recovered("(", _)
        ) &&
        closer.origin().end == child.origin().start =>
        OrphanLiteralSuffix({ closer, atoms: [child], depth: 1, })
      OrphanClose(closer) => {
        push_shortcut_reference_atom(output, frames, closer)
        if is_shortcut_reference_open(child, context.source) {
          frames.push(ShortcutReferenceFrame(child))
        } else {
          push_shortcut_reference_atom(output, frames, child)
        }
        Idle
      }
      Pending(frame, closer) if is_shortcut_reference_open(
          child,
          context.source,
        ) =>
        FullReferenceSuffix({
          label: frame,
          label_closer: closer,
          reference_opener: child,
          reference_children: [],
        })
      Pending(frame, closer) if (
          child.node is Raw("(", _) || child.node is Recovered("(", _)
        ) &&
        closer.origin().end == child.origin().start =>
        LiteralSuffix({ reference: frame, closer, atoms: [child], depth: 1, })
      Pending(frame, closer) => {
        emit_resolved_shortcut_reference(output, frames, frame, closer, context)
        consume_idle(child)
      }
      Idle => consume_idle(child)
    }
  }
  match state {
    FullReferenceSuffix(suffix) => {
      emit_literal_shortcut_frame(
        output,
        frames,
        suffix.label,
        suffix.label_closer,
      )
      push_shortcut_reference_atom(output, frames, suffix.reference_opener)
      for atom in suffix.reference_children {
        push_shortcut_reference_atom(output, frames, atom)
      }
    }
    LiteralSuffix(suffix) => {
      push_shortcut_reference_atom(output, frames, suffix.reference.opener)
      for atom in flatten_shortcut_reference_chunks(suffix.reference.children) {
        push_shortcut_reference_atom(output, frames, atom)
      }
      push_shortcut_reference_atom(output, frames, suffix.closer)
      for atom in suffix.atoms {
        push_shortcut_reference_atom(output, frames, atom)
      }
    }
    OrphanLiteralSuffix(suffix) => {
      push_shortcut_reference_atom(output, frames, suffix.closer)
      for atom in suffix.atoms {
        push_shortcut_reference_atom(output, frames, atom)
      }
    }
    Pending(frame, closer) =>
      emit_resolved_shortcut_reference(output, frames, frame, closer, context)
    OrphanClose(closer) => push_shortcut_reference_atom(output, frames, closer)
    Idle => ()
  }
  for frame in frames {
    output.push(ShortcutReferenceAtom(frame.opener))
    output.append(frame.children)
  }
  flatten_shortcut_reference_chunks(output)
}

///|
/// Error-token parentheses are ordinary literal text when structurally
/// balanced.  Keep unmatched recovery atoms untouched.
fn literalize_balanced_raw_parentheses(children : Array[Node]) -> Array[Node] {
  let matched = Array::make(children.length(), false)
  let open_indices : Array[Int32] = []
  for index, child in children {
    match child.node {
      Raw("(", _) => open_indices.push(index)
      Raw(")", _) =>
        match open_indices.pop() {
          Some(open_index) => {
            matched[open_index] = true
            matched[index] = true
          }
          None => ()
        }
      _ => ()
    }
  }
  [
    for index, child in children => {
      if matched[index] {
        match child.node {
          Raw("(", _) => Node::text("(", child.origin())
          Raw(")", _) => Node::text(")", child.origin())
          _ => child
        }
      } else {
        child
      }
    }
  ]
}

///|
fn emphasis_reference_open_start(node : Node, source : String) -> Int32? {
  let inner = match node.node {
    Italic(children, _) | Bold(children, _) => Some(children)
    _ => None
  }
  match inner {
    Some(children) => {
      for atom in children {
        if is_shortcut_reference_open(atom, source) {
          return Some(atom.origin().start)
        }
      }
      None
    }
    None => None
  }
}

///|
/// Resolve only a reference opener embedded in one emphasis container and
/// closed by a later sibling Raw `]`. This is a single parent-level pass; it
/// neither searches source nor recurses.
fn resolve_emphasis_boundary_shortcuts(
  children : Array[Node],
  context : LoweringContext,
) -> Array[Node] {
  let output : Array[Node] = []
  let mut pending : (Node, Int32, Array[Node])? = None
  for child in children {
    match pending {
      Some((emphasis, start, between)) =>
        match child.node {
          Raw("]", _) if emphasis.origin().end <= child.origin().start => {
            if between.is_empty() {
              let label_start = start + 1
              let label_end = emphasis.origin().end
              match
                lookup_bounded_link_reference_definition(
                  context,
                  Origin(start=label_start, end=label_end),
                ) {
                Some(definition) => {
                  let prefix = Node::text(
                    context.source[emphasis.origin().start:start].to_owned(),
                    Origin(start=emphasis.origin().start, end=start),
                  )
                  output.push(prefix)
                  let label : Array[Node] = []
                  let mut label_cursor = label_start
                  match emphasis.node {
                    Italic(inner, _) | Bold(inner, _) =>
                      for atom in inner {
                        if atom.origin().start >= label_start {
                          label_cursor = atom.origin().end
                          label.push(atom)
                        }
                      }
                    _ => ()
                  }
                  if label_cursor < label_end {
                    label.push(
                      Node::text(
                        context.source[label_cursor:label_end].to_owned(),
                        Origin(start=label_cursor, end=label_end),
                      ),
                    )
                  }
                  output.push(
                    Node::link_with_metadata(
                      label,
                      definition.destination_value,
                      definition.title_value,
                      LinkReferenceForm::ShortcutReference,
                      Origin(start~, end=child.origin().end),
                      Some(Origin(start=label_start, end=label_end)),
                      None,
                      Some(definition.destination_value_origin),
                      definition.title_value_origin,
                    ),
                  )
                }
                None => {
                  output.push(emphasis)
                  output.push(Node::text("]", child.origin()))
                }
              }
            } else {
              output.push(emphasis)
              for atom in between {
                output.push(atom)
              }
              output.push(Node::text("]", child.origin()))
            }
            pending = None
          }
          _ => between.push(child)
        }
      None =>
        match emphasis_reference_open_start(child, context.source) {
          Some(start) => pending = Some((child, start, []))
          None => output.push(child)
        }
    }
  }
  match pending {
    Some((emphasis, _, between)) => {
      output.push(emphasis)
      for atom in between {
        output.push(atom)
      }
    }
    None => ()
  }
  output
}

///|
fn inline_image_bang_start(
  previous : Node,
  link : Node,
  source : String,
) -> Int32? {
  guard previous.origin().end == link.origin().start else { return None }
  guard (previous.node is Text(value) && value.has_suffix("!")) ||
    previous.node is Raw("!", _) else {
    return None
  }
  let bang_start = previous.origin().end - 1
  guard source.get_char(bang_start) is Some('!') &&
    !@line_metrics.preceded_by_odd_backslashes(source, bang_start) else {
    return None
  }
  Some(bang_start)
}

///|
fn resolve_inline_images(
  children : Array[Node],
  source : String,
) -> Array[Node] {
  let resolved : Array[Node] = []
  for child in children {
    match (resolved.last(), child.node) {
      (Some(previous), Link(_, _, _, _)) =>
        match inline_image_bang_start(previous, child, source) {
          Some(bang_start) => {
            let previous = resolved.pop().unwrap()
            let remaining = match previous.node {
              Text(value) => value[0:value.length() - 1].to_owned()
              Raw("!", _) => ""
              _ => abort("inline image bang owner must be text or raw bang")
            }
            if !remaining.is_empty() {
              resolved.push(
                Node::text(
                  remaining,
                  Origin(start=previous.origin().start, end=bang_start),
                ),
              )
            }
            resolved.push(
              Node::image_from_link(
                child,
                Origin(start=bang_start, end=child.origin().end),
              ),
            )
          }
          None => resolved.push(child)
        }
      _ => resolved.push(child)
    }
  }
  resolved
}
