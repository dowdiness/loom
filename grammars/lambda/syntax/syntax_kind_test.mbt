///|
test "SyntaxKind: WhitespaceToken is trivia" {
  let trivia : ReadOnlyArray[@syntax.SyntaxKind] = @loom.SyntaxKinds::trivia_kinds()
  inspect(trivia.contains(@syntax.WhitespaceToken), content="true")
}

///|
test "SyntaxKind: LambdaToken is not trivia" {
  let trivia : ReadOnlyArray[@syntax.SyntaxKind] = @loom.SyntaxKinds::trivia_kinds()
  inspect(trivia.contains(@syntax.LambdaToken), content="false")
}

///|
test "SyntaxKind: ErrorToken and ErrorNode are errors" {
  let errors : ReadOnlyArray[@syntax.SyntaxKind] = @loom.SyntaxKinds::error_kinds()
  inspect(errors.contains(@syntax.ErrorToken), content="true")
  inspect(errors.contains(@syntax.ErrorNode), content="true")
}

///|
test "SyntaxKind: LambdaToken is not error" {
  let errors : ReadOnlyArray[@syntax.SyntaxKind] = @loom.SyntaxKinds::error_kinds()
  inspect(errors.contains(@syntax.LambdaToken), content="false")
}
