///|
/// A supplied change hint does not describe the authoritative updated source.
#derive(Eq, Debug)
pub suberror UpdateError {
  ChangeSetMismatch
}

///|
/// Mutable owner of one Markdown source and its latest detached snapshot.
///
/// Uses `@reactive.ReactiveParser` and `@ir.IncrementalUpdater` internally for
/// genuine incremental CST reparsing and top-level semantic block reuse.
pub struct IncrementalParser {
  priv parser : @reactive.ReactiveParser
  priv updater : @ir.IncrementalUpdater
  priv mut source : String
  priv mut document : Document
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
  let parser = @reactive.ReactiveParser(source_id, source, @cst.language)
  let updater = @ir.IncrementalUpdater(extensions~)
  let snapshot = parser.current_snapshot()
  let (ir, _) = updater.update(snapshot)
  let document = document_from_snapshot(snapshot, ir)
  { parser, updater, source, document, }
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
      guard changes.apply(self.source) == Some(source) else {
        raise UpdateError::ChangeSetMismatch
      }
      self.parser.apply_changes(changes) catch {
        _ => raise UpdateError::ChangeSetMismatch
      }
    }
    None => self.parser.replace_source(source)
  }
  let snapshot = self.parser.current_snapshot()
  let (ir, _) = self.updater.update(snapshot)
  self.source = source
  self.document = document_from_snapshot(snapshot, ir)
}

///|
/// Return the latest detached semantic snapshot.
pub fn IncrementalParser::snapshot(self : IncrementalParser) -> Document {
  self.document
}

///|
pub extend UpdateError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub extend UpdateError with Eq::{equal, not_equal}
