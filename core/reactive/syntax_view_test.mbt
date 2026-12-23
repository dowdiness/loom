///|
test "syntax view evaluates initially and tracks parser edits" {
  let parser = @loom_reactive.ReactiveParser("ab cd", word_lang)
  let token_count = parser.view(
    syntax => syntax.tokens().count(),
    label="token_count",
  )
  defer token_count.detach()
  assert_eq(token_count.value(), 3)

  let insert_ef = @text_change.ChangeSet::without_source(old_length=5, edits=[
    @text_change.Edit::{ start: 5, end: 5, text: " ef", },
  ])
  parser.apply_changes(insert_ef)
  assert_eq(token_count.value(), 5)

  parser.replace_source("x")
  assert_eq(token_count.value(), 1)
}

///|
test "syntax view survives parser runtime gc and reuses equal results" {
  let parser = @loom_reactive.ReactiveParser("ab cd", word_lang)
  let tokens = parser.view(
    syntax => ReadOnlyArray::from_iter(syntax.tokens().map(t => t.text())),
    label="tokens",
  )
  defer tokens.detach()

  parser.runtime().gc()
  let first = tokens.value()
  let second = tokens.value()
  assert_true(physical_equal(first, second))
  assert_eq(first, ["ab", " ", "cd"])
}

///|
test "syntax view detach is idempotent, freezes value/snapshot, and leaves parser active" {
  let parser = @loom_reactive.ReactiveParser("ab", word_lang)
  let length = parser.view(syntax => syntax.text().length())
  let mut downstream_runs = 0
  let doubled = @incr.Derived(parser.runtime(), () => {
    downstream_runs += 1
    length.value() * 2
  })
  assert_eq(length.value(), 2)
  assert_eq(doubled.read_or_abort(), 4)
  assert_eq(downstream_runs, 1)

  length.detach()
  length.detach()

  parser.replace_source("xyz")
  assert_eq(parser.snapshot().source, "xyz")
  // Direct reads and existing downstream Derived freeze without aborting.
  assert_eq(length.value(), 2)
  assert_eq(length.snapshot(), 2)
  assert_eq(doubled.read_or_abort(), 4)
  assert_eq(downstream_runs, 1)
}

///|
test "syntax view can be recreated after detaching all views and running gc" {
  let parser = @loom_reactive.ReactiveParser("ab", word_lang)
  let first = parser.view(syntax => syntax.text())
  assert_eq(first.value(), "ab")
  first.detach()

  parser.runtime().gc()
  parser.replace_source("xyz")

  let next = parser.view(syntax => syntax.text())
  defer next.detach()
  assert_eq(next.value(), "xyz")
}

///|
test "syntax view detach allows Runtime::gc() to reclaim internal cells" {
  let parser = @loom_reactive.ReactiveParser("ab", word_lang)
  let rt = parser.runtime()
  // Prime syntax_tree first so it is allocated before the loop.
  ignore(parser.syntax_tree().read_or_abort())
  let before = @incr.Input(rt, 0).id()
  for _ in 0..<1000 {
    let view = parser.view(syntax => syntax.text().length())
    ignore(view.value())
    view.detach()
  }
  rt.gc()
  let after = @incr.Input(rt, 0).id()
  let mut live_cells = 0
  for i in (before.id + 1)..<after.id {
    if rt.cell_info({ ..before, id: i, }) is Some(_) {
      live_cells += 1
    }
  }
  assert_eq(live_cells, 0)
}

///|
test "syntax view snapshot() is cross-runtime safe and caches per revision" {
  let parser = @loom_reactive.ReactiveParser("ab cd", word_lang)
  let mut compute_runs = 0
  let count = parser.view(syntax => {
    compute_runs += 1
    syntax.tokens().count()
  })
  defer count.detach()
  assert_eq(compute_runs, 1)

  let other_rt = @incr.Runtime()
  let trigger = @incr.Input(other_rt, 0)
  let other_derived = @incr.Derived(other_rt, () => {
    ignore(trigger.get())
    count.snapshot()
  })

  // Reuses initial revision cache without re-running compute.
  assert_eq(other_derived.read_or_abort(), 3)
  assert_eq(compute_runs, 1)

  parser.replace_source("x y z")
  trigger.set(1)
  assert_eq(other_derived.read_or_abort(), 5)
  assert_eq(compute_runs, 2)

  // Repeated snapshot() on same revision hits cache.
  assert_eq(count.snapshot(), 5)
  assert_eq(compute_runs, 2)

  // Calling value() then snapshot() on a new revision shares the cache without
  // re-running compute.
  parser.replace_source("p q r s")
  assert_eq(count.value(), 7)
  assert_eq(compute_runs, 3)
  assert_eq(count.snapshot(), 7)
  assert_eq(compute_runs, 3)
}

///|
test "panic syntax view value() aborts when read from another runtime's Derived while attached" {
  let parser = @loom_reactive.ReactiveParser("ab", word_lang)
  let view = parser.view(syntax => syntax.text().length())
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => view.value())
  ignore(other_derived.read_or_abort())
}

///|
test "syntax view shares cache bidirectionally between snapshot() and value() and on equal syntax" {
  let parser = @loom_reactive.ReactiveParser("ab cd", word_lang)
  let mut runs = 0
  let tokens = parser.view(syntax => {
    runs += 1
    ReadOnlyArray::from_iter(syntax.tokens().map(t => t.text()))
  })
  defer tokens.detach()
  assert_eq(runs, 1)

  // Edit -> snapshot() -> value(): shares result and object identity without recomputing.
  parser.replace_source("x y z")
  let from_snapshot = tokens.snapshot()
  let from_value = tokens.value()
  assert_eq(runs, 2)
  assert_true(physical_equal(from_snapshot, from_value))

  // Identical replacement produces an equal syntax tree at a new revision:
  // neither snapshot() nor value() recomputes.
  parser.replace_source("x y z")
  let after_same_snapshot = tokens.snapshot()
  let after_same_value = tokens.value()
  assert_eq(runs, 2)
  assert_true(physical_equal(from_snapshot, after_same_snapshot))
  assert_true(physical_equal(from_value, after_same_value))
}

///|
test "syntax view detach() inside an outer batch freezes at the batch's edited value after commit" {
  let parser = @loom_reactive.ReactiveParser("a", word_lang)
  let view = parser.view(s => s.text())
  let existing_derived = @incr.Derived(parser.runtime(), () => view.value())
  let effect_seen : Array[String] = []
  let effect = @incr.Effect(parser.runtime(), () => {
    effect_seen.push(view.value())
  })
  assert_eq(existing_derived.read_or_abort(), "a")
  assert_eq(effect_seen, ["a"])

  let mut snap_before_detach = ""
  let mut snap_after_detach = ""
  let mut derived_mid_batch = ""
  parser
  .runtime()
  .batch(() => {
    parser.replace_source("b")
    snap_before_detach = view.snapshot()
    view.detach()
    snap_after_detach = view.snapshot()
    derived_mid_batch = existing_derived.read_or_abort()
  })

  assert_eq(snap_before_detach, "b")
  assert_eq(snap_after_detach, "b")
  assert_eq(derived_mid_batch, "a")
  assert_eq(existing_derived.read_or_abort(), "b")
  assert_eq(view.value(), "b")
  assert_eq(view.snapshot(), "b")
  assert_eq(effect_seen, ["a", "b"])

  // Fresh Derived and cross-runtime read after batch commit both see "b" without aborting.
  let fresh_derived = @incr.Derived(parser.runtime(), () => view.value())
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => view.value())
  assert_eq(fresh_derived.read_or_abort(), "b")
  assert_eq(other_derived.read_or_abort(), "b")

  // Subsequent edits leave the detached view frozen at "b".
  parser.replace_source("c")
  assert_eq(existing_derived.read_or_abort(), "b")
  assert_eq(view.value(), "b")
  assert_eq(view.snapshot(), "b")
  effect.dispose()
}

///|
test "syntax view detach() does not record reactive dependencies or abort cross-runtime" {
  let parser = @loom_reactive.ReactiveParser("a", word_lang)
  let view = parser.view(s => s.text())
  let mut effect_runs = 0
  let effect = @incr.Effect(parser.runtime(), () => {
    effect_runs += 1
    view.detach()
  })
  assert_eq(effect_runs, 1)
  parser.replace_source("b")
  // Effect must not have subscribed to view's internal cell via detach().
  assert_eq(effect_runs, 1)
  effect.dispose()

  // Detaching from inside another runtime's Derived must not abort.
  let view2 = parser.view(s => s.text())
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => {
    view2.detach()
    view2.snapshot()
  })
  assert_eq(other_derived.read_or_abort(), "b")
}

///|
test "syntax view downstream Derived observes frozen value even when parser reverts to earlier syntax" {
  let parser = @loom_reactive.ReactiveParser("a", word_lang)
  let view = parser.view(s => s.text())
  let downstream = @incr.Derived(parser.runtime(), () => view.value())
  let w = downstream.watch()
  assert_eq(downstream.read_or_abort(), "a")

  parser.replace_source("b")
  view.detach()
  parser.runtime().gc()
  // Revert source to "a" before downstream reads: downstream must still see
  // the frozen "b", not the earlier "a".
  parser.replace_source("a")
  assert_eq(view.value(), "b")
  assert_eq(downstream.read_or_abort(), "b")
  w.dispose()
}

///|
test "syntax view mid-batch snapshot -> value -> detach preserves cache and reference identity" {
  let parser = @loom_reactive.ReactiveParser("a", word_lang)
  let mut runs = 0
  let tokens = parser.view(syntax => {
    runs += 1
    ReadOnlyArray::from_iter(syntax.tokens().map(t => t.text()))
  })
  assert_eq(runs, 1)

  let mut snap_in_batch : ReadOnlyArray[StringView] = []
  let mut val_in_batch : ReadOnlyArray[StringView] = []
  parser
  .runtime()
  .batch(() => {
    parser.replace_source("b")
    snap_in_batch = tokens.snapshot()
    val_in_batch = tokens.value()
    tokens.detach()
  })

  assert_eq(runs, 2)
  assert_eq(val_in_batch, ["a"])
  assert_eq(snap_in_batch, ["b"])
  assert_true(physical_equal(snap_in_batch, tokens.value()))
  assert_true(physical_equal(snap_in_batch, tokens.snapshot()))
}

///|
test "syntax view promotes committed snapshot cache before next outer batch overwrites settled" {
  let parser = @loom_reactive.ReactiveParser("a", word_lang)
  let mut runs = 0
  let tokens = parser.view(syntax => {
    runs += 1
    ReadOnlyArray::from_iter(syntax.tokens().map(t => t.text()))
  })
  assert_eq(runs, 1)

  parser.replace_source("b")
  let b = tokens.snapshot()
  assert_eq(runs, 2)

  let mut c_in_batch : ReadOnlyArray[StringView] = []
  let mut committed_in_batch : ReadOnlyArray[StringView] = []
  parser
  .runtime()
  .batch(() => {
    parser.replace_source("c")
    c_in_batch = tokens.snapshot()
    committed_in_batch = tokens.value()
    tokens.detach()
  })

  assert_eq(runs, 3)
  assert_true(physical_equal(b, committed_in_batch))
  assert_true(physical_equal(c_in_batch, tokens.value()))
  assert_true(physical_equal(c_in_batch, tokens.snapshot()))
}
