///|
pub(all) struct LinkReferenceDefinitionMatch {
  end : Int32
  label_start : Int32
  label_end : Int32
  destination_start : Int32
  destination_end : Int32
  title_start : Int32?
  title_end : Int32?
}

///|
fn skip_reference_spaces(input : String, start : Int32) -> Int32 {
  let mut cursor = start
  while cursor < input.length() {
    match input.get_char(cursor) {
      Some(' ') | Some('\t') => cursor = cursor + 1
      _ => break
    }
  }
  cursor
}

///|
fn reference_backslash_escape_end(input : String, start : Int32) -> Int32? {
  guard input.get_char(start) is Some('\\') && start + 1 < input.length() else {
    return None
  }
  match input.get_char(start + 1) {
    Some(ch) if ch.is_ascii_punctuation() =>
      Some(@line_metrics.next_char_offset(input, start + 1))
    _ => None
  }
}

///|
/// Read the destination of an inline link; a `)` that nothing opened ends it.
fn consume_inline_destination(input : String, start : Int32) -> Int32? {
  guard start < input.length() else { return None }
  if input.get_char(start) is Some('<') {
    let mut cursor = start + 1
    while cursor < input.length() {
      match input.get_char(cursor) {
        Some('>') => return Some(cursor + 1)
        Some('<') | Some('\r') | Some('\n') | None => return None
        Some('\\') =>
          match reference_backslash_escape_end(input, cursor) {
            Some(after_escape) => cursor = after_escape
            None => cursor = cursor + 1
          }
        Some(_) => cursor = @line_metrics.next_char_offset(input, cursor)
      }
    }
    return None
  }
  let mut cursor = start
  let mut depth = 0
  while cursor < input.length() {
    match input.get_char(cursor) {
      Some('\\') =>
        match reference_backslash_escape_end(input, cursor) {
          Some(after_escape) => cursor = after_escape
          None => cursor = cursor + 1
        }
      Some('(') => {
        guard depth < 32 else { return None }
        depth = depth + 1
        cursor = cursor + 1
      }
      Some(')') if depth > 0 => {
        depth = depth - 1
        cursor = cursor + 1
      }
      Some(' ') | Some(')') | Some('\t') | Some('\r') | Some('\n') | None =>
        break
      Some(ch) if ch.to_int() < 0x20 || ch.to_int() == 0x7F => return None
      Some(_) => cursor = @line_metrics.next_char_offset(input, cursor)
    }
  }
  if cursor > start && depth == 0 {
    Some(cursor)
  } else {
    None
  }
}

///|
fn consume_reference_title(input : String, start : Int32) -> Int32? {
  let open = match input.get_char(start) {
    Some('\"') => '\"'
    Some('\'') => '\''
    Some('(') => '('
    _ => return None
  }
  let close = if open == '(' { ')' } else { open }
  let mut cursor = start + 1
  while cursor < input.length() {
    match input.get_char(cursor) {
      Some(ch) if ch == close => return Some(cursor + 1)
      Some('(') if open == '(' => return None
      Some('\r') | Some('\n') => {
        guard reference_line_ending_end(input, cursor) is Some(after_newline) else {
          return None
        }
        let next_content = skip_reference_spaces(input, after_newline)
        guard reference_line_ending_end(input, next_content) is None else {
          return None
        }
        cursor = after_newline
      }
      None => return None
      Some('\\') =>
        match reference_backslash_escape_end(input, cursor) {
          Some(after_escape) => cursor = after_escape
          None => cursor = cursor + 1
        }
      Some(_) => cursor = @line_metrics.next_char_offset(input, cursor)
    }
  }
  None
}

///|
pub fn reference_line_ending_end(input : String, start : Int32) -> Int32? {
  guard start >= 0 && start < input.length() else { return None }
  match input.unsafe_view(start~, end=input.length()) {
    ['\r', '\n', ..] => Some(start + 2)
    ['\r', ..] | ['\n', ..] => Some(start + 1)
    _ => None
  }
}

///|
/// A forward-only view over reference-definition source pieces. Parser
/// lookahead supplies zero-copy token views and ends the sequence at a blank
/// line; String classification supplies one whole-source view. Every supplied
/// piece is inspected at most once. `inspected` is retained as a deterministic
/// work measure for the private adversarial test.
pub struct ReferenceDefinitionCursor {
  piece_at : (Int32) -> StringView?
  mut piece_index : Int32
  mut piece : StringView
  mut piece_offset : Int32
  mut offset : Int32
  mut inspected : Int32
  mut exhausted : Bool
}

///|
pub fn new_reference_definition_cursor(
  piece_at : (Int32) -> StringView?,
) -> ReferenceDefinitionCursor {
  {
    piece_at,
    piece_index: 0,
    piece: Default::default(),
    piece_offset: 0,
    offset: 0,
    inspected: 0,
    exhausted: false,
  }
}

///|
fn ReferenceDefinitionCursor::ensure_piece(
  self : ReferenceDefinitionCursor,
) -> Bool {
  while self.piece_offset >= self.piece.length() && !self.exhausted {
    match (self.piece_at)(self.piece_index) {
      Some(piece) => {
        self.piece_index = self.piece_index + 1
        self.piece = piece
        self.piece_offset = 0
        self.inspected = self.inspected + piece.length()
      }
      None => self.exhausted = true
    }
  }
  !self.exhausted
}

///|
/// The next character, or `None` at the end. Half of a surrogate pair is no
/// character, but it is passed like one.
fn ReferenceDefinitionCursor::peek(self : ReferenceDefinitionCursor) -> Char? {
  guard self.ensure_piece() else { return None }
  Some(self.piece.get_char(self.piece_offset).unwrap_or('\u{FFFD}'))
}

///|
fn ReferenceDefinitionCursor::advance(
  self : ReferenceDefinitionCursor,
) -> Char? {
  match self.peek() {
    Some(ch) => {
      let width = ch.utf16_len()
      self.piece_offset = self.piece_offset + width
      self.offset = self.offset + width
      Some(ch)
    }
    None => None
  }
}

///|
fn ReferenceDefinitionCursor::skip_spaces(
  self : ReferenceDefinitionCursor,
) -> Unit {
  while self.peek() is Some(' ' | '\t') {
    ignore(self.advance())
  }
}

///|
fn ReferenceDefinitionCursor::consume_line_ending(
  self : ReferenceDefinitionCursor,
) -> Bool {
  match self.peek() {
    Some('\r') => {
      ignore(self.advance())
      if self.peek() is Some('\n') {
        ignore(self.advance())
      }
      true
    }
    Some('\n') => {
      ignore(self.advance())
      true
    }
    _ => false
  }
}

///|
fn ReferenceDefinitionCursor::consume_backslash_escape(
  self : ReferenceDefinitionCursor,
) -> Int32 {
  guard self.peek() is Some('\\') else { return 0 }
  ignore(self.advance())
  match self.peek() {
    Some(ch) if ch.is_ascii_punctuation() => {
      ignore(self.advance())
      2
    }
    _ => 1
  }
}

///|
fn ReferenceDefinitionCursor::consume_label(
  self : ReferenceDefinitionCursor,
) -> (Int32, Int32, Bool)? {
  guard self.peek() is Some('[') else { return None }
  ignore(self.advance())
  let label_start = self.offset
  let mut content_chars = 0
  let mut has_non_whitespace = false
  while content_chars <= REFERENCE_LABEL_MAX_CHARACTERS {
    match self.peek() {
      Some(']') => {
        guard content_chars > 0 else { return None }
        let label_end = self.offset
        ignore(self.advance())
        return Some((label_start, label_end, has_non_whitespace))
      }
      Some('[') | None => return None
      Some('\r') | Some('\n') => {
        guard self.consume_line_ending() else { return None }
        content_chars = content_chars + 1
        while self.peek() is Some(' ' | '\t') {
          ignore(self.advance())
          content_chars = content_chars + 1
        }
        guard !(self.peek() is Some('\r' | '\n')) else { return None }
      }
      Some('\\') => {
        content_chars = content_chars + self.consume_backslash_escape()
        has_non_whitespace = true
      }
      Some(ch) => {
        ignore(self.advance())
        content_chars = content_chars + 1
        match ch {
          ' ' | '\t' => ()
          _ => has_non_whitespace = true
        }
      }
    }
  }
  None
}

///|
fn ReferenceDefinitionCursor::consume_destination(
  self : ReferenceDefinitionCursor,
) -> (Int32, Int32)? {
  let start = self.offset
  guard self.peek() is Some(_) else { return None }
  if self.peek() is Some('<') {
    ignore(self.advance())
    let value_start = self.offset
    while true {
      match self.peek() {
        Some('>') => {
          let value_end = self.offset
          ignore(self.advance())
          return Some((value_start, value_end))
        }
        Some('<') | Some('\r') | Some('\n') | None => return None
        Some('\\') => ignore(self.consume_backslash_escape())
        Some(_) => ignore(self.advance())
      }
    }
  }
  let mut depth = 0
  while true {
    match self.peek() {
      Some('\\') => ignore(self.consume_backslash_escape())
      Some('(') => {
        guard depth < 32 else { return None }
        depth = depth + 1
        ignore(self.advance())
      }
      Some(')') if depth > 0 => {
        depth = depth - 1
        ignore(self.advance())
      }
      Some(')') => return None
      Some(' ') | Some('\t') | Some('\r') | Some('\n') | None => break
      Some(ch) if ch.to_int() < 0x20 || ch.to_int() == 0x7F => return None
      Some(_) => ignore(self.advance())
    }
  }
  if self.offset > start && depth == 0 {
    Some((start, self.offset))
  } else {
    None
  }
}

///|
fn ReferenceDefinitionCursor::consume_title(
  self : ReferenceDefinitionCursor,
) -> (Int32, Int32)? {
  let open = match self.peek() {
    Some('\"') => '\"'
    Some('\'') => '\''
    Some('(') => '('
    _ => return None
  }
  ignore(self.advance())
  let value_start = self.offset
  let close = if open == '(' { ')' } else { open }
  while true {
    match self.peek() {
      Some(ch) if ch == close => {
        let value_end = self.offset
        ignore(self.advance())
        return Some((value_start, value_end))
      }
      Some('(') if open == '(' => return None
      Some('\r') | Some('\n') => {
        guard self.consume_line_ending() else { return None }
        self.skip_spaces()
        guard !(self.peek() is Some('\r' | '\n')) else { return None }
      }
      None => return None
      Some('\\') => ignore(self.consume_backslash_escape())
      Some(_) => ignore(self.advance())
    }
  } nobreak {
    None
  }
}

///|
fn ReferenceDefinitionCursor::finish_line(
  self : ReferenceDefinitionCursor,
) -> Int32? {
  self.skip_spaces()
  if self.consume_line_ending() || self.peek() is None {
    Some(self.offset)
  } else {
    None
  }
}

///|
fn reference_definition_match(
  end : Int32,
  label_start : Int32,
  label_end : Int32,
  destination_start : Int32,
  destination_end : Int32,
  title_start : Int32?,
  title_end : Int32?,
) -> LinkReferenceDefinitionMatch {
  {
    end,
    label_start,
    label_end,
    destination_start,
    destination_end,
    title_start,
    title_end,
  }
}

///|
pub fn scan_reference_definition_cursor(
  cursor : ReferenceDefinitionCursor,
) -> LinkReferenceDefinitionMatch? {
  // Keep this recognizer monotonic: optional multiline labels and titles move
  // the same cursor forward instead of rebuilding and rescanning a suffix.
  let mut initial_spaces = 0
  while cursor.peek() is Some(' ') {
    ignore(cursor.advance())
    initial_spaces = initial_spaces + 1
  }
  guard initial_spaces <= 3 else { return None }
  guard cursor.consume_label()
    is Some((label_start, label_end, label_has_content)) else {
    return None
  }
  guard cursor.peek() is Some(':') else { return None }
  ignore(cursor.advance())
  cursor.skip_spaces()
  let destination_on_next_line = cursor.consume_line_ending()
  if destination_on_next_line {
    cursor.skip_spaces()
  }
  guard cursor.consume_destination()
    is Some((destination_start, destination_end)) else {
    return None
  }
  let after_destination = cursor.offset
  guard label_has_content else { return None }
  cursor.skip_spaces()
  let after_destination_space = cursor.offset
  if after_destination_space > after_destination {
    match cursor.peek() {
      Some('\"' | '\'' | '(') =>
        match cursor.consume_title() {
          Some((title_start, title_end)) =>
            match cursor.finish_line() {
              Some(end) =>
                return Some(
                  reference_definition_match(
                    end,
                    label_start,
                    label_end,
                    destination_start,
                    destination_end,
                    Some(title_start),
                    Some(title_end),
                  ),
                )
              None => return None
            }
          None => return None
        }
      _ => ()
    }
  }
  if cursor.consume_line_ending() {
    let definition_end = cursor.offset
    cursor.skip_spaces()
    match cursor.peek() {
      Some('\"' | '\'' | '(') =>
        match cursor.consume_title() {
          Some((title_start, title_end)) =>
            match cursor.finish_line() {
              Some(end) =>
                Some(
                  reference_definition_match(
                    end,
                    label_start,
                    label_end,
                    destination_start,
                    destination_end,
                    Some(title_start),
                    Some(title_end),
                  ),
                )
              None =>
                Some(
                  reference_definition_match(
                    definition_end,
                    label_start,
                    label_end,
                    destination_start,
                    destination_end,
                    None,
                    None,
                  ),
                )
            }
          None =>
            Some(
              reference_definition_match(
                definition_end,
                label_start,
                label_end,
                destination_start,
                destination_end,
                None,
                None,
              ),
            )
        }
      _ =>
        Some(
          reference_definition_match(
            definition_end,
            label_start,
            label_end,
            destination_start,
            destination_end,
            None,
            None,
          ),
        )
    }
  } else if cursor.peek() is None {
    Some(
      reference_definition_match(
        cursor.offset,
        label_start,
        label_end,
        destination_start,
        destination_end,
        None,
        None,
      ),
    )
  } else {
    None
  }
}

///|
pub fn classify_link_reference_definition(
  input : String,
) -> LinkReferenceDefinitionMatch? {
  let source = input[:]
  scan_reference_definition_cursor(
    new_reference_definition_cursor(index => {
      if index == 0 {
        Some(source)
      } else {
        None
      }
    }),
  )
}

///|
/// Where the parts of `(destination "title")` lie; `closer` is its last `)`.
pub(all) struct InlineLinkTargetSpans {
  destination_start : Int32
  destination_end : Int32
  title_start : Int32?
  title_end : Int32?
  closer : Int32
}

///|
fn skip_inline_link_target_spaces(input : String, start : Int32) -> Int32 {
  let mut cursor = start
  while cursor < input.length() {
    match input.get_char(cursor) {
      Some(' ') | Some('\t') | Some('\r') | Some('\n') => cursor = cursor + 1
      _ => break
    }
  }
  cursor
}

///|
/// Read an inline link target whose `(` is at `opener`.
pub fn scan_inline_link_target(
  input : String,
  opener : Int32,
) -> InlineLinkTargetSpans? {
  let start = skip_inline_link_target_spaces(input, opener + 1)
  if input.get_char(start) is Some(')') {
    return Some({
      destination_start: start,
      destination_end: start,
      title_start: None,
      title_end: None,
      closer: start,
    })
  }
  guard consume_inline_destination(input, start) is Some(end) else {
    return None
  }
  let angle = if input.get_char(start) is Some('<') { 1 } else { 0 }
  let destination_start = start + angle
  let destination_end = end - angle
  let after_spaces = skip_inline_link_target_spaces(input, end)
  if input.get_char(after_spaces) is Some(')') {
    return Some({
      destination_start,
      destination_end,
      title_start: None,
      title_end: None,
      closer: after_spaces,
    })
  }
  guard after_spaces > end &&
    consume_reference_title(input, after_spaces) is Some(after_title) else {
    return None
  }
  let closer = skip_inline_link_target_spaces(input, after_title)
  guard input.get_char(closer) is Some(')') else { return None }
  Some({
    destination_start,
    destination_end,
    title_start: Some(after_spaces + 1),
    title_end: Some(after_title - 1),
    closer,
  })
}

///|
const REFERENCE_LABEL_MAX_CHARACTERS : Int32 = 999

///|
/// The `]` of the reference label whose `[` is at `opener`. A label holds no
/// bracket that is not escaped.
pub fn scan_reference_label(input : String, opener : Int32) -> Int32? {
  let mut cursor = opener + 1
  for _ in 0..<=REFERENCE_LABEL_MAX_CHARACTERS {
    guard cursor < input.length() else { return None }
    match input.code_unit_at(cursor) {
      ']' => return Some(cursor)
      '[' => return None
      '\\' if input.get_char(cursor + 1) is Some('[' | ']' | '\\') =>
        cursor += 2
      _ => cursor = @line_metrics.next_char_offset(input, cursor)
    }
  }
  None
}

///|
/// The form in which labels are compared, or `None` for text that is blank or
/// too long to be one. CommonMark counts Unicode characters.
pub fn reference_label(text : String) -> String? {
  let mut cursor = 0
  let mut characters = 0
  while cursor < text.length() {
    if characters == REFERENCE_LABEL_MAX_CHARACTERS {
      return None
    }
    cursor = match reference_line_ending_end(text, cursor) {
      Some(after_line_ending) => after_line_ending
      None => @line_metrics.next_char_offset(text, cursor)
    }
    characters += 1
  }
  let builder = StringBuilder()
  let mut has_content = false
  let mut pending_space = false
  for ch in text {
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
  if has_content {
    Some(@casefold.casefold(builder.to_string()))
  } else {
    None
  }
}

///|
/// A definition that the parser found, and the label it defines.
pub struct DefinitionSyntax {
  label : String
  spans : LinkReferenceDefinitionMatch
}

///|
/// Read a definition's text again. The parser decided what is a definition, so
/// any other text is a defect.
pub fn DefinitionSyntax::DefinitionSyntax(text : String) -> DefinitionSyntax {
  guard classify_link_reference_definition(text) is Some(spans) &&
    reference_label(text[spans.label_start:spans.label_end].to_owned())
    is Some(label) else {
    abort("text of a reference definition does not define a label")
  }
  { label, spans, }
}
