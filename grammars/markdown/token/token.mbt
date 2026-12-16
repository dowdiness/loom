///|
#derive(Eq, Debug)
pub(all) enum UnorderedListMarker {
  Dash
  Star
  Plus
}

///|
pub fn UnorderedListMarker::text(self : UnorderedListMarker) -> String {
  match self {
    Dash => "-"
    Star => "*"
    Plus => "+"
  }
}

///|
pub fn UnorderedListMarker::from_text(text : String) -> UnorderedListMarker? {
  let (marker_start, _) = @line_metrics.leading_indent_end_offset_and_column(
    text, 0, 0,
  )
  match text.unsafe_view(start=marker_start, end=text.length()) {
    ['-', ..] => Some(Dash)
    ['*', ..] => Some(Star)
    ['+', ..] => Some(Plus)
    _ => None
  }
}

///|
#derive(Eq, Debug)
pub(all) enum OrderedListDelimiter {
  Period
  Paren
}

///|
pub fn OrderedListDelimiter::text(self : OrderedListDelimiter) -> String {
  match self {
    Period => "."
    Paren => ")"
  }
}

///|
#derive(Eq, Debug)
pub struct OrderedListMarker {
  priv start : Int32
  priv delimiter : OrderedListDelimiter
}

///|
pub fn OrderedListMarker::OrderedListMarker(
  start~ : Int32,
  delimiter~ : OrderedListDelimiter,
) -> OrderedListMarker {
  guard start >= 0 && start < 1000000000 else {
    abort("ordered list marker start must have 1-9 decimal digits")
  }
  { start, delimiter, }
}

///|
pub fn OrderedListMarker::start(self : OrderedListMarker) -> Int32 {
  self.start
}

///|
pub fn OrderedListMarker::delimiter(
  self : OrderedListMarker,
) -> OrderedListDelimiter {
  self.delimiter
}

///|
pub fn OrderedListMarker::text(self : OrderedListMarker) -> String {
  self.start.to_string() + self.delimiter.text()
}

///|
pub fn OrderedListMarker::from_text(text : String) -> OrderedListMarker? {
  let (marker_start, _) = @line_metrics.leading_indent_end_offset_and_column(
    text, 0, 0,
  )
  let digits = @line_metrics.count_ordered_marker_digits(text, marker_start)
  guard digits > 0 else { return None }
  let delimiter_offset = marker_start + digits
  let delimiter = match text.get_char(delimiter_offset) {
    Some('.') => Period
    Some(')') => Paren
    _ => return None
  }
  let start = @string.parse_int(text[marker_start:delimiter_offset].to_owned()) catch {
    _ => return None
  }
  Some(OrderedListMarker(start~, delimiter~))
}

///|
#derive(Eq, Debug)
pub(all) enum Token {
  HeadingMarker(Int32) // "# " = 1, "## " = 2, etc. (includes trailing space)
  ListMarker // "- " or "* " or "+ " (includes trailing space)
  OrderedListMarker(OrderedListMarker) // "1. " or "1) " (includes trailing space)
  BlockQuoteMarker // ">" plus optional following space, with up to three leading spaces
  ThematicBreak
  CodeFenceOpen(Int32, String) // backtick count, info string
  CodeFenceClose // closing fence
  HtmlBlockOpen(String) // opening line of an HTML block
  HtmlText(String) // line of HTML block content
  BlankLine // empty or whitespace-only line
  Star // *
  StarStar // **
  Underscore // _
  Backtick // `
  LeftBracket // [
  RightBracket // ]
  LeftParen // (
  RightParen // )
  Text(String) // plain text run (includes inter-word spaces)
  CodeText(String) // line of fenced code block content
  Indentation(String) // exact leading spaces/tabs of a nonblank physical line
  Newline // \n
  Error(String)
  EOF
}

///|
pub impl Show for Token with fn output(self, logger) {
  logger.write_string(
    match self {
      HeadingMarker(n) => "#".repeat(n) + " "
      ListMarker => "- "
      OrderedListMarker(marker) => marker.text() + " "
      BlockQuoteMarker => "> "
      ThematicBreak => "---"
      CodeFenceOpen(n, info) => "`".repeat(n) + info
      CodeFenceClose => "```"
      HtmlBlockOpen(s) => s
      HtmlText(s) => s
      BlankLine => ""
      Star => "*"
      StarStar => "**"
      Underscore => "_"
      Backtick => "`"
      LeftBracket => "["
      RightBracket => "]"
      LeftParen => "("
      RightParen => ")"
      Text(s) => s
      CodeText(s) => s
      Indentation(s) => s
      Newline => "\n"
      Error(msg) => "<error: " + msg + ">"
      EOF => ""
    },
  )
}

///|
pub impl @loom.TokenKinds for Token with fn eof() {
  EOF
}

///|
pub impl @loom.TokenKinds for Token with fn error() {
  Error("lex error")
}

///|
pub impl @loom.TokenKinds for Token with fn trivia() {
  []
}

///|
/// Maps Token to the same RawKind as the corresponding SyntaxKind.
/// Payload-carrying variants (HeadingMarker, CodeFenceOpen, Text, CodeText)
/// collapse to their kind — text is available via token_text_at at the framework level.
pub impl @seam.ToRawKind for Token with fn to_raw(self) {
  @seam.RawKind(
    match self {
      HeadingMarker(_) => 0 // AtxHeadingMarkerToken
      ListMarker => 1 // ListMarkerToken
      OrderedListMarker(_) => 29 // OrderedListMarkerToken
      BlockQuoteMarker => 31 // BlockQuoteMarkerToken
      ThematicBreak => 33 // ThematicBreakToken
      CodeFenceOpen(_, _) => 2 // CodeFenceOpenToken
      CodeFenceClose => 3 // CodeFenceCloseToken
      HtmlBlockOpen(_) => 35 // HtmlBlockOpenToken
      HtmlText(_) => 36 // HtmlTextToken
      BlankLine => 4 // BlankLineToken
      Star => 5 // StarToken
      StarStar => 6 // StarStarToken
      Underscore => 39 // UnderscoreToken
      Backtick => 7 // BacktickToken
      LeftBracket => 8 // LeftBracketToken
      RightBracket => 9 // RightBracketToken
      LeftParen => 10 // LeftParenToken
      RightParen => 11 // RightParenToken
      Text(_) => 12 // TextToken
      CodeText(_) => 13 // CodeTextToken
      Indentation(_) => 14 // IndentationToken
      Newline => 15 // NewlineToken
      Error(_) => 16 // ErrorToken
      EOF => 17 // EofToken
    },
  )
}

///|
pub extend OrderedListDelimiter with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend OrderedListDelimiter with Eq::{equal, not_equal}

///|
pub extend OrderedListMarker with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend OrderedListMarker with Eq::{equal, not_equal}

///|
pub extend Token with @dowdiness/seam.ToRawKind::{to_raw}

///|
pub extend Token with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend Token with Eq::{equal, not_equal}

///|
pub extend Token with Show::{output, to_string}

///|
pub extend UnorderedListMarker with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend UnorderedListMarker with Eq::{equal, not_equal}
