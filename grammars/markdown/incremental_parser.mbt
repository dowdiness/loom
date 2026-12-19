///|
/// Mutable owner of one Markdown source and its latest canonical update.
///
/// Delegates incremental CST reparsing and top-level semantic block reuse to
/// `DocumentUpdates`, exposing both detached `Document` snapshots and
/// `DocumentUpdate` reuse evidence.
pub struct IncrementalParser {
  priv parser : @reactive.ReactiveParser
  priv updates : DocumentUpdates
  priv mut current : DocumentUpdate
}

///|
/// Create an incremental parser with a private parser lifetime.
///
/// ```mbt check
/// test {
///   let parser = @markdown.IncrementalParser("# Title\n")
///   parser.replace_source("# Updated\n")
///   assert_eq(parser.snapshot().html(), "<h1>Updated</h1>\n")
/// }
/// ```
pub fn IncrementalParser::IncrementalParser(
  source : String,
  source_id~ : @diagnostic.SourceId = @diagnostic.SourceId("markdown"),
  extensions~ : @ir.Extensions = @ir.Extensions::none(),
) -> IncrementalParser {
  let parser = @reactive.ReactiveParser(source, @cst.language, source_id~)
  let updates = DocumentUpdates(parser, extensions~)
  let current = updates.document_update()
  { parser, updates, current, }
}

///|
/// Apply a validated `@text_change.ChangeSet` incrementally.
///
/// Raises `@loom.SourceMismatch` without mutating state when `changes` does
/// not match the parser's current source.
pub fn IncrementalParser::apply_changes(
  self : IncrementalParser,
  changes : @text_change.ChangeSet,
) -> Unit raise @loom.SourceMismatch {
  self.parser.apply_changes(changes)
  self.current = self.updates.document_update()
}

///|
/// Replace the entire source text and reparse from scratch.
pub fn IncrementalParser::replace_source(
  self : IncrementalParser,
  source : String,
) -> Unit {
  self.parser.replace_source(source)
  self.current = self.updates.document_update()
}

///|
/// Return the latest detached semantic snapshot.
pub fn IncrementalParser::snapshot(self : IncrementalParser) -> Document {
  self.current.document()
}

///|
/// Return the latest canonical update, including validated top-level block
/// reuse evidence against the previous update.
pub fn IncrementalParser::latest_update(
  self : IncrementalParser,
) -> DocumentUpdate {
  self.current
}
