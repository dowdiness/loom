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
pub fn skip_reference_spaces(input : String, start : Int32) -> Int32 {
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
pub fn consume_reference_destination(input : String, start : Int32) -> Int32? {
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
      Some(')') => return None
      Some(' ') | Some('\t') | Some('\r') | Some('\n') | None => break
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
pub fn consume_reference_title(input : String, start : Int32) -> Int32? {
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
fn ReferenceDefinitionCursor::peek(self : ReferenceDefinitionCursor) -> Char? {
  if self.ensure_piece() {
    self.piece.get_char(self.piece_offset)
  } else {
    None
  }
}

///|
fn ReferenceDefinitionCursor::advance(
  self : ReferenceDefinitionCursor,
) -> Char? {
  match self.peek() {
    Some(ch) => {
      let width = if ch.to_int() > 0xFFFF { 2 } else { 1 }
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
  while content_chars <= 999 {
    match self.peek() {
      Some(']') if content_chars > 0 => {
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
) -> (Int32, Int32, Bool)? {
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
          return Some((value_start, value_end, true))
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
    Some((start, self.offset, false))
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
pub(all) enum ReferenceDefinitionScanOutcome {
  ReferenceDefinitionFound(LinkReferenceDefinitionMatch)
  InvalidAngleDestinationLiteral
  NoReferenceDefinition
}

///|
pub fn scan_reference_definition_cursor(
  cursor : ReferenceDefinitionCursor,
) -> ReferenceDefinitionScanOutcome {
  // Keep this recognizer monotonic: optional multiline labels and titles move
  // the same cursor forward instead of rebuilding and rescanning a suffix.
  let mut initial_spaces = 0
  while cursor.peek() is Some(' ') {
    ignore(cursor.advance())
    initial_spaces = initial_spaces + 1
  }
  guard initial_spaces <= 3 else { return NoReferenceDefinition }
  guard cursor.consume_label()
    is Some((label_start, label_end, label_has_content)) else {
    return NoReferenceDefinition
  }
  guard cursor.peek() is Some(':') else { return NoReferenceDefinition }
  ignore(cursor.advance())
  cursor.skip_spaces()
  let destination_on_next_line = cursor.consume_line_ending()
  if destination_on_next_line {
    cursor.skip_spaces()
  }
  guard cursor.consume_destination()
    is Some((destination_start, destination_end, angle_destination)) else {
    return NoReferenceDefinition
  }
  let after_destination = cursor.offset
  if angle_destination && !destination_on_next_line {
    match cursor.peek() {
      Some(' ' | '\t' | '\r' | '\n') | None => ()
      Some(_) => return InvalidAngleDestinationLiteral
    }
  }
  guard label_has_content else { return NoReferenceDefinition }
  cursor.skip_spaces()
  let after_destination_space = cursor.offset
  if after_destination_space > after_destination {
    match cursor.peek() {
      Some('\"' | '\'' | '(') =>
        match cursor.consume_title() {
          Some((title_start, title_end)) =>
            match cursor.finish_line() {
              Some(end) =>
                return ReferenceDefinitionFound(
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
              None => return NoReferenceDefinition
            }
          None => return NoReferenceDefinition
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
                ReferenceDefinitionFound(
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
                ReferenceDefinitionFound(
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
            ReferenceDefinitionFound(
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
        ReferenceDefinitionFound(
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
    ReferenceDefinitionFound(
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
    NoReferenceDefinition
  }
}

///|
pub fn scan_link_reference_definition(
  input : String,
) -> ReferenceDefinitionScanOutcome {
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
pub fn classify_link_reference_definition(
  input : String,
) -> LinkReferenceDefinitionMatch? {
  match scan_link_reference_definition(input) {
    ReferenceDefinitionFound(definition) => Some(definition)
    _ => None
  }
}

///|
pub(all) struct InlineLinkTargetSpans {
  destination_start : Int32
  destination_end : Int32
  title_start : Int32?
  title_end : Int32?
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
pub fn scan_inline_link_target(input : String) -> InlineLinkTargetSpans? {
  let destination_start = skip_inline_link_target_spaces(input, 0)
  if destination_start == input.length() {
    return Some({
      destination_start,
      destination_end: destination_start,
      title_start: None,
      title_end: None,
    })
  }
  guard consume_reference_destination(input, destination_start)
    is Some(after_destination) else {
    return None
  }
  let destination_value_start = if input.get_char(destination_start)
    is Some('<') {
    destination_start + 1
  } else {
    destination_start
  }
  let destination_value_end = if input.get_char(destination_start) is Some('<') {
    after_destination - 1
  } else {
    after_destination
  }
  let after_destination_space = skip_inline_link_target_spaces(
    input, after_destination,
  )
  if after_destination_space == input.length() {
    return Some({
      destination_start: destination_value_start,
      destination_end: destination_value_end,
      title_start: None,
      title_end: None,
    })
  }
  guard after_destination_space > after_destination &&
    consume_reference_title(input, after_destination_space) is Some(after_title) else {
    return None
  }
  guard skip_inline_link_target_spaces(input, after_title) == input.length() else {
    return None
  }
  Some({
    destination_start: destination_value_start,
    destination_end: destination_value_end,
    title_start: Some(after_destination_space + 1),
    title_end: Some(after_title - 1),
  })
}
