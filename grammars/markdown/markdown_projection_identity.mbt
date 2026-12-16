///|
#derive(Eq, Debug)
priv enum MarkdownSemanticKey {
  Heading(Int32)
  Paragraph
  UnorderedListItem(Bool)
  OrderedListItem(Bool)
  CodeBlock(String)
  Text
  InlineCode
  LinkLabel
  LinkDestination(String)
  LinkTitle(String)
  ImageLabel
  ImageDestination(String)
  ImageTitle(String)
}

///|
#derive(Eq, Debug)
#warnings("-unused_value")
priv struct MarkdownNodeId {
  value : String
}

///|
fn MarkdownNodeId::MarkdownNodeId(value : String) -> MarkdownNodeId {
  { value, }
}

///|
priv struct MarkdownProjectionIdentityTracker {
  mut baseline : @projection.IdentityBaseline[MarkdownNodeId]?
  mut baseline_source : String?
  mut next_id : Int32
  mut last_good_candidates : Array[MarkdownIdentityCandidate]?
  mut preview_candidates : Array[MarkdownIdentityCandidate]?
}

///|
#warnings("-unused_value")
fn MarkdownProjectionIdentityTracker::MarkdownProjectionIdentityTracker() -> MarkdownProjectionIdentityTracker {
  {
    baseline: None,
    baseline_source: None,
    next_id: 0,
    last_good_candidates: None,
    preview_candidates: None,
  }
}

///|
fn markdown_changes_between(
  from : String,
  to : String,
  hint : @text_change.ChangeSet?,
) -> @text_change.ChangeSet {
  match hint {
    Some(cs) => if cs.apply(from) == Some(to) { return cs }
    None => ()
  }
  if from == to {
    return @text_change.ChangeSet::empty(from.length()) catch {
      _ => abort("unreachable: empty ChangeSet")
    }
  }
  let change = match @text_change.compute_text_change(from, to) {
    ReplaceRange(..) as ch => ch
    ReplaceAll(inserted) =>
      @text_change.ReplaceRange(start=0, delete_len=from.length(), inserted~)
  }
  @text_change.ChangeSet(source_length=from.length(), changes=[change]) catch {
    _ => abort("unreachable: validated ChangeSet")
  }
}

///|
#warnings("-unused_value")
fn MarkdownProjectionIdentityTracker::realign_success(
  self : MarkdownProjectionIdentityTracker,
  source : String,
  ir : MarkdownIR,
  changes : @text_change.ChangeSet?,
) -> Array[@projection.IdentifiedLeaf[MarkdownNodeId]] {
  let candidates = markdown_ir_identity_candidates(ir)
  let leaves = candidates.map(candidate => candidate.projection_leaf())
  let preview = match (self.baseline, self.baseline_source) {
    (Some(base), Some(base_src)) => {
      let cs = markdown_changes_between(base_src, source, changes)
      base
      .realign(leaves[:], cs, allocate=fn(_leaf) { self.allocate_id() })
      .iter()
      .collect()
    }
    _ =>
      @projection.IdentityBaseline::from_leaves(leaves[:], allocate=fn(_leaf) {
        self.allocate_id()
      }).leaves
      .iter()
      .collect()
  }
  self.preview_candidates = Some(candidates)
  apply_markdown_local_identity_overrides(
    self.baseline,
    self.last_good_candidates,
    candidates,
    preview,
    fn() { self.allocate_id() },
  )
}

///|
#warnings("-unused_value")
fn MarkdownProjectionIdentityTracker::record_failed_input(
  self : MarkdownProjectionIdentityTracker,
  _current_source : String,
  _source_before_edit : String?,
  _changes : @text_change.ChangeSet?,
) -> Unit {
  self.preview_candidates = None
}

///|
#warnings("-unused_value")
fn MarkdownProjectionIdentityTracker::commit_success(
  self : MarkdownProjectionIdentityTracker,
  source : String,
  stable : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
) -> Unit {
  self.baseline = Some(@projection.IdentityBaseline(stable[:]))
  self.baseline_source = Some(source)
  self.last_good_candidates = self.preview_candidates
  self.preview_candidates = None
}

///|
fn MarkdownProjectionIdentityTracker::allocate_id(
  self : MarkdownProjectionIdentityTracker,
) -> MarkdownNodeId {
  let id = MarkdownNodeId("markdown#" + self.next_id.to_string())
  self.next_id += 1
  id
}

///|
fn MarkdownIdentityCandidate::projection_leaf(
  self : MarkdownIdentityCandidate,
) -> @projection.LeafSpan {
  self.leaf.projection_leaf()
}

///|
fn markdown_candidates_share_context(
  previous : MarkdownIdentityCandidate,
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Bool {
  previous.leaf.key == next.leaf.key && previous.parent == previous_parent
}

///|
fn markdown_candidates_share_identity(
  previous : MarkdownIdentityCandidate,
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Bool {
  markdown_candidates_share_context(previous, next, previous_parent) &&
  previous.payload == next.payload
}

///|
fn markdown_matching_previous_parent(
  next : MarkdownIdentityCandidate,
  matched_previous : Map[Int32, Int32],
) -> Int32? {
  match next.parent {
    None => None
    Some(parent) => matched_previous.get(parent)
  }
}

///|
fn markdown_matching_context_candidate_count(
  candidates : Array[MarkdownIdentityCandidate],
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Int32 {
  let mut count = 0
  for candidate in candidates {
    if markdown_candidates_share_context(candidate, next, previous_parent) {
      count += 1
    }
  }
  count
}

///|
fn markdown_matching_context_candidate_index(
  candidates : Array[MarkdownIdentityCandidate],
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Int32? {
  for i, candidate in candidates {
    if markdown_candidates_share_context(candidate, next, previous_parent) {
      return Some(i)
    }
  }
  None
}

///|
fn markdown_matching_candidate_count(
  candidates : Array[MarkdownIdentityCandidate],
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Int32 {
  let mut count = 0
  for candidate in candidates {
    if markdown_candidates_share_identity(candidate, next, previous_parent) {
      count += 1
    }
  }
  count
}

///|
fn markdown_matching_candidate_index(
  candidates : Array[MarkdownIdentityCandidate],
  next : MarkdownIdentityCandidate,
  previous_parent : Int32?,
) -> Int32? {
  for i, candidate in candidates {
    if markdown_candidates_share_identity(candidate, next, previous_parent) {
      return Some(i)
    }
  }
  None
}

///|
fn markdown_stable_id_is_used_elsewhere(
  leaves : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
  id : MarkdownNodeId,
  except : Int32,
) -> Bool {
  for i, leaf in leaves {
    if i != except && leaf.id == id {
      return true
    }
  }
  false
}

///|
fn markdown_stable_id_is_in_baseline(
  baseline : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
  id : MarkdownNodeId,
) -> Bool {
  for leaf in baseline {
    if leaf.id == id {
      return true
    }
  }
  false
}

///|
fn markdown_refresh_preview_id_if_unproven(
  baseline : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
  candidate : MarkdownIdentityCandidate,
  preview : @projection.IdentifiedLeaf[MarkdownNodeId],
  make_id : () -> MarkdownNodeId,
) -> @projection.IdentifiedLeaf[MarkdownNodeId] {
  if !markdown_stable_id_is_in_baseline(baseline, preview.id) {
    return preview
  }
  let leaf = candidate.projection_leaf()
  @projection.IdentifiedLeaf(range=leaf.range, key=leaf.key, id=make_id())
}

///|
fn markdown_stable_ids_are_unique(
  leaves : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
) -> Bool {
  for i, leaf in leaves {
    if markdown_stable_id_is_used_elsewhere(leaves, leaf.id, i) {
      return false
    }
  }
  true
}

///|
fn apply_markdown_local_identity_overrides(
  baseline : @projection.IdentityBaseline[MarkdownNodeId]?,
  previous : Array[MarkdownIdentityCandidate]?,
  next : Array[MarkdownIdentityCandidate],
  preview : Array[@projection.IdentifiedLeaf[MarkdownNodeId]],
  make_id : () -> MarkdownNodeId,
) -> Array[@projection.IdentifiedLeaf[MarkdownNodeId]] {
  match baseline {
    None => preview
    Some(baseline) =>
      match previous {
        None => preview
        Some(previous) => {
          let previous_stable = baseline.leaves.iter().collect()
          if previous_stable.length() != previous.length() {
            return preview
          }
          let result = preview.copy()
          let matched_previous : Map[Int32, Int32] = Map([])
          for next_index, next_candidate in next {
            let previous_parent = markdown_matching_previous_parent(
              next_candidate, matched_previous,
            )
            if next_candidate.parent is Some(_) && previous_parent is None {
              result[next_index] = markdown_refresh_preview_id_if_unproven(
                previous_stable,
                next_candidate,
                result[next_index],
                make_id,
              )
              continue
            }
            let has_unique_payload = markdown_matching_candidate_count(
                previous, next_candidate, previous_parent,
              ) ==
              1 &&
              markdown_matching_candidate_count(
                next,
                next_candidate,
                next_candidate.parent,
              ) ==
              1
            if has_unique_payload {
              match
                markdown_matching_candidate_index(
                  previous, next_candidate, previous_parent,
                ) {
                Some(previous_index) => {
                  let previous_id = previous_stable[previous_index].id
                  if result[next_index].id == previous_id {
                    matched_previous[next_index] = previous_index
                  } else if !markdown_stable_id_is_used_elsewhere(
                      result, previous_id, next_index,
                    ) {
                    let next_leaf = next_candidate.projection_leaf()
                    result[next_index] = @projection.IdentifiedLeaf(
                      range=next_leaf.range,
                      key=next_leaf.key,
                      id=previous_id,
                    )
                    matched_previous[next_index] = previous_index
                  }
                }
                None => ()
              }
            } else {
              if markdown_matching_context_candidate_count(
                  previous, next_candidate, previous_parent,
                ) ==
                1 &&
                markdown_matching_context_candidate_count(
                  next,
                  next_candidate,
                  next_candidate.parent,
                ) ==
                1 {
                match
                  markdown_matching_context_candidate_index(
                    previous, next_candidate, previous_parent,
                  ) {
                  Some(previous_index) =>
                    matched_previous[next_index] = previous_index
                  None => ()
                }
              }
              result[next_index] = markdown_refresh_preview_id_if_unproven(
                previous_stable,
                next_candidate,
                result[next_index],
                make_id,
              )
            }
          }
          if result.length() == next.length() &&
            markdown_stable_ids_are_unique(result) {
            result
          } else {
            preview
          }
        }
      }
  }
}

///|
#derive(Eq, Debug)
#warnings("-unused_value")
priv struct MarkdownIdentityLeaf {
  anchor : MarkdownIROrigin
  key : MarkdownSemanticKey
}

///|
fn MarkdownIdentityLeaf::MarkdownIdentityLeaf(
  anchor : MarkdownIROrigin,
  key : MarkdownSemanticKey,
) -> MarkdownIdentityLeaf {
  { anchor, key, }
}

///|
fn MarkdownIdentityLeaf::projection_leaf(
  self : MarkdownIdentityLeaf,
) -> @projection.LeafSpan {
  let range = @diagnostic.TextRange::from_offsets(
    self.anchor.start(),
    self.anchor.end(),
  ) catch {
    _ => abort("invalid MarkdownIROrigin range")
  }
  @projection.LeafSpan(range~, key=self.key.projection_key())
}

///|
priv struct MarkdownIdentityCandidate {
  leaf : MarkdownIdentityLeaf
  payload : String
  parent : Int32?
}

///|
fn MarkdownIdentityCandidate::MarkdownIdentityCandidate(
  anchor : MarkdownIROrigin,
  key : MarkdownSemanticKey,
  payload : String,
  parent : Int32?,
) -> MarkdownIdentityCandidate {
  { leaf: MarkdownIdentityLeaf(anchor, key), payload, parent, }
}

///|
fn append_key_component(buf : StringBuilder, component : String) -> Unit {
  buf.write_string(component.length().to_string())
  buf.write_string(":")
  buf.write_string(component)
}

///|
fn MarkdownSemanticKey::projection_key(self : MarkdownSemanticKey) -> String {
  let buf = StringBuilder()
  match self {
    Heading(depth) => {
      append_key_component(buf, "Heading")
      append_key_component(buf, depth.to_string())
    }
    Paragraph => append_key_component(buf, "Paragraph")
    UnorderedListItem(spread) => {
      append_key_component(buf, "UnorderedListItem")
      append_key_component(buf, spread.to_string())
    }
    OrderedListItem(spread) => {
      append_key_component(buf, "OrderedListItem")
      append_key_component(buf, spread.to_string())
    }
    CodeBlock(language) => {
      append_key_component(buf, "CodeBlock")
      append_key_component(buf, language)
    }
    Text => append_key_component(buf, "Text")
    InlineCode => append_key_component(buf, "InlineCode")
    LinkLabel => append_key_component(buf, "LinkLabel")
    LinkDestination(destination) => {
      append_key_component(buf, "LinkDestination")
      append_key_component(buf, destination)
    }
    LinkTitle(title) => {
      append_key_component(buf, "LinkTitle")
      append_key_component(buf, title)
    }
    ImageLabel => append_key_component(buf, "ImageLabel")
    ImageDestination(destination) => {
      append_key_component(buf, "ImageDestination")
      append_key_component(buf, destination)
    }
    ImageTitle(title) => {
      append_key_component(buf, "ImageTitle")
      append_key_component(buf, title)
    }
  }
  buf.to_string()
}

///|
fn normalized_link_label_fingerprint(
  children : ReadOnlyArray[MarkdownIR],
) -> String {
  let buf = StringBuilder()
  for child in children {
    append_normalized_link_label_node(buf, child)
  }
  buf.to_string()
}

///|
fn append_normalized_link_label_node(
  buf : StringBuilder,
  ir : MarkdownIR,
) -> Unit {
  match ir.node {
    Bold(children, _) | Italic(children, _) =>
      for child in children {
        append_normalized_link_label_node(buf, child)
      }
    _ => append_key_component(buf, normalized_link_label_node_fingerprint(ir))
  }
}

///|
fn normalized_link_label_node_fingerprint(ir : MarkdownIR) -> String {
  let buf = StringBuilder()
  match ir.node {
    Text(value) => {
      append_key_component(buf, "Text")
      append_key_component(buf, value)
    }
    ReferenceLinkOpener => {
      append_key_component(buf, "Text")
      append_key_component(buf, "[")
    }
    InlineCode(value, _) => {
      append_key_component(buf, "InlineCode")
      append_key_component(buf, value)
    }
    SoftBreak(_) => append_key_component(buf, "SoftBreak")
    HardBreak(_, _) => append_key_component(buf, "HardBreak")
    Link(children, destination, title, _) => {
      append_key_component(buf, "Link")
      append_key_component(buf, destination)
      append_key_component(buf, title.unwrap_or(""))
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    Image(children, destination, title, _) => {
      append_key_component(buf, "Image")
      append_key_component(buf, destination)
      append_key_component(buf, title.unwrap_or(""))
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    Autolink(kind, display, destination, _, _) => {
      append_key_component(buf, "Autolink")
      append_key_component(
        buf,
        match kind {
          UriAutolinkKind => "uri"
          EmailAutolinkKind => "email"
        },
      )
      append_key_component(buf, display)
      append_key_component(buf, destination)
    }
    InlineHtml(value, _) => {
      append_key_component(buf, "InlineHtml")
      append_key_component(buf, value)
    }
    Unsupported(message) => {
      append_key_component(buf, "Unsupported")
      append_key_component(buf, message)
    }
    Raw(value, _) => {
      append_key_component(buf, "Raw")
      append_key_component(buf, value)
    }
    Recovered(value, _) => {
      append_key_component(buf, "Recovered")
      append_key_component(buf, value)
    }
    Document(children) => {
      append_key_component(buf, "Document")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    Heading(depth, children, _) => {
      append_key_component(buf, "Heading")
      append_key_component(buf, depth.to_string())
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    Paragraph(children, _) => {
      append_key_component(buf, "Paragraph")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    BlockQuote(children) => {
      append_key_component(buf, "BlockQuote")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    UnorderedList(children, _, _) => {
      append_key_component(buf, "UnorderedList")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    OrderedList(children, _, _) => {
      append_key_component(buf, "OrderedList")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    ListItem(children, _, _, _, _) => {
      append_key_component(buf, "ListItem")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    OrderedListItem(children, _, _, _, _) => {
      append_key_component(buf, "OrderedListItem")
      append_key_component(buf, normalized_link_label_fingerprint(children))
    }
    CodeBlock(language, value, _) => {
      append_key_component(buf, "CodeBlock")
      append_key_component(buf, language)
      append_key_component(buf, value)
    }
    HtmlBlock(value, _) => {
      append_key_component(buf, "HtmlBlock")
      append_key_component(buf, value)
    }
    ThematicBreak => append_key_component(buf, "ThematicBreak")
    Bold(_, _) | Italic(_, _) =>
      abort("formatting wrapper must be erased before fingerprinting")
  }
  buf.to_string()
}

///|
#warnings("-unused_value")
fn markdown_ir_identity_leaves(ir : MarkdownIR) -> Array[MarkdownIdentityLeaf] {
  markdown_ir_identity_candidates(ir).map(candidate => candidate.leaf)
}

///|
fn markdown_ir_identity_candidates(
  ir : MarkdownIR,
) -> Array[MarkdownIdentityCandidate] {
  let candidates = []
  collect_markdown_ir_identity_candidates(ir, candidates, None)
  candidates
}

///|
fn append_markdown_identity_candidate(
  candidates : Array[MarkdownIdentityCandidate],
  origin : MarkdownIROrigin?,
  key : MarkdownSemanticKey,
  payload : String,
  parent : Int32?,
) -> Int32? {
  match origin {
    Some(anchor) => {
      let index = candidates.length()
      candidates.push(MarkdownIdentityCandidate(anchor, key, payload, parent))
      Some(index)
    }
    None => None
  }
}

///|
fn markdown_identity_child_context(current : Int32?, parent : Int32?) -> Int32? {
  match current {
    Some(index) => Some(index)
    None => parent
  }
}

///|
fn markdown_identity_owned_origin(
  owner : MarkdownIROrigin,
  candidate : MarkdownIROrigin?,
) -> MarkdownIROrigin? {
  match candidate {
    Some(origin) if owner.contains(origin) => Some(origin)
    _ => None
  }
}

///|
fn collect_markdown_ir_identity_candidates(
  ir : MarkdownIR,
  candidates : Array[MarkdownIdentityCandidate],
  parent : Int32?,
) -> Unit {
  match ir.node {
    Document(children) =>
      collect_markdown_ir_identity_children(children, candidates, parent)
    Heading(depth, children, content_origin) => {
      let current = append_markdown_identity_candidate(
        candidates,
        content_origin,
        Heading(depth),
        normalized_link_label_fingerprint(children),
        parent,
      )
      collect_markdown_ir_identity_children(
        children,
        candidates,
        markdown_identity_child_context(current, parent),
      )
    }
    Paragraph(children, content_origin) => {
      let current = append_markdown_identity_candidate(
        candidates,
        content_origin,
        Paragraph,
        normalized_link_label_fingerprint(children),
        parent,
      )
      collect_markdown_ir_identity_children(
        children,
        candidates,
        markdown_identity_child_context(current, parent),
      )
    }
    BlockQuote(children)
    | UnorderedList(children, _, _)
    | OrderedList(children, _, _) =>
      collect_markdown_ir_identity_children(children, candidates, parent)
    ListItem(children, spread, content_origin, _, _) => {
      let current = append_markdown_identity_candidate(
        candidates,
        content_origin,
        UnorderedListItem(spread),
        normalized_link_label_fingerprint(children),
        parent,
      )
      collect_markdown_ir_identity_children(
        children,
        candidates,
        markdown_identity_child_context(current, parent),
      )
    }
    OrderedListItem(children, spread, content_origin, _, _) => {
      let current = append_markdown_identity_candidate(
        candidates,
        content_origin,
        OrderedListItem(spread),
        normalized_link_label_fingerprint(children),
        parent,
      )
      collect_markdown_ir_identity_children(
        children,
        candidates,
        markdown_identity_child_context(current, parent),
      )
    }
    CodeBlock(language, value, content_origin) =>
      ignore(
        append_markdown_identity_candidate(
          candidates,
          content_origin,
          CodeBlock(language),
          value,
          parent,
        ),
      )
    HtmlBlock(_, _)
    | InlineHtml(_, _)
    | ThematicBreak
    | SoftBreak(_)
    | HardBreak(_, _)
    | Raw(_, _)
    | Recovered(_, _)
    | Unsupported(_) => ()
    Text(value) =>
      candidates.push(MarkdownIdentityCandidate(ir.origin, Text, value, parent))
    ReferenceLinkOpener =>
      candidates.push(MarkdownIdentityCandidate(ir.origin, Text, "[", parent))
    Bold(children, _) | Italic(children, _) =>
      collect_markdown_ir_identity_children(children, candidates, parent)
    InlineCode(value, content_origin) =>
      ignore(
        append_markdown_identity_candidate(
          candidates,
          content_origin,
          InlineCode,
          value,
          parent,
        ),
      )
    Link(children, destination, title, surface) => {
      let label = append_markdown_identity_candidate(
        candidates,
        surface.label_origin,
        LinkLabel,
        normalized_link_label_fingerprint(children),
        parent,
      )
      let link_context = markdown_identity_child_context(label, parent)
      ignore(
        append_markdown_identity_candidate(
          candidates,
          markdown_identity_owned_origin(ir.origin, surface.destination_origin),
          LinkDestination(destination),
          destination,
          link_context,
        ),
      )
      match title {
        Some(title) =>
          ignore(
            append_markdown_identity_candidate(
              candidates,
              markdown_identity_owned_origin(ir.origin, surface.title_origin),
              LinkTitle(title),
              title,
              link_context,
            ),
          )
        None => ()
      }
      collect_markdown_ir_identity_children(children, candidates, link_context)
    }
    Image(children, destination, title, surface) => {
      let label = append_markdown_identity_candidate(
        candidates,
        surface.label_origin,
        ImageLabel,
        normalized_link_label_fingerprint(children),
        parent,
      )
      let image_context = markdown_identity_child_context(label, parent)
      ignore(
        append_markdown_identity_candidate(
          candidates,
          markdown_identity_owned_origin(ir.origin, surface.destination_origin),
          ImageDestination(destination),
          destination,
          image_context,
        ),
      )
      match title {
        Some(title) =>
          ignore(
            append_markdown_identity_candidate(
              candidates,
              markdown_identity_owned_origin(ir.origin, surface.title_origin),
              ImageTitle(title),
              title,
              image_context,
            ),
          )
        None => ()
      }
      collect_markdown_ir_identity_children(children, candidates, image_context)
    }
    Autolink(_, display, destination, display_origin, destination_origin) => {
      let display_context = append_markdown_identity_candidate(
        candidates,
        display_origin,
        LinkLabel,
        display,
        parent,
      )
      ignore(
        append_markdown_identity_candidate(
          candidates,
          destination_origin,
          LinkDestination(destination),
          destination,
          markdown_identity_child_context(display_context, parent),
        ),
      )
    }
  }
}

///|
fn collect_markdown_ir_identity_children(
  children : ReadOnlyArray[MarkdownIR],
  candidates : Array[MarkdownIdentityCandidate],
  parent : Int32?,
) -> Unit {
  for child in children {
    collect_markdown_ir_identity_candidates(child, candidates, parent)
  }
}
