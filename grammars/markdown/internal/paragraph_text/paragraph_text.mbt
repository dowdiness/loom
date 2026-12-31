///|
/// A part of a paragraph as CommonMark reads it: without the quote markers and
/// the blanks at the start of its lines. Line breaks keep their spelling.
pub struct ParagraphText {
  text : String
  /// Start in `text` and in the source of each piece.
  priv pieces : Array[(Int32, Int32)]
}

///|
/// Read the part of `node` from `start` to `end`. Unless that starts a line,
/// blanks in front of its first line are text.
///
/// The parser marked the quote markers. The text alone does not tell them from a
/// `>` at the start of a line that belongs to the content.
pub fn ParagraphText::ParagraphText(
  node : @seam.SyntaxNode,
  start~ : Int32 = node.start(),
  end~ : Int32 = node.end(),
  starts_line~ : Bool = false,
) -> ParagraphText {
  let builder = StringBuilder()
  let pieces : Array[(Int32, Int32)] = []
  let mut length = 0
  let mut at_line_start = starts_line
  for token in node.tokens(start~, end~) {
    let kind = @syntax.SyntaxKind::from_raw(token.kind())
    // Only blanks can stand in front of a marker, and those are gone already.
    guard !(kind is BlockQuoteMarkerToken) else { continue }
    let text = if at_line_start {
      token.text().trim_start(chars=" \t")
    } else {
      token.text()
    }
    guard !text.is_empty() else { continue }
    pieces.push((length, token.end() - text.length()))
    builder.write_stringview(text)
    length += text.length()
    at_line_start = kind is NewlineToken
  }
  { text: builder.to_string(), pieces, }
}

///|
/// Where the character at `offset` stands in the source.
pub fn ParagraphText::source_offset(
  self : ParagraphText,
  offset : Int32,
) -> Int32 {
  let index = match self.pieces[:].binary_search_by(p => p.0.compare(offset)) {
    Ok(index) => index
    Err(index) => index - 1
  }
  let (text_start, source_start) = self.pieces[index]
  source_start + (offset - text_start)
}

///|
/// The text of a reference definition. The parser and lowering both read the
/// label from it, so they agree on what is defined.
pub fn of_definition(node : @seam.SyntaxNode) -> ParagraphText {
  ParagraphText(node, starts_line=true)
}
