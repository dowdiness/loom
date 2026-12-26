///|
#derive(Eq, @debug.Debug)
pub(all) suberror LoweringError {
  InvalidIdentifier(String)
  InvalidNumber(String)
  NodeNotFound(String)
  DuplicateBinding(String)
  UnchangedBinding(String)
  ParamNotFound(node~ : String, param~ : String)
  ParamNotNumeric(node~ : String, param~ : String)
  ParamAlreadyExists(node~ : String, param~ : String)
  ConnectionNotFound(target~ : String, param~ : String, source~ : String)
  NoNodesSpecified
  StillReferenced(node~ : String, by~ : String)
  InvalidChange(@text_change.ChangeError)
}

///|
pub impl Show for LoweringError with fn output(self, logger) {
  match self {
    InvalidIdentifier(value) =>
      logger.write_string("invalid identifier '\{value}'")
    InvalidNumber(value) => logger.write_string("invalid number '\{value}'")
    NodeNotFound(name) => logger.write_string("node '\{name}' not found")
    DuplicateBinding(name) =>
      logger.write_string("binding '\{name}' already exists")
    UnchangedBinding(name) =>
      logger.write_string("binding '\{name}' is unchanged")
    ParamNotFound(node~, param~) =>
      logger.write_string("parameter '\{param}' not found on node '\{node}'")
    ParamNotNumeric(node~, param~) =>
      logger.write_string(
        "parameter '\{param}' on node '\{node}' is not numeric",
      )
    ParamAlreadyExists(node~, param~) =>
      logger.write_string(
        "parameter '\{param}' already exists on node '\{node}'",
      )
    ConnectionNotFound(target~, param~, source~) =>
      logger.write_string(
        "connection '\{param}: \{source}' not found on node '\{target}'",
      )
    NoNodesSpecified => logger.write_string("no nodes specified to remove")
    StillReferenced(node~, by~) =>
      logger.write_string("node '\{node}' is still referenced by '\{by}'")
    InvalidChange(err) => logger.write_string("invalid text change: \{err}")
  }
}

///|
pub extend LoweringError with Show::{to_string}

///|
fn change_set_from_edits(
  source : String,
  edits : ArrayView[@text_change.Edit],
) -> @text_change.ChangeSet raise LoweringError {
  @text_change.ChangeSet(source~, edits~) catch {
    err => raise InvalidChange(err)
  }
}

///|
fn lexes_as_single_token(text : String, expected : Token) -> Bool {
  if text.length() == 0 {
    return false
  }
  match graph_step_lexer(@loom.LexCursor(text)) {
    Token(tok, len~) if tok == expected && len == text.length() => true
    _ => false
  }
}

///|
fn is_identifier_text(text : String) -> Bool {
  lexes_as_single_token(text, Identifier)
}

///|
fn is_number_text(text : String) -> Bool {
  lexes_as_single_token(text, Number)
}

///|
fn edit_for_token(token : GraphToken, text : String) -> @text_change.Edit {
  { start: token.start, end: token.end, text, }
}

///|
fn horizontal_space(code_unit : UInt16) -> Bool {
  code_unit == ' ' || code_unit == '\t'
}

///|
fn param_start_after_lparen_space(source : String, start : Int32) -> Int32 {
  let mut cursor = start
  while cursor > 0 && horizontal_space(source[cursor - 1]) {
    cursor -= 1
  }
  if cursor > 0 && source[cursor - 1] == '(' {
    cursor
  } else {
    start
  }
}

///|
fn param_end_before_rparen_space(source : String, end : Int32) -> Int32 {
  let mut cursor = end
  while cursor < source.length() && horizontal_space(source[cursor]) {
    cursor += 1
  }
  if cursor < source.length() && source[cursor] == ')' {
    return cursor
  }
  if cursor < source.length() && source[cursor] == ',' {
    cursor += 1
    while cursor < source.length() && horizontal_space(source[cursor]) {
      cursor += 1
    }
    if cursor < source.length() && source[cursor] == ')' {
      return cursor
    }
  }
  end
}

///|
fn graph_param_text_end(param : GraphParam) -> Int32? {
  if param.value_tokens.is_empty() {
    return None
  }
  let mut end = param.name_token.end
  for token in param.value_tokens {
    if token.end > end {
      end = token.end
    }
  }
  Some(end)
}

///|
fn connection_param_index(
  params : ReadOnlyArray[GraphParam],
  parameter : String,
  input_ref : String,
) -> Int32? {
  for index, param in params {
    if param.name == parameter && param.input_reference() == Some(input_ref) {
      return Some(index)
    }
  }
  None
}

///|
fn removal_edit_for_param(
  source : String,
  params : ReadOnlyArray[GraphParam],
  index : Int32,
) -> @text_change.Edit? {
  if index < 0 || index >= params.length() {
    return None
  }
  let param = params[index]
  let param_start = if index == 0 {
    param_start_after_lparen_space(source, param.name_token.start)
  } else {
    param.name_token.start
  }
  let param_end = match graph_param_text_end(param) {
    Some(end) =>
      if index + 1 < params.length() {
        end
      } else {
        param_end_before_rparen_space(source, end)
      }
    None => return None
  }
  let (start, end) = if index + 1 < params.length() {
    (param_start, params[index + 1].name_token.start)
  } else if index > 0 {
    match graph_param_text_end(params[index - 1]) {
      Some(previous_end) => (previous_end, param_end)
      None => return None
    }
  } else {
    (param_start, param_end)
  }
  if start > end {
    None
  } else {
    Some({ start, end, text: "", })
  }
}

///|
/// Lower a parameter edit such as `freq: 440Hz` -> `freq: 880Hz`.
pub fn GraphDoc::set_number(
  self : GraphDoc,
  node~ : String,
  param~ : String,
  value~ : String,
) -> @text_change.ChangeSet raise LoweringError {
  guard is_number_text(value) else { raise InvalidNumber(value) }
  guard self.find_node(node) is Some(target_node) else {
    raise NodeNotFound(node)
  }
  guard target_node.params
    .iter()
    .find_first(candidate => candidate.name == param)
    is Some(target_param) else {
    raise ParamNotFound(node~, param~)
  }
  guard target_param.value_tokens
    .iter()
    .find_first(token => token.role == NumericParameter)
    is Some(token) else {
    raise ParamNotNumeric(node~, param~)
  }
  change_set_from_edits(self.source(), [edit_for_token(token, value)])
}

///|
/// Lower a rename by replacing the binding token and every input-reference token
/// that points at the old binding.
pub fn GraphDoc::rename_node(
  self : GraphDoc,
  from~ : String,
  to~ : String,
) -> @text_change.ChangeSet raise LoweringError {
  guard self.find_node(from) is Some(_) else { raise NodeNotFound(from) }
  guard from != to else { raise UnchangedBinding(from) }
  guard is_identifier_text(to) else { raise InvalidIdentifier(to) }
  guard self.find_node(to) is None else { raise DuplicateBinding(to) }
  let edits : Array[@text_change.Edit] = []
  for node in self.nodes() {
    if node.binding == from {
      edits.push(edit_for_token(node.binding_token, to))
    }
    for param in node.params {
      if param.value_kind == InputRef {
        for token in param.value_tokens {
          if token.role == InputReference && token.text == from {
            edits.push(edit_for_token(token, to))
          }
        }
      }
    }
  }
  change_set_from_edits(self.source(), edits[:])
}

///|
/// Lower an edge insertion by adding a `<param>: <binding>` argument (default
/// `input`) before the constructor call's closing parenthesis.
pub fn GraphDoc::add_connection(
  self : GraphDoc,
  target~ : String,
  source~ : String,
  param~ : String = "input",
) -> @text_change.ChangeSet raise LoweringError {
  guard is_identifier_text(target) else { raise InvalidIdentifier(target) }
  guard is_identifier_text(param) else { raise InvalidIdentifier(param) }
  guard is_identifier_text(source) else { raise InvalidIdentifier(source) }
  guard self.find_node(source) is Some(_) else { raise NodeNotFound(source) }
  guard self.find_node(target) is Some(node) else { raise NodeNotFound(target) }
  guard node.params.iter().find_first(candidate => candidate.name == param)
    is None else {
    raise ParamAlreadyExists(node=target, param~)
  }
  let prefix = if node.connection_separator { ", " } else { "" }
  let text = prefix + param + ": " + source
  let offset = node.argument_insert_offset
  change_set_from_edits(self.source(), [{ start: offset, end: offset, text, }])
}

///|
/// Lower an edge removal by deleting the matching input-reference parameter from
/// the target binding's constructor call.
pub fn GraphDoc::remove_connection(
  self : GraphDoc,
  target~ : String,
  param~ : String,
  source~ : String,
) -> @text_change.ChangeSet raise LoweringError {
  guard is_identifier_text(target) else { raise InvalidIdentifier(target) }
  guard is_identifier_text(param) else { raise InvalidIdentifier(param) }
  guard is_identifier_text(source) else { raise InvalidIdentifier(source) }
  guard self.find_node(source) is Some(_) else { raise NodeNotFound(source) }
  guard self.find_node(target) is Some(node) else { raise NodeNotFound(target) }
  guard connection_param_index(node.params, param, source) is Some(index) else {
    raise ConnectionNotFound(target~, param~, source~)
  }
  guard removal_edit_for_param(self.source(), node.params, index) is Some(edit) else {
    raise ConnectionNotFound(target~, param~, source~)
  }
  change_set_from_edits(self.source(), [edit])
}

///|
/// Lower a new graph node insertion by appending a fresh binding line.
pub fn GraphDoc::add_node(
  self : GraphDoc,
  name~ : String,
  kind~ : String,
) -> @text_change.ChangeSet raise LoweringError {
  guard is_identifier_text(name) else { raise InvalidIdentifier(name) }
  guard is_identifier_text(kind) else { raise InvalidIdentifier(kind) }
  guard self.find_node(name) is None else { raise DuplicateBinding(name) }
  let line = name + " = " + kind + "()"
  let insert_text = if self.source().length() == 0 ||
    self.source().has_suffix("\n") {
    line
  } else {
    "\n" + line
  }
  let offset = self.source().length()
  change_set_from_edits(self.source(), [
    { start: offset, end: offset, text: insert_text, },
  ])
}

///|
fn line_end_after_break(source : String, end : Int32) -> Int32 {
  if end >= source.length() {
    end
  } else if source[end] == '\r' {
    if end + 1 < source.length() && source[end + 1] == '\n' {
      end + 2
    } else {
      end + 1
    }
  } else if source[end] == '\n' {
    end + 1
  } else {
    end
  }
}

///|
fn previous_line_break_start(source : String, start : Int32) -> Int32 {
  if start >= 2 && source[start - 2] == '\r' && source[start - 1] == '\n' {
    start - 2
  } else if start >= 1 &&
    (source[start - 1] == '\n' || source[start - 1] == '\r') {
    start - 1
  } else {
    start
  }
}

///|
fn resolve_nodes_to_remove(
  doc : GraphDoc,
  names : ArrayView[String],
) -> Array[GraphNode] raise LoweringError {
  guard !names.is_empty() else { raise NoNodesSpecified }
  let resolved : Array[GraphNode] = []
  let seen : Array[String] = []
  for name in names {
    guard doc.find_node(name) is Some(node) else { raise NodeNotFound(name) }
    if !seen.contains(node.binding) {
      seen.push(node.binding)
      resolved.push(node)
    }
  }
  resolved
}

///|
fn ensure_unreferenced(
  doc : GraphDoc,
  removed_bindings : Array[String],
) -> Unit raise LoweringError {
  for node in doc.nodes() {
    if !removed_bindings.contains(node.binding) {
      for param in node.params {
        match param.input_reference() {
          Some(target) if removed_bindings.contains(target) =>
            raise StillReferenced(node=target, by=node.binding)
          _ => ()
        }
      }
    }
  }
}

///|
fn merge_deletion_spans(
  source : String,
  spans : Array[(Int32, Int32)],
) -> Array[@text_change.Edit] {
  let ordered = spans.copy()
  ordered.sort_by(Compare::compare)
  let merged : Array[(Int32, Int32)] = []
  for span in ordered {
    if merged.is_empty() {
      merged.push(span)
    } else {
      let last_index = merged.length() - 1
      let (last_start, last_end) = merged[last_index]
      if span.0 <= last_end {
        if span.1 > last_end {
          merged[last_index] = (last_start, span.1)
        }
      } else {
        merged.push(span)
      }
    }
  }
  merged.map(span => {
    let (start, end) = span
    let adjusted_start = if end == source.length() {
      previous_line_break_start(source, start)
    } else {
      start
    }
    { start: adjusted_start, end, text: "", }
  })
}

///|
/// Lower a node removal by deleting each target binding's statement line.
/// Raises `NoNodesSpecified`, `NodeNotFound`, or `StillReferenced` when the
/// removal is invalid.
pub fn GraphDoc::remove_nodes(
  self : GraphDoc,
  nodes : ArrayView[String],
) -> @text_change.ChangeSet raise LoweringError {
  let targets = resolve_nodes_to_remove(self, nodes)
  let removed_bindings = targets.map(GraphNode::binding)
  ensure_unreferenced(self, removed_bindings)
  let source = self.source()
  let spans = targets.map(node => {
    (node.start, line_end_after_break(source, node.end))
  })
  let edits = merge_deletion_spans(source, spans)
  change_set_from_edits(source, edits[:])
}
