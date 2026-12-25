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
    InvalidChange(err) => logger.write_string("invalid text change: \{err}")
  }
}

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
  match graph_step_lexer(text[:]) {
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
fn find_param(node : GraphNode, name : String) -> GraphParam? {
  for param in node.params {
    if param.name == name {
      return Some(param)
    }
  }
  None
}

///|
fn first_token_with_role(
  tokens : ReadOnlyArray[GraphToken],
  role : GraphTokenRole,
) -> GraphToken? {
  for token in tokens {
    if token.role == role {
      return Some(token)
    }
  }
  None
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
fn graph_param_input_reference(param : GraphParam) -> String? {
  if param.value_kind != InputRef {
    return None
  }
  match first_token_with_role(param.value_tokens, InputReference) {
    Some(token) => Some(token.text)
    None => None
  }
}

///|
fn connection_param_index(
  params : ReadOnlyArray[GraphParam],
  parameter : String,
  input_ref : String,
) -> Int32? {
  for index, param in params {
    if param.name == parameter &&
      graph_param_input_reference(param) == Some(input_ref) {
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
  guard find_param(target_node, param) is Some(target_param) else {
    raise ParamNotFound(node~, param~)
  }
  guard first_token_with_role(target_param.value_tokens, NumericParameter)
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
  guard from != to else { raise UnchangedBinding(from) }
  guard is_identifier_text(to) else { raise InvalidIdentifier(to) }
  guard self.find_node(to) is None else { raise DuplicateBinding(to) }
  let edits : Array[@text_change.Edit] = []
  let mut found_binding = false
  for node in self.nodes() {
    if node.binding == from {
      found_binding = true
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
  guard found_binding else { raise NodeNotFound(from) }
  change_set_from_edits(self.source(), edits[:])
}

///|
/// Lower an edge insertion by adding an `input: <binding>` argument before the
/// constructor call's closing parenthesis.
pub fn GraphDoc::add_connection(
  self : GraphDoc,
  target~ : String,
  source~ : String,
) -> @text_change.ChangeSet raise LoweringError {
  guard is_identifier_text(source) else { raise InvalidIdentifier(source) }
  guard self.find_node(source) is Some(_) else { raise NodeNotFound(source) }
  guard self.find_node(target) is Some(node) else { raise NodeNotFound(target) }
  guard find_param(node, "input") is None else {
    raise ParamAlreadyExists(node=target, param="input")
  }
  let prefix = if node.connection_separator { ", " } else { "" }
  let text = prefix + "input: " + source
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
