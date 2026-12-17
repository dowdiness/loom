///|
/// A supplied change hint does not describe the authoritative updated source.
#derive(Eq, Debug)
pub suberror UpdateError {
  ChangeSetMismatch
}

///|
/// Mutable owner of one Markdown source and its latest detached snapshot.
pub struct IncrementalParser {
  priv source_id : @diagnostic.SourceId
  priv extensions : @ir.Extensions
  priv mut source : String
  priv mut document : Document
}

///|
/// Create an incremental parser with a private parser lifetime.
pub fn IncrementalParser::IncrementalParser(
  source : String,
  source_id~ : @diagnostic.SourceId = @diagnostic.SourceId("markdown"),
  extensions~ : @ir.Extensions = @ir.Extensions::none(),
) -> IncrementalParser {
  let document = parse(source, source_id~, extensions~)
  { source_id, extensions, source, document, }
}

///|
/// Update from the authoritative source, optionally validating an old-to-new
/// change hint before parsing. State changes only after the new snapshot exists.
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
    }
    None => ()
  }
  let document = parse(
    source,
    source_id=self.source_id,
    extensions=self.extensions,
  )
  self.source = source
  self.document = document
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
