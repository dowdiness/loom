///|
#derive(Eq)
#warnings("-unused_field")
priv struct LinkReferenceDefinition {
  normalized_label : String
  destination_value : String
  title_value : String?
  definition_origin : MarkdownIROrigin
  label_value_origin : MarkdownIROrigin
  destination_value_origin : MarkdownIROrigin
  title_value_origin : MarkdownIROrigin?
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
#warnings("-unused_value")
fn LinkReferenceDefinitionTable::length(
  self : LinkReferenceDefinitionTable,
) -> Int32 {
  self.entries.length()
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
fn normalize_link_reference_label(label : String) -> String {
  let builder = StringBuilder::StringBuilder()
  let mut has_content = false
  let mut pending_space = false
  for ch in label {
    match ch {
      ' ' | '\t' | '\r' | '\n' => if has_content { pending_space = true }
      _ => {
        if pending_space {
          builder.write_char(' ')
        }
        builder.write_char(ch)
        has_content = true
        pending_space = false
      }
    }
  }
  @casefold.casefold(builder.to_string())
}

///|
fn link_reference_definition_from_node(
  node : @seam.SyntaxNode,
) -> LinkReferenceDefinition? {
  let source = node.text()
  guard @link_syntax.classify_link_reference_definition(source)
    is Some(definition) else {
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
    (Some(start), Some(end)) =>
      Some(MarkdownIROrigin(start=base + start, end=base + end))
    _ => None
  }
  Some({
    normalized_label: normalize_link_reference_label(
      source[definition.label_start:definition.label_end].to_owned(),
    ),
    destination_value: decode_markdown_inline_text(
      source[definition.destination_start:definition.destination_end].to_owned(),
    ),
    title_value,
    definition_origin: MarkdownIROrigin(start=base, end=base + definition.end),
    label_value_origin: MarkdownIROrigin(
      start=base + definition.label_start,
      end=base + definition.label_end,
    ),
    destination_value_origin: MarkdownIROrigin(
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
