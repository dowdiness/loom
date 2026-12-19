///|
/// A supplied change hint does not describe the authoritative updated source.
#derive(Eq, Debug)
pub suberror UpdateError {
  ChangeSetMismatch
}

///|
/// Mutable owner of one Markdown source and its latest canonical update.
///
/// Delegates incremental CST reparsing and top-level semantic block reuse to
/// `DocumentUpdates`, exposing both detached `Document` snapshots and
/// `DocumentUpdate` reuse evidence.
pub struct IncrementalParser {
  priv parser : @reactive.ReactiveParser
  priv updates : DocumentUpdates
  priv mut source : String
  priv mut current : DocumentUpdate
}

///|
/// Create an incremental parser with a private parser lifetime.
///
/// ```mbt check
/// test {
///   let parser = @markdown.IncrementalParser("# Title\n")
///   parser.update("# Updated\n")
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
  { parser, updates, source, current, }
}

///|
/// Update from the authoritative source, optionally validating an old-to-new
/// change hint before applying incremental CST and IR updates.
///
/// State changes only after validation succeeds.
pub fn IncrementalParser::update(
  self : IncrementalParser,
  source : String,
  changes? : @text_change.ChangeSet,
) -> Unit raise UpdateError {
  match changes {
    Some(changes) => {
      let applied = changes.apply(self.source) catch {
        _ => raise UpdateError::ChangeSetMismatch
      }
      guard applied == source else { raise UpdateError::ChangeSetMismatch }
      self.parser.apply_changes(changes) catch {
        _ => raise UpdateError::ChangeSetMismatch
      }
    }
    None => self.parser.replace_source(source)
  }
  self.source = source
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

///|
pub extend UpdateError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend UpdateError with Eq::{equal, not_equal}
