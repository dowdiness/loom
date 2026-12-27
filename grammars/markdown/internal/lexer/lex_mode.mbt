///|
#derive(Eq)
priv struct ListContextLevel {
  /// Required indentation before the `>` marker that enters this level
  /// (always 0 at root depth 0).
  quote_indent : Int32
  /// Active list-item content indents at this quote depth (relative to this
  /// quote's content column).
  list_indents : ReadOnlyArray[Int32]
}

///|
#derive(Eq)
priv enum MarkdownLexMode {
  LineStart
  LineStartInList(ReadOnlyArray[ListContextLevel])
  Inline
  InlineInList(ReadOnlyArray[ListContextLevel])
  CodeBlock(
    fence_len~ : Int32,
    fence_char~ : Char,
    opening_indent~ : Int32,
    outer_levels~ : ReadOnlyArray[ListContextLevel],
  )
  QuotedCodeBlock(
    fence_len~ : Int32,
    fence_char~ : Char,
    opening_indent~ : Int32,
    quote_indents~ : ReadOnlyArray[Int32],
    outer_levels~ : ReadOnlyArray[ListContextLevel],
  )
  HtmlBlockRaw(outer_levels~ : ReadOnlyArray[ListContextLevel])
  HtmlBlockUntil(
    delimiter~ : String,
    outer_levels~ : ReadOnlyArray[ListContextLevel],
  )
}
