///|
#derive(Eq, Debug)
pub(all) enum Block {
  Document(ReadOnlyArray[Block])
  Heading(Int32, ReadOnlyArray[Inline])
  Paragraph(ReadOnlyArray[Inline])
  UnorderedList(ReadOnlyArray[Block])
  OrderedList(ReadOnlyArray[Block], @token.OrderedListMarker?)
  UnorderedListItem(ReadOnlyArray[Inline])
  OrderedListItem(ReadOnlyArray[Inline], @token.OrderedListMarker?)
  CodeBlock(String, String)
  HtmlBlock(String)
  Error(String)
}

///|
pub impl Show for Block with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
#derive(Eq, Debug)
pub(all) enum Inline {
  Text(String)
  Bold(ReadOnlyArray[Inline])
  Italic(ReadOnlyArray[Inline])
  InlineCode(String)
  Link(ReadOnlyArray[Inline], String)
  Error(String)
}

///|
pub impl Show for Inline with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend Block with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Block with Eq::{equal, not_equal}

///|
pub extend Block with Show::{output, to_string}

///|
pub extend Inline with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Inline with Eq::{equal, not_equal}

///|
pub extend Inline with Show::{output, to_string}
