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
  let source = node.text()
  guard @link_syntax.classify_link_reference_definition(source)
    is Some(definition) &&
    @link_syntax.defined_label(source) is Some(normalized_label) else {
    return None
  }
  let base = node.start()
  let title_value = match (definition.title_start, definition.title_end) {
    (Some(start), Some(end)) =>
      Some(decode_markdown_inline_text(source[start:end].to_owned()))
    _ => None
  }
  let title_value_origin = match
    (definition.title_start, definition.title_end) {
    (Some(start), Some(end)) => Some(Origin(start=base + start, end=base + end))
    _ => None
  }
  Some({
    normalized_label,
    destination_value: decode_markdown_inline_text(
      source[definition.destination_start:definition.destination_end].to_owned(),
    ),
    title_value,
    destination_value_origin: Origin(
      start=base + definition.destination_start,
      end=base + definition.destination_end,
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
