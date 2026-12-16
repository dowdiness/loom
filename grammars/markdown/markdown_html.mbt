///|
/// Render a detached Markdown document as HTML.
///
/// Raw HTML is escaped by default.
pub fn html(document : MarkdownDocument) -> String {
  @ir.to_commonmark_html(document.ir)
}
