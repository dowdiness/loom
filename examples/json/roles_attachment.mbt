// Parser-backed JSON role span attachment.

///|
pub struct JsonRoleSpansAttachment {
  priv scope : @incr.Scope
  priv watch : @incr.Watch[Array[JsonRoleSpan]]
}

///|
fn JsonRoleSpansAttachment::JsonRoleSpansAttachment(
  scope~ : @incr.Scope,
  watch~ : @incr.Watch[Array[JsonRoleSpan]],
) -> JsonRoleSpansAttachment {
  { scope, watch, }
}

///|
/// Attach JSON role-span projection to an existing reactive JSON parser.
pub fn attach_json_role_spans(
  parser : @reactive.ReactiveParser,
) -> JsonRoleSpansAttachment {
  let scope = @incr.Scope::new(parser.runtime())
  let spans = scope.derived(
    fn() { project_json_roles(parser.syntax_tree().get_or_abort()) },
    label="json_role_spans",
  )
  let watch = scope.add_watch(spans.watch())
  ignore(watch.read_or_abort())
  JsonRoleSpansAttachment(scope~, watch~)
}

///|
pub fn JsonRoleSpansAttachment::spans(
  self : JsonRoleSpansAttachment,
) -> Array[JsonRoleSpan] {
  self.watch.read_or_abort().copy()
}

///|
pub fn JsonRoleSpansAttachment::export_spans(
  self : JsonRoleSpansAttachment,
) -> Array[JsonRoleSpanExport] {
  export_json_role_spans(self.spans())
}

///|
pub fn JsonRoleSpansAttachment::dispose(self : JsonRoleSpansAttachment) -> Unit {
  self.scope.dispose()
}
