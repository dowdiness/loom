///|
/// The source text of a part of a node, without the quote markers at the start
/// of its lines.
priv struct UnquotedText {
  text : String
  /// Start in `text` and in the source of each piece.
  pieces : Array[(Int32, Int32)]
}

///|
/// The parser marked the quote markers. The text alone does not tell them from a
/// `>` at the start of a line that belongs to the content.
fn UnquotedText::UnquotedText(
  node : @seam.SyntaxNode,
  start~ : Int32,
  end~ : Int32,
) -> UnquotedText {
  let builder = StringBuilder()
  let pieces : Array[(Int32, Int32)] = []
  // Tokens of the current line that a quote marker may still follow.
  let line : Array[@seam.SyntaxToken] = []
  let mut length = 0
  fn flush() {
    for token in line {
      pieces.push((length, token.start()))
      let text = token.text()
      builder.write_stringview(text)
      length += text.length()
    }
    line.clear()
  }
  for token in node.tokens(start~, end~) {
    match @syntax.SyntaxKind::from_raw(token.kind()) {
      BlockQuoteMarkerToken => line.clear()
      NewlineToken => {
        line.push(token)
        flush()
      }
      _ => line.push(token)
    }
  }
  flush()
  { text: builder.to_string(), pieces, }
}

///|
fn UnquotedText::source_offset(self : UnquotedText, offset : Int32) -> Int32 {
  let index = match self.pieces[:].binary_search_by(p => p.0.compare(offset)) {
    Ok(index) => index
    Err(index) => index - 1
  }
  let (text_start, source_start) = self.pieces[index]
  source_start + (offset - text_start)
}
