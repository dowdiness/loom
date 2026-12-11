// Reactive parser + type checker integration for the lambda calculus.

///|
/// A bidirectional type-checker attached to a `ReactiveParser`.
pub(all) struct TypecheckAttachment {
  scope : @incr.Scope
  result : @incr.Derived[@typecheck.ModuleTypeResult]
  watch : @incr.Watch[@typecheck.ModuleTypeResult]
  index : @typecheck.TypecheckIndex
}

///|
/// Read the latest type-check result. Triggers pull verification if stale.
pub fn TypecheckAttachment::get(
  self : TypecheckAttachment,
) -> @typecheck.ModuleTypeResult {
  self.watch.read_or_abort()
}

///|
/// Dispose the type-checker scope (children -> watch -> owned cells).
pub fn TypecheckAttachment::dispose(self : TypecheckAttachment) -> Unit {
  self.scope.dispose()
}

///|
/// Attach the bidirectional type checker to a lambda `ReactiveParser`.
pub fn attach_typecheck(
  parser : @reactive.ReactiveParser,
) -> TypecheckAttachment {
  let rt = parser.runtime()
  let scope = @incr.Scope::new(rt)
  let typed_derived = scope.derived(
    fn() { @typecheck.convert_from_cst(parser.syntax_tree().get_or_abort()) },
    label="typed_term_bridge",
  )
  let (results, index) = @typecheck.build_typecheck_pipeline_with_index(
    rt, scope, typed_derived,
  )
  let watch = scope.add_watch(results.watch())
  { scope, result: results, watch, index, }
}
