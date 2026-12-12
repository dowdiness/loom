///|
#derive(Eq)
priv enum MarkdownLexMode {
  LineStart
  BlockQuoteLineStart
  Inline
  InlineAfterLineAnchor
  CodeBlock(fence_len~ : Int32, fence_char~ : Char, opening_indent~ : Int32)
  QuotedCodeBlock(
    fence_len~ : Int32,
    fence_char~ : Char,
    opening_indent~ : Int32,
    quote_indents~ : Array[Int32],
  )
  HtmlBlockRaw
  HtmlBlockUntil(String)
  HtmlBlockEndLine
}
