///|
test "syntax view evaluates initially and tracks parser edits" {
  let parser = @reactive.ReactiveParser("ab cd", word_lang)
  let token_count = parser.view(
    syntax => syntax.all_tokens().count(),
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
  let parser = @reactive.ReactiveParser("ab cd", word_lang)
  let tokens = parser.view(
    syntax => ReadOnlyArray::from_iter(syntax.all_tokens().map(t => t.text())),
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
  let parser = @reactive.ReactiveParser("ab", word_lang)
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
  let parser = @reactive.ReactiveParser("ab", word_lang)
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
  let parser = @reactive.ReactiveParser("ab", word_lang)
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
  let parser = @reactive.ReactiveParser("ab cd", word_lang)
  let mut compute_runs = 0
  let count = parser.view(syntax => {
    compute_runs += 1
    syntax.all_tokens().count()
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
  let parser = @reactive.ReactiveParser("ab", word_lang)
  let view = parser.view(syntax => syntax.text().length())
  let other_rt = @incr.Runtime()
  let other_derived = @incr.Derived(other_rt, () => view.value())
  ignore(other_derived.read_or_abort())
}
