///|
/// Live value computed from a parser's syntax tree and kept alive until detached.
#valtype
struct SyntaxView[T] {
  scope : @incr.Scope
  value : @incr.Watch[T]
}

///|
/// Keep a computed view of the parser's syntax tree up to date until `detach()` is called.
///
/// Ownership contract: `SyntaxView[T]` caches and publishes `T` values by
/// reference and uses `Eq` for reactive backdating. `T` must be externally
/// immutable, using `ReadOnlyArray[U]` for any exposed sequence payload.
pub fn[T : Eq] ReactiveParser::view(
  self : ReactiveParser,
  compute : (@seam.SyntaxNode) -> T,
  label? : String,
) -> SyntaxView[T] {
  let scope = @incr.Scope::new(self.rt)
  let syntax_tree = self.syntax_tree()
  let cell = scope.derived(() => compute(syntax_tree.read_or_abort()), label?)
  let active_watch = scope.add_watch(cell.watch())
  // Force the first evaluation so the view is immediately rooted and current.
  ignore(active_watch.read_or_abort())
  { scope, value: active_watch, }
}

///|
/// The view's value for the parser's latest syntax tree.
/// Must not be called after `detach()`.
pub fn[T] SyntaxView::current(self : SyntaxView[T]) -> T {
  self.value.read_or_abort()
}

///|
/// Stop keeping this view alive. Safe to call more than once; the parser stays active.
pub fn[T] SyntaxView::detach(self : SyntaxView[T]) -> Unit {
  self.scope.dispose()
}
