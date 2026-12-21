///|
#derive(Eq, Debug)
pub struct SourceReplacement {
  priv start : Int32
  priv old_len : Int32
  priv new_text : String
}

///|
fn SourceReplacement::SourceReplacement(
  start~ : Int32,
  old_len~ : Int32,
  new_text~ : String,
) -> SourceReplacement {
  { start, old_len, new_text, }
}

///|
pub fn SourceReplacement::start(self : SourceReplacement) -> Int32 {
  self.start
}

///|
pub fn SourceReplacement::old_len(self : SourceReplacement) -> Int32 {
  self.old_len
}

///|
pub fn SourceReplacement::new_text(self : SourceReplacement) -> String {
  self.new_text
}

///|
pub fn SourceReplacement::old_end(self : SourceReplacement) -> Int32 {
  self.start + self.old_len
}

///|
pub fn SourceReplacement::to_edit(
  self : SourceReplacement,
) -> @text_change.Edit {
  { start: self.start, end: self.start + self.old_len, text: self.new_text, }
}

///|
#derive(Eq, Debug)
pub struct LoweredGraphEdit {
  priv replacements : ReadOnlyArray[SourceReplacement]
  priv new_source : String
  priv change_set : @text_change.ChangeSet
}

///|
fn LoweredGraphEdit::LoweredGraphEdit(
  replacements~ : ArrayView[SourceReplacement],
  new_source~ : String,
  change_set~ : @text_change.ChangeSet,
) -> LoweredGraphEdit {
  {
    replacements: ReadOnlyArray::from_array(replacements),
    new_source,
    change_set,
  }
}

///|
pub fn LoweredGraphEdit::replacements(
  self : LoweredGraphEdit,
) -> ReadOnlyArray[SourceReplacement] {
  self.replacements
}

///|
pub fn LoweredGraphEdit::new_source(self : LoweredGraphEdit) -> String {
  self.new_source
}

///|
pub fn LoweredGraphEdit::change_set(
  self : LoweredGraphEdit,
) -> @text_change.ChangeSet {
  self.change_set
}

///|
fn compare_replacement_start(
  a : SourceReplacement,
  b : SourceReplacement,
) -> Int32 {
  if a.start < b.start {
    -1
  } else if a.start > b.start {
    1
  } else if a.old_end() < b.old_end() {
    -1
  } else if a.old_end() > b.old_end() {
    1
  } else {
    0
  }
}

///|
fn sorted_replacements(
  replacements : Array[SourceReplacement],
) -> Array[SourceReplacement] {
  let ordered = replacements.copy()
  ordered.sort_by(compare_replacement_start)
  ordered
}

///|
fn lowered_from_replacements(
  source : String,
  replacements : Array[SourceReplacement],
) -> LoweredGraphEdit? {
  if replacements.is_empty() {
    return None
  }
  let ordered = sorted_replacements(replacements)
  let edits = ordered.map(SourceReplacement::to_edit)
  let change_set = @text_change.ChangeSet::without_source(
    old_length=source.length(),
    edits=edits[:],
  ) catch {
    _ => return None
  }
  let new_source = change_set.apply(source) catch { _ => return None }
  Some(LoweredGraphEdit(replacements=ordered[:], new_source~, change_set~))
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
fn replacement_for_token(
  token : GraphToken,
  new_text : String,
) -> SourceReplacement {
  SourceReplacement(
    start=token.start,
    old_len=token.end - token.start,
    new_text~,
  )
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
fn removal_replacement_for_param(
  source : String,
  params : ReadOnlyArray[GraphParam],
  index : Int32,
) -> SourceReplacement? {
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
    Some(SourceReplacement(start~, old_len=end - start, new_text=""))
  }
}

///|
/// Lower a parameter edit such as `freq: 440Hz` -> `freq: 880Hz`.
pub fn GraphDoc::set_number(
  self : GraphDoc,
  node~ : String,
  param~ : String,
  value~ : String,
) -> LoweredGraphEdit? {
  if !is_number_text(value) {
    return None
  }
  let target_node = match self.find_node(node) {
    Some(n) => n
    None => return None
  }
  let target_param = match find_param(target_node, param) {
    Some(param) => param
    None => return None
  }
  let token = match
    first_token_with_role(target_param.value_tokens, NumericParameter) {
    Some(token) => token
    None => return None
  }
  lowered_from_replacements(self.source(), [replacement_for_token(token, value)])
}

///|
/// Lower a rename by replacing the binding token and every input-reference token
/// that points at the old binding. Multi-range edits are represented directly
/// in `change_set()`.
pub fn GraphDoc::rename_node(
  self : GraphDoc,
  from~ : String,
  to~ : String,
) -> LoweredGraphEdit? {
  if from == to || !is_identifier_text(to) {
    return None
  }
  if self.find_node(to) is Some(_) {
    return None
  }
  let replacements : Array[SourceReplacement] = []
  let mut found_binding = false
  for node in self.nodes() {
    if node.binding == from {
      found_binding = true
      replacements.push(replacement_for_token(node.binding_token, to))
    }
    for param in node.params {
      if param.value_kind == InputRef {
        for token in param.value_tokens {
          if token.role == InputReference && token.text == from {
            replacements.push(replacement_for_token(token, to))
          }
        }
      }
    }
  }
  if !found_binding {
    return None
  }
  lowered_from_replacements(self.source(), replacements)
}

///|
/// Lower an edge insertion by adding an `input: <binding>` argument before the
/// constructor call's closing parenthesis.
pub fn GraphDoc::add_connection(
  self : GraphDoc,
  target~ : String,
  source~ : String,
) -> LoweredGraphEdit? {
  if !is_identifier_text(source) || self.find_node(source) is None {
    return None
  }
  let node = match self.find_node(target) {
    Some(node) => node
    None => return None
  }
  if find_param(node, "input") is Some(_) {
    return None
  }
  let prefix = if node.connection_separator { ", " } else { "" }
  let text = prefix + "input: " + source
  lowered_from_replacements(self.source(), [
    SourceReplacement(
      start=node.argument_insert_offset,
      old_len=0,
      new_text=text,
    ),
  ])
}

///|
/// Lower an edge removal by deleting the matching input-reference parameter from
/// the target binding's constructor call.
pub fn GraphDoc::remove_connection(
  self : GraphDoc,
  target~ : String,
  param~ : String,
  source~ : String,
) -> LoweredGraphEdit? {
  if !is_identifier_text(param) ||
    !is_identifier_text(source) ||
    self.find_node(source) is None {
    return None
  }
  let node = match self.find_node(target) {
    Some(node) => node
    None => return None
  }
  let index = match connection_param_index(node.params, param, source) {
    Some(index) => index
    None => return None
  }
  let replacement = match
    removal_replacement_for_param(self.source(), node.params, index) {
    Some(replacement) => replacement
    None => return None
  }
  lowered_from_replacements(self.source(), [replacement])
}

///|
/// Lower a new graph node insertion by appending a fresh binding line.
pub fn GraphDoc::add_node(
  self : GraphDoc,
  name~ : String,
  kind~ : String,
) -> LoweredGraphEdit? {
  if !is_identifier_text(name) ||
    !is_identifier_text(kind) ||
    self.find_node(name) is Some(_) {
    return None
  }
  let line = name + " = " + kind + "()"
  let insert_text = if self.source().length() == 0 ||
    self.source().has_suffix("\n") {
    line
  } else {
    "\n" + line
  }
  lowered_from_replacements(self.source(), [
    SourceReplacement(
      start=self.source().length(),
      old_len=0,
      new_text=insert_text,
    ),
  ])
}
