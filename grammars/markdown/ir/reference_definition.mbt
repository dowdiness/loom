///|
#derive(Eq)
priv struct LinkReferenceDefinition {
  normalized_label : String
  destination_value : String
  title_value : String?
  destination_value_origin : Origin
  title_value_origin : Origin?
}

///|
#derive(Eq)
priv struct LinkReferenceDefinitionTable {
  entries : @hashmap.HashMap[String, LinkReferenceDefinition]
}

///|
fn LinkReferenceDefinitionTable::empty() -> LinkReferenceDefinitionTable {
  { entries: @hashmap.HashMap::empty(), }
}

///|
fn LinkReferenceDefinitionTable::lookup(
  self : LinkReferenceDefinitionTable,
  normalized_label : String,
) -> LinkReferenceDefinition? {
  self.entries.get(normalized_label)
}

///|
fn LinkReferenceDefinitionTable::insert_first(
  self : LinkReferenceDefinitionTable,
  definition : LinkReferenceDefinition,
) -> LinkReferenceDefinitionTable {
  if self.lookup(definition.normalized_label) is Some(_) {
    self
  } else {
    { entries: self.entries.insert(definition.normalized_label, definition), }
  }
}

///|
fn link_reference_definition_from_node(
  node : @seam.SyntaxNode,
) -> LinkReferenceDefinition? {
  let definition = @paragraph_text.of_definition(node)
  let text = definition.text
  guard @link_syntax.classify_link_reference_definition(text) is Some(spans) &&
    @link_syntax.defined_label(text) is Some(normalized_label) else {
    return None
  }
  let origin = (start : Int32, end : Int32) => {
    Origin(
      start=definition.source_offset(start),
      end=definition.source_offset(end),
    )
  }
  let (title_value, title_value_origin) = match
    (spans.title_start, spans.title_end) {
    (Some(start), Some(end)) =>
      (
        Some(link_title_value(text[start:end].to_owned())),
        Some(origin(start, end)),
      )
    _ => (None, None)
  }
  Some({
    normalized_label,
    destination_value: decode_markdown_inline_text(
      text[spans.destination_start:spans.destination_end].to_owned(),
    ),
    title_value,
    destination_value_origin: origin(
      spans.destination_start,
      spans.destination_end,
    ),
    title_value_origin,
  })
}

///|
fn collect_link_reference_definitions_walk(
  node : @seam.SyntaxNode,
  table : LinkReferenceDefinitionTable,
) -> LinkReferenceDefinitionTable {
  let kind : @syntax.SyntaxKind = @seam.FromRawKind::from_raw(node.kind())
  if kind is @syntax.LinkReferenceDefinitionNode {
    match link_reference_definition_from_node(node) {
      Some(definition) => table.insert_first(definition)
      None => table
    }
  } else {
    let mut next = table
    for child in node.children() {
      next = collect_link_reference_definitions_walk(child, next)
    }
    next
  }
}

///|
fn collect_link_reference_definitions(
  root : @seam.SyntaxNode,
) -> LinkReferenceDefinitionTable {
  collect_link_reference_definitions_walk(
    root,
    LinkReferenceDefinitionTable::empty(),
  )
}
