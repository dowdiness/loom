///|
#derive(Eq)
priv enum ListItemState {
  /// Marker seen with no content yet: closes on blank line, cannot
  /// lazy-continue, and cannot be underlined by a Setext `-` underline.
  Empty
  /// Currently has an open paragraph: persists across blank lines (transitioning
  /// to `Block`), allows lazy paragraph continuation, and a standalone `-`
  /// inside its `[required, required + 3]` band acts as a Setext underline.
  OpenParagraph
  /// Has non-empty content without an open paragraph (after blank line,
  /// heading, Setext underline, thematic break, code fence, HTML block, or
  /// nested container): persists across blank lines, cannot lazy-continue.
  Block
}

///|
#derive(Eq)
priv struct ListIndent {
  /// Required indentation column (relative to the enclosing quote's content
  /// column) for a subsequent line to belong to this list item.
  required : Int32
  state : ListItemState
}

///|
#derive(Eq)
priv struct ListContextLevel {
  /// Required indentation before the `>` marker that enters this level
  /// (always 0 at root depth 0).
  quote_indent : Int32
  /// Active list-item ownership states at this quote depth (relative to this
  /// quote's content column).
  list_indents : ReadOnlyArray[ListIndent]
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
