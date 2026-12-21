///|
test "syntax view evaluates initially and tracks parser edits" {
  let parser = @reactive.ReactiveParser("ab cd", word_lang)
  let token_count = parser.view(
    syntax => syntax.all_tokens().count(),
    label="token_count",
  )
  defer token_count.detach()
  assert_eq(token_count.current(), 3)

  let insert_ef = @text_change.ChangeSet::without_source(old_length=5, edits=[
    @text_change.Edit::{ start: 5, end: 5, text: " ef", },
  ])
  parser.apply_changes(insert_ef)
  assert_eq(token_count.current(), 5)

  parser.replace_source("x")
  assert_eq(token_count.current(), 1)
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
  let first = tokens.current()
  let second = tokens.current()
  assert_true(physical_equal(first, second))
  assert_eq(first, ["ab", " ", "cd"])
}

///|
test "syntax view detach is idempotent and leaves parser active" {
  let parser = @reactive.ReactiveParser("ab", word_lang)
  let length = parser.view(syntax => syntax.text().length())
  assert_eq(length.current(), 2)

  length.detach()
  length.detach()

  parser.replace_source("xyz")
  assert_eq(parser.current_snapshot().source, "xyz")
}

///|
test "syntax view can be recreated after detaching all views and running gc" {
  let parser = @reactive.ReactiveParser("ab", word_lang)
  let first = parser.view(syntax => syntax.text())
  assert_eq(first.current(), "ab")
  first.detach()

  parser.runtime().gc()
  parser.replace_source("xyz")

  let next = parser.view(syntax => syntax.text())
  defer next.detach()
  assert_eq(next.current(), "xyz")
}
