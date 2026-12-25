///|
/// An arrow function rejects the empty list that `fn` accepts.
test "incremental: a parameter list is reparsed when it changes owner" {
  let cases = [("fn f () => 1", 0, 4, "")]
  for c in cases {
    let (source, start, end, text) = c
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        @lambda.lambda_language,
        label=source.escape(),
      ),
    )
  }
}

///|
/// A newline ends a `let` initializer, but not an application in a block or at
/// the end of the file.
test "incremental: an expression is reparsed when newlines change meaning" {
  let cases = [
    ("let a = if x then y else z\nw", 0, 7, ""),
    (" if x then y else z\nw", 0, 0, "let a ="),
    ("let a = if x then y else z\nw }", 8, 8, "{ "),
    ("let a = { if x then y else z\nw }", 8, 10, ""),
    ("let a = (x) => y\nw }", 8, 8, "{ "),
  ]
  for c in cases {
    let (source, start, end, text) = c
    let changes = @text_change.ChangeSet::replace(
      old_length=source.length(),
      start~,
      end~,
      text~,
    )
    ignore(
      @testing.assert_changes_match_full_parse(
        source,
        changes,
        @lambda.lambda_language,
        label=source.escape(),
      ),
    )
  }
}

///|
/// A block allows newlines as the text around it did, so its content is kept.
test "incremental: an expression is reused when an edit puts it in a block" {
  let reused = @testing.assert_changes_match_full_parse(
    " f (g x) (h y)",
    @text_change.ChangeSet::replace(old_length=14, start=0, end=0, text="{"),
    @lambda.lambda_language,
  )
  inspect(reused > 0, content="true")
}
