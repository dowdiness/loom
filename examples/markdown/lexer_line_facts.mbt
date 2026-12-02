///|
fn line_start_offset(input : String, pos : Int32) -> Int32 {
  for i = pos - 1 {
    match char_at(input, i) {
      Some('\r') | Some('\n') => break i + 1
      None => break 0
      _ => continue i - 1
    }
  } nobreak {
    0
  }
}

///|
/// One physical line, parsed once into the facts that decide how its inline
/// positions lex. Every offset in `line_start..=line_end` classifies into
/// exactly one `LinePosition`.
priv struct SameLineListItemPrefixFacts {
  source : String
  line_start : Int32
  line_end : Int32
  prefix : SameLineListPrefix
  anchor : LineAnchor
}

///|
/// Whether a block marker may start inside the line's block prefix.
priv enum SameLineListPrefix {
  /// No same-line list marker, or the marker run forms a thematic break.
  NoListItemPrefix
  /// Same-line list markers: a nested block marker may start at any offset
  /// up to `end`, where the prefix scan stopped.
  ListItemPrefix(end~ : Int32)
}

///|
/// Where text after the edit stops affecting the line's earlier tokens.
priv enum LineAnchor {
  /// Text anywhere on the line may change how its first tokens lex.
  Unanchored
  /// The first plain character after the block prefix. It rules out a
  /// thematic break, and prefix decisions read only the text before it.
  AnchoredAt(Int32)
}

///|
/// How an offset on the line lexes in inline mode.
priv enum LinePosition {
  /// Inside a same-line list prefix: a nested block marker may start here.
  NestedBlockSlot
  /// Plain inline, but text later on the line can change earlier tokens.
  LineDependent
  /// After the anchor: tokens depend only on the offset and the text after.
  AfterAnchor
}

///|
/// A nested block marker parsed at a `NestedBlockSlot`, carrying what the
/// lexer needs to emit it.
priv enum NestedBlockStart {
  Bullet(len~ : Int32)
  Ordered(OrderedListMarker, len~ : Int32)
  Heading(level~ : Int32, len~ : Int32)
  BlockQuote(len~ : Int32)
  CodeFence(Char)
  HtmlBlockType6
}

///|
fn scan_same_line_list_item_prefix(
  input : String,
  line_start : Int32,
  line_end : Int32,
) -> SameLineListItemPrefixFacts {
  let mut cursor = line_start
  let mut list_marker_count = 0
  while cursor < line_end {
    while cursor < line_end {
      match char_at(input, cursor) {
        Some(' ') | Some('\t') => cursor += 1
        _ => break
      }
    }
    if cursor >= line_end {
      break
    }
    match char_at(input, cursor) {
      // The space after `>` is optional, so `>+` still opens a list.
      Some('>') => cursor += 1
      Some('-') | Some('*') | Some('+') =>
        match char_at(input, cursor + 1) {
          Some(' ') | Some('\t') => {
            cursor += 2
            list_marker_count += 1
          }
          _ => break
        }
      Some(ch) if is_decimal_digit(ch) => {
        let digits = count_ordered_marker_digits(input, cursor)
        match char_at(input, cursor + digits) {
          Some('.') | Some(')') =>
            match char_at(input, cursor + digits + 1) {
              Some(' ') | Some('\t') => {
                cursor += digits + 2
                list_marker_count += 1
              }
              _ => break
            }
          _ => break
        }
      }
      _ => break
    }
  }
  let line_is_thematic_break = if list_marker_count == 0 {
    false
  } else {
    let (start, _) = leading_indent_end_offset_and_column(input, line_start, 0)
    let content_start = match input.get_char(start) {
      Some('-') | Some('*') | Some('+') =>
        match input.get_char(start + 1) {
          Some(' ') | Some('\t') => Some(start + 2)
          _ => None
        }
      Some(ch) if is_decimal_digit(ch) =>
        match ordered_list_marker_at(input, start) {
          Some(_) => Some(start + count_ordered_marker_digits(input, start) + 2)
          None => None
        }
      _ => None
    }
    match content_start {
      Some(content_start) =>
        is_valid_thematic_break_markers(input[content_start:line_end])
      None => false
    }
  }
  {
    source: input,
    line_start,
    line_end,
    prefix: if list_marker_count == 0 || line_is_thematic_break {
      NoListItemPrefix
    } else {
      ListItemPrefix(end=cursor)
    },
    anchor: line_anchor(input, cursor, line_end),
  }
}

///|
/// Find the line's anchor after the block prefix ending at `prefix_end`.
/// HTML openings and backtick and tilde fences read the rest of their line,
/// so lines whose prefix ends at `<`, a backtick, or `~` are unanchored and
/// re-lex in full.
fn line_anchor(
  input : String,
  prefix_end : Int32,
  line_end : Int32,
) -> LineAnchor {
  guard prefix_end < line_end else { return Unanchored }
  match input.get_char(prefix_end) {
    Some('<' | '`' | '~') => Unanchored
    // Bullets, emphasis, thematic markers, heading hashes, and ordered-list
    // digits decide from a short window starting here; anchor after it.
    Some('-' | '*' | '+' | '_' | '#' | '0'..<='9') => {
      let mut pos = prefix_end + 1
      while pos < line_end {
        match input.get_char(pos) {
          Some(
            ' '
            | '\t'
            | '-'
            | '*'
            | '+'
            | '_'
            | '#'
            | '>'
            | '<'
            | '`'
            | '~'
            | '.'
            | ')'
            | '0'..<='9',
          ) => pos = @core.next_char_offset(input, pos)
          _ => return AnchoredAt(pos)
        }
      }
      Unanchored
    }
    _ => AnchoredAt(prefix_end)
  }
}

///|
fn same_line_list_item_prefix_facts_with_cache(
  cache : Ref[SameLineListItemPrefixFacts?],
  input : String,
  pos : Int32,
) -> SameLineListItemPrefixFacts {
  match cache.val {
    Some(facts) if facts.line_start <= pos &&
      pos <= facts.line_end &&
      physical_equal(facts.source, input) => facts
    _ => {
      cache.val = None
      let line_start = line_start_offset(input, pos)
      let line_end = find_line_end(input, pos)
      let facts = scan_same_line_list_item_prefix(input, line_start, line_end)
      cache.val = Some(facts)
      facts
    }
  }
}

///|
fn SameLineListItemPrefixFacts::position(
  self : SameLineListItemPrefixFacts,
  pos : Int32,
) -> LinePosition {
  // The anchor never precedes the prefix end, so the cases are disjoint.
  match (self.prefix, self.anchor) {
    (ListItemPrefix(end~), _) if pos <= end => NestedBlockSlot
    (_, AnchoredAt(anchor)) if pos > anchor => AfterAnchor
    _ => LineDependent
  }
}

///|
/// The inline mode for a token starting at `pos`: resumable only after the
/// anchor, where re-lexing may start and converge.
fn SameLineListItemPrefixFacts::inline_mode_at(
  self : SameLineListItemPrefixFacts,
  pos : Int32,
) -> MarkdownLexMode {
  match self.position(pos) {
    AfterAnchor => InlineAfterLineAnchor
    NestedBlockSlot | LineDependent => Inline
  }
}

///|
/// Parse a block marker nested after a same-line list marker at `pos`.
fn SameLineListItemPrefixFacts::nested_block_start(
  self : SameLineListItemPrefixFacts,
  input : String,
  pos : Int32,
) -> NestedBlockStart? {
  match self.position(pos) {
    NestedBlockSlot => parse_nested_block_start(input, pos, self.line_end)
    LineDependent | AfterAnchor => None
  }
}

///|
fn parse_nested_block_start(
  input : String,
  pos : Int32,
  line_end : Int32,
) -> NestedBlockStart? {
  match input.get_char(pos) {
    Some('-' | '*' | '+') =>
      match input.get_char(pos + 1) {
        Some(' ' | '\t') if !is_valid_thematic_break_markers(
            input[pos:line_end],
          ) => Some(Bullet(len=2))
        // A lone marker at the line end is an empty nested item.
        Some('\r' | '\n') | None if !is_valid_thematic_break_markers(
            input[pos:line_end],
          ) => Some(Bullet(len=1))
        _ => None
      }
    Some(ch) if is_decimal_digit(ch) =>
      ordered_list_marker_at(input, pos).map(marker => {
        Ordered(marker, len=count_ordered_marker_digits(input, pos) + 2)
      })
    Some('#') => {
      let level = count_hashes(input, pos)
      match input.get_char(pos + level) {
        Some(' ' | '\t') => Some(Heading(level~, len=level + 1))
        Some('\r' | '\n') | None => Some(Heading(level~, len=level))
        _ => None
      }
    }
    Some('>') =>
      match input.get_char(pos + 1) {
        Some(' ' | '\t') => Some(BlockQuote(len=2))
        _ => Some(BlockQuote(len=1))
      }
    Some('`' | '~' as fence) if count_fence_characters(input, pos, fence) >= 3 =>
      Some(CodeFence(fence))
    Some('<') if classify_html_block_opening(input[pos:line_end]) is Some(Type6) =>
      Some(HtmlBlockType6)
    _ => None
  }
}
