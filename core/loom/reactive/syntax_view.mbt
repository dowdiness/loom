///|
priv struct SyntaxCacheEntry[T] {
  syntax : @seam.SyntaxNode
  value : T
}

///|
/// Live computation with a two-slot cache (`committed` and `settled`) shared
/// bidirectionally between a `SyntaxView`'s internal `@incr.Derived` cell and
/// non-reactive `snapshot()`. Keeping separate slots for the committed and
/// settled trees ensures that reading both during an uncommitted outer
/// `Runtime::batch` (e.g. `snapshot()` -> `value()` -> `detach()`) never
/// evicts either entry and preserves `physical_equal` identity.
priv struct LiveSyntaxView[T] {
  compute : (@seam.SyntaxNode) -> T
  mut committed : SyntaxCacheEntry[T]?
  mut settled : SyntaxCacheEntry[T]?
}

///|
fn[T] LiveSyntaxView::lookup(
  self : LiveSyntaxView[T],
  syntax : @seam.SyntaxNode,
) -> T? {
  if self.settled is Some(entry) && entry.syntax == syntax {
    return Some(entry.value)
  }
  if self.committed is Some(entry) && entry.syntax == syntax {
    return Some(entry.value)
  }
  None
}

///|
fn[T] LiveSyntaxView::eval_committed(
  self : LiveSyntaxView[T],
  syntax : @seam.SyntaxNode,
) -> T {
  let value = match self.lookup(syntax) {
    Some(cached) => cached
    None => (self.compute)(syntax)
  }
  self.committed = Some({ syntax, value, })
  value
}

///|
fn[T] LiveSyntaxView::eval_settled(
  self : LiveSyntaxView[T],
  syntax : @seam.SyntaxNode,
  committed_syntax~ : @seam.SyntaxNode,
) -> T {
  if self.settled is Some(prev) && prev.syntax == committed_syntax {
    self.committed = Some(prev)
  }
  let value = match self.lookup(syntax) {
    Some(cached) => cached
    None => (self.compute)(syntax)
  }
  self.settled = Some({ syntax, value, })
  value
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
/// closure is dropped, any existing downstream `Derived` cells observe the
/// frozen value even if the parser later reverts to an earlier syntax tree,
/// and `Runtime::gc()` reclaims the cell once no live subscribers remain.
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
  let snapshot_input = self.snapshot_input
  let cell_state : Ref[SyntaxViewCellState[T]] = Ref(
    Live({ compute, committed: None, settled: None, }),
  )
  // Depend directly on `snapshot_input` (rather than `syntax_tree`) so an
  // edit-then-detach-then-revert sequence (e.g. "a" -> "b" -> detach -> "a")
  // still re-verifies this cell and delivers the frozen "b" to downstream
  // `Derived`s, while `LiveSyntaxView::eval_committed` + `T : Eq` still
  // backdate equal syntax trees without recomputing `compute`.
  let cell = @incr.Derived(
    self.rt,
    () => {
      match cell_state.val {
        Live(live) => {
          let committed = snapshot_input.get()
          live.eval_committed(committed.syntax)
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
        Live(live) =>
          live.eval_settled(
            active.parser.snapshot().syntax,
            committed_syntax=active.parser.snapshot_input.peek().syntax,
          )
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
      let pre = live.eval_committed(committed_snap.syntax)
      let frozen = live.eval_settled(
        settled_snap.syntax,
        committed_syntax=committed_snap.syntax,
      )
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
