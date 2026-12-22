///|
/// Live computation and single-revision cache shared between a `SyntaxView`'s
/// internal `@incr.Derived` cell and non-reactive `snapshot()`.
priv struct LiveSyntaxView[T] {
  compute : (@seam.SyntaxNode) -> T
  mut cached_revision : Int32
  mut cached_value : T?
}

///|
/// State read by a `SyntaxView`'s internal `@incr.Derived` cell.
/// Once `detach()` runs, this transitions to `Frozen(value)` so the `compute`
/// closure is dropped, any existing downstream `Derived` cells backdate on
/// `T : Eq` without aborting and drop their dependency on `syntax_tree`, and
/// `Runtime::gc()` reclaims the cell once no live subscribers remain.
priv enum SyntaxViewCellState[T] {
  Live(LiveSyntaxView[T])
  Frozen(T)
}

///|
priv struct AttachedSyntaxView[T] {
  parser : ReactiveParser
  watch : @incr.Watch[T]
  cell_state : Ref[SyntaxViewCellState[T]]
}

///|
/// The two mutually exclusive lifecycle states of a `SyntaxView`:
/// - `Attached`: GC-rooted via `watch` and recomputed lazily on syntax edits.
/// - `Frozen`: `detach()` has been called; holds only the frozen value with no
///   references to the parser, `compute` closure, or `@incr` cells.
priv enum SyntaxViewLifecycle[T] {
  Attached(AttachedSyntaxView[T])
  Frozen(T)
}

///|
/// Live value computed from a parser's syntax tree and kept alive until detached.
struct SyntaxView[T] {
  mut lifecycle : SyntaxViewLifecycle[T]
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
  let syntax_tree = self.syntax_tree()
  let snapshot_input = self.snapshot_input
  let cell_state : Ref[SyntaxViewCellState[T]] = Ref(
    Live({ compute, cached_revision: -1, cached_value: None, }),
  )
  let cell = @incr.Derived(
    self.rt,
    () => {
      match cell_state.val {
        Live(live) => {
          let syntax = syntax_tree.read_or_abort()
          let revision = snapshot_input.peek().revision
          let next = (live.compute)(syntax)
          live.cached_revision = revision
          live.cached_value = Some(next)
          next
        }
        Frozen(value) => value
      }
    },
    label?,
  )
  let watch = cell.watch()
  // Force the first evaluation so the view is immediately rooted and current.
  ignore(watch.read_or_abort())
  {
    lifecycle: SyntaxViewLifecycle::Attached({
      parser: self,
      watch,
      cell_state,
    }),
  }
}

///|
/// The view's reactive value for the parser's latest committed syntax tree
/// (or, once detached, the frozen last value before detaching).
///
/// Calling this inside an `@incr.Derived` on the parser's runtime registers a
/// dependency with `Eq` backdating. Aborts if called inside another
/// `@incr.Runtime`'s compute while attached; use `snapshot()` for non-reactive
/// or cross-runtime reads.
pub fn[T] SyntaxView::value(self : SyntaxView[T]) -> T {
  match self.lifecycle {
    Attached(active) => active.watch.read_or_abort()
    Frozen(value) => value
  }
}

///|
/// A non-reactive point-in-time read of the view's value for the parser's
/// latest settled syntax tree (or, once detached, the frozen last value before
/// detaching).
///
/// Does not record an `@incr` dependency and is safe to call from inside
/// another `@incr.Runtime`'s compute.
pub fn[T] SyntaxView::snapshot(self : SyntaxView[T]) -> T {
  match self.lifecycle {
    Attached(active) =>
      match active.cell_state.val {
        Live(live) => {
          let snap = active.parser.snapshot()
          if snap.revision == live.cached_revision {
            if live.cached_value is Some(cached) {
              return cached
            }
          }
          let next = (live.compute)(snap.syntax)
          live.cached_revision = snap.revision
          live.cached_value = Some(next)
          next
        }
        Frozen(value) => value
      }
    Frozen(value) => value
  }
}

///|
/// Stop keeping this view alive and freeze its value. Safe to call more than
/// once; the parser stays active, existing downstream `Derived` cells freeze
/// without aborting, and the internal cell is reclaimed by `Runtime::gc()`
/// once no live subscribers remain.
pub fn[T] SyntaxView::detach(self : SyntaxView[T]) -> Unit {
  guard self.lifecycle is Attached(active) else { return }
  let frozen = active.watch.read_or_abort()
  active.cell_state.val = Frozen(frozen)
  active.watch.dispose()
  self.lifecycle = Frozen(frozen)
}
