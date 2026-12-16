// Parser-backed Markdown role span attachment.
//
// The pure classifier lives in `roles.mbt`; this file only wires that pure
// projection into the parser's `@incr` runtime.

///|
/// A GC-rooted role-span projection attached to a Markdown reactive parser.
pub struct RoleSpansAttachment {
  priv scope : @incr.Scope
  priv watch : @incr.Watch[Array[RoleSpan]]
}

///|
fn RoleSpansAttachment::RoleSpansAttachment(
  scope~ : @incr.Scope,
  watch~ : @incr.Watch[Array[RoleSpan]],
) -> RoleSpansAttachment {
  { scope, watch, }
}

///|
/// Attach Markdown role spans to an existing reactive parser.
///
/// The derived closure reads the parser syntax tree with `get_or_abort()` and
/// the persistent watch roots the downstream chain through runtime GC.
pub fn attach(parser : @reactive.ReactiveParser) -> RoleSpansAttachment {
  let scope = @incr.Scope::new(parser.runtime())
  let spans = scope.derived(
    fn() { project(parser.syntax_tree().get_or_abort()) },
    label="markdown_role_spans",
  )
  let watch = scope.add_watch(spans.watch())
  ignore(watch.read_or_abort())
  RoleSpansAttachment(scope~, watch~)
}

///|
/// Read the latest parser-backed Markdown role spans as a defensive copy.
pub fn RoleSpansAttachment::spans(
  self : RoleSpansAttachment,
) -> Array[RoleSpan] {
  self.watch.read_or_abort().copy()
}

///|
/// Dispose this attachment. It does not dispose the parser and is idempotent.
pub fn RoleSpansAttachment::dispose(self : RoleSpansAttachment) -> Unit {
  self.scope.dispose()
}
