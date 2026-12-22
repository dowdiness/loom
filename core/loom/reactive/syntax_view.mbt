///|
/// Live computation and single-tree cache shared bidirectionally between a
/// `SyntaxView`'s internal `@incr.Derived` cell and non-reactive `snapshot()`.
/// Caching by `@seam.SyntaxNode` equality lets both `value()` -> `snapshot()`
/// and `snapshot()` -> `value()` share results, and avoids recomputing when a
/// replacement produces an equal syntax tree at a new revision.
priv struct LiveSyntaxView[T] {
  compute : (@seam.SyntaxNode) -> T
  mut cached_syntax : @seam.SyntaxNode?
  mut cached_value : T?
}

///|
fn[T] LiveSyntaxView::eval(
  self : LiveSyntaxView[T],
  syntax : @seam.SyntaxNode,
) -> T {
  match (self.cached_syntax, self.cached_value) {
    (Some(prev_syntax), Some(prev_value)) if prev_syntax == syntax => prev_value
    _ => {
      let next = (self.compute)(syntax)
      self.cached_syntax = Some(syntax)
      self.cached_value = Some(next)
      next
    }
  }
}

///|
priv struct DetachingSyntaxCell[T] {
  pending_revision : Int32
  pre_batch_value : T
  frozen_value : T
}

///|
/// State read by a `SyntaxView`'s internal `@incr.Derived` cell.
/// Once `detach()` runs, this transitions to `Frozen(value)` (or `Detaching`
/// until an uncommitted outer `Runtime::batch` commits) so the `compute`
/// closure is dropped, any existing downstream `Derived` cells backdate on
/// `T : Eq` without aborting and drop their dependency on `syntax_tree`, and
/// `Runtime::gc()` reclaims the cell once no live subscribers remain.
priv enum SyntaxViewCellState[T] {
  Live(LiveSyntaxView[T])
  Detaching(DetachingSyntaxCell[T])
  Frozen(T)
}

///|
priv struct AttachedSyntaxView[T] {
  parser : ReactiveParser
  watch : @incr.Watch[T]
  cell_state : Ref[SyntaxViewCellState[T]]
}

///|
priv struct DetachingSyntaxView[T] {
  parser : ReactiveParser
  watch : @incr.Watch[T]
  cell_state : Ref[SyntaxViewCellState[T]]
  pending_revision : Int32
  frozen_value : T
}

///|
/// The three mutually exclusive lifecycle states of a `SyntaxView`:
/// - `Attached`: GC-rooted via `watch` and recomputed lazily on syntax edits.
/// - `Detaching`: `detach()` was called inside an uncommitted outer batch;
///   drops `compute` immediately, stays atomic with `parser.state()` mid-batch,
///   and transitions to `Frozen(frozen_value)` as soon as the batch commits.
/// - `Frozen`: `detach()` is complete; holds only the frozen value with no
///   references to the parser, `compute` closure, or `@incr` cells.
priv enum SyntaxViewLifecycle[T] {
  Attached(AttachedSyntaxView[T])
  Detaching(DetachingSyntaxView[T])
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
    Live({ compute, cached_syntax: None, cached_value: None, }),
  )
  let cell = @incr.Derived(
    self.rt,
    () => {
      match cell_state.val {
        Live(live) => {
          let syntax = syntax_tree.read_or_abort()
          live.eval(syntax)
        }
        Detaching(pending) => {
          let committed = snapshot_input.get()
          if committed.revision >= pending.pending_revision {
            cell_state.val = Frozen(pending.frozen_value)
            pending.frozen_value
          } else {
            pending.pre_batch_value
          }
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
fn[T] SyntaxView::try_freeze_detaching(self : SyntaxView[T]) -> Bool {
  match self.lifecycle {
    Detaching(pending) =>
      if pending.parser.snapshot_input.peek().revision >=
        pending.pending_revision {
        pending.cell_state.val = Frozen(pending.frozen_value)
        pending.watch.dispose()
        self.lifecycle = Frozen(pending.frozen_value)
        true
      } else {
        false
      }
    Frozen(_) => true
    Attached(_) => false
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
    Detaching(pending) =>
      if self.try_freeze_detaching() {
        pending.frozen_value
      } else {
        pending.watch.read_or_abort()
      }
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
        Live(live) => live.eval(active.parser.snapshot().syntax)
        Detaching(pending) => pending.frozen_value
        Frozen(value) => value
      }
    Detaching(pending) => pending.frozen_value
    Frozen(value) => value
  }
}

///|
/// Stop keeping this view alive and freeze its value. Safe to call more than
/// once and does not record an `@incr` dependency. The parser stays active,
/// existing downstream `Derived` cells freeze without aborting, and the
/// internal cell is reclaimed by `Runtime::gc()` once no live subscribers
/// remain.
pub fn[T] SyntaxView::detach(self : SyntaxView[T]) -> Unit {
  guard self.lifecycle is Attached(active) else { return }
  let parser = active.parser
  let settled_snap = parser.snapshot()
  let committed_snap = parser.snapshot_input.peek()
  let (pre_batch_value, frozen_value) = match active.cell_state.val {
    Live(live) => {
      let pre = live.eval(committed_snap.syntax)
      let frozen = live.eval(settled_snap.syntax)
      (pre, frozen)
    }
    Detaching(pending) => (pending.pre_batch_value, pending.frozen_value)
    Frozen(value) => (value, value)
  }
  if committed_snap.revision >= settled_snap.revision {
    active.cell_state.val = Frozen(frozen_value)
    active.watch.dispose()
    self.lifecycle = Frozen(frozen_value)
  } else {
    active.cell_state.val = Detaching({
      pending_revision: settled_snap.revision,
      pre_batch_value,
      frozen_value,
    })
    self.lifecycle = Detaching({
      parser,
      watch: active.watch,
      cell_state: active.cell_state,
      pending_revision: settled_snap.revision,
      frozen_value,
    })
    let listener_id : Ref[@incr.ListenerId?] = Ref(None)
    let id = parser.rt.add_on_change_listener(() => {
      if self.try_freeze_detaching() {
        if listener_id.val is Some(lid) {
          listener_id.val = None
          parser.rt.remove_on_change_listener(lid)
        }
      }
    })
    listener_id.val = Some(id)
  }
}
