// Parser-backed source-aware Markdown semantic attachment.
//
// The attachment is the imperative shell around `@ir.ReactiveSession`. It owns
// only its reactive scope; the parser remains caller-owned.

///|
/// A source-aware Markdown IR document attached to a caller-owned live parser.
///
/// `document()` returns an owning read-only semantic value and performs all
/// stale-work maintenance before returning. Call `dispose()` when the consumer
/// lifetime ends; repeated disposal is safe and never disposes the parser.
pub struct MarkdownSemanticAttachment {
  priv parser : @reactive.ReactiveParser
  priv session : @ir.ReactiveSession
  priv mut disposed : Bool
}

///|
/// Attach source-aware Markdown IR lowering to an existing Markdown parser.
///
/// The attachment observes the parser's complete coherent snapshot and joins
/// its runtime. It does not create, mutate, own, or dispose the parser.
pub fn MarkdownSemanticAttachment::MarkdownSemanticAttachment(
  parser : @reactive.ReactiveParser,
) -> MarkdownSemanticAttachment {
  { parser, session: @ir.ReactiveSession(parser), disposed: false, }
}

///|
/// Return the current owning source-aware Markdown IR document.
///
/// The terminal value is obtained before scope-owned stale work is collected,
/// so the returned value remains valid across collection and later parser
/// revisions.
pub fn MarkdownSemanticAttachment::document(
  self : MarkdownSemanticAttachment,
) -> @ir.Node {
  guard !self.disposed else { abort("MarkdownSemanticAttachment is disposed") }
  let document = self.session.read()
  self.session.collect()
  document
}

///|
/// Capture the current parser snapshot as an owning source-aware document.
///
/// Snapshot capture happens before attachment-owned stale work is collected.
/// The returned document does not depend on the attachment or parser lifetime.
pub fn MarkdownSemanticAttachment::source_document(
  self : MarkdownSemanticAttachment,
) -> MarkdownDocument {
  guard !self.disposed else { abort("MarkdownSemanticAttachment is disposed") }
  let snapshot = self.parser.snapshot().read_or_abort()
  let ir = self.session.read()
  let document = markdown_document_from_snapshot(snapshot, ir)
  self.session.collect()
  document
}

///|
/// Dispose attachment-owned reactive work without disposing the parser.
///
/// Repeated calls are safe.
pub fn MarkdownSemanticAttachment::dispose(
  self : MarkdownSemanticAttachment,
) -> Unit {
  if !self.disposed {
    self.disposed = true
    self.session.dispose()
  }
}
